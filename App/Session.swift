import AVFoundation
import Foundation
import PhoneAgent
import RunnerClient
import StardiveProtocol

/// One Stardive session: listen, hand each request to the agent, show progress in the app and
/// the Dynamic Island, and keep running in the background while other apps are driven.
@MainActor
final class Session: ObservableObject {
    typealias Phase = StardiveActivityAttributes.Phase

    struct Entry: Identifiable, Equatable {
        enum Kind { case you, step, reply, problem }
        let id = UUID()
        let kind: Kind
        let text: String
    }

    static let shared = Session()

    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var isWorking = false
    @Published private(set) var phase: Phase = .listening
    @Published private(set) var status = "Tap Talk to start"
    @Published private(set) var heard = ""
    @Published private(set) var countdown: Int?
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var level: Float = 0
    @Published var problem = ""

    /// Seconds a risky action waits for Cancel.
    let confirmSeconds = 3

    private let listener = Listener()
    private let island = IslandController()
    private var runner: RunnerClient?
    private var work: Task<Void, Never>?
    private var startup: Task<Void, Error>?
    private var meter: Timer?
    private var confirmation: CheckedContinuation<Bool, Never>?

    var canConfigure: Bool { !isRunning && !isStarting }

    private init() {
        NotificationCenter.default.addObserver(forName: .stardiveStopRequested, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.stop() }
        }
        NotificationCenter.default.addObserver(forName: .stardiveCancelRequested, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cancelPendingAction() }
        }
        listener.onPartial = { [weak self] text in self?.partial(text) }
        listener.onUtterance = { [weak self] text in self?.utterance(text) }
    }

    // MARK: - Lifecycle

    func start() async {
        guard canConfigure else { return }
        guard Preferences.shared.hasKey else {
            problem = "Add your free Google AI Studio key in Settings first."
            return
        }
        isStarting = true
        problem = ""
        show(.thinking, "Starting")
        let startup = Task {
            try await Listener.requestPermissions()
            try Task.checkCancellation()
            await island.start(.init(phase: .thinking, label: "Starting", heard: ""))
            runner = try await connectRunner()
            try Task.checkCancellation()
            try listener.start()
        }
        self.startup = startup
        do {
            try await startup.value
        } catch {
            self.startup = nil
            isStarting = false
            if !(error is CancellationError) { problem = describe(error) }
            listener.stop()
            runner = nil
            await island.end()
            show(.listening, "Tap Talk to start")
            return
        }
        self.startup = nil
        isStarting = false
        isRunning = true
        if !island.lastError.isEmpty { add(.problem, island.lastError) }
        meter = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.level = self.listener.level
            }
        }
        show(.listening, "Listening", detail: "Say what you want done.")
    }

    func stop() async {
        if let startup {
            startup.cancel()
            return
        }
        guard isRunning else { return }
        isRunning = false
        cancelWork()
        meter?.invalidate()
        meter = nil
        listener.stop()
        runner = nil
        level = 0
        heard = ""
        show(.listening, "Tap Talk to start")
        await island.end()
    }

    /// Runs a typed request, starting a session first if needed.
    func submit(_ text: String) async {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        if !isRunning { await start() }
        guard isRunning else { return }
        begin(request)
    }

    func cancelPendingAction() {
        confirmation?.resume(returning: false)
        confirmation = nil
    }

    func forgetRunner() {
        Keychain.remove(.runner)
    }

    // MARK: - Speech

    private func partial(_ text: String) {
        heard = text
        if !isWorking { island.set(state(.listening, "Listening", detail: text)) }
    }

    private func utterance(_ text: String) {
        heard = ""
        let words = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        if ["stop", "cancel", "never mind", "nevermind", "stop it"].contains(words) {
            if confirmation != nil { cancelPendingAction() }
            if isWorking {
                cancelWork()
                add(.reply, "Stopped.")
                show(.listening, "Listening", detail: "Stopped.")
            }
            return
        }
        begin(text)
    }

    // MARK: - Work

    /// Starts a request. A new request replaces one still running.
    private func begin(_ request: String) {
        cancelWork()
        guard let runner, let planner = Preferences.shared.makePlanner() else {
            add(.problem, "Add your Google AI Studio key in Settings.")
            return
        }
        add(.you, request)
        isWorking = true
        let agent = PhoneAgent(phone: runner, planner: planner)
        work = Task { [weak self] in
            let outcome: AgentOutcome
            do {
                outcome = try await agent.run(request, events: { event in
                    Task { @MainActor in self?.handle(event) }
                }, confirm: { what in
                    await self?.confirm(what) ?? false
                })
            } catch {
                return // Cancelled: whoever cancelled has updated the screen.
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.finish(outcome) }
        }
    }

    private func cancelWork() {
        cancelPendingAction()
        work?.cancel()
        work = nil
        isWorking = false
        countdown = nil
    }

    private func handle(_ event: AgentEvent) {
        guard isWorking else { return }
        switch event {
        case .thinking(let step):
            show(.thinking, step == 1 ? "Thinking" : "Looking", detail: entries.last(where: { $0.kind == .you })?.text ?? "")
        case .acting(let what):
            add(.step, what)
            show(.acting, Self.label(for: what), detail: what)
        case .confirming(let what):
            show(.confirming, "Confirm", detail: what)
        }
    }

    private func finish(_ outcome: AgentOutcome) {
        isWorking = false
        countdown = nil
        work = nil
        switch outcome {
        case .finished(let reply):
            add(.reply, reply)
            show(.done, "Done", detail: reply)
        case .cancelled:
            add(.reply, "Cancelled.")
            show(.listening, "Cancelled", detail: "Nothing was sent.")
        case .gaveUp(let reason), .failed(let reason):
            add(.problem, reason)
            show(.error, "Couldn't finish", detail: reason)
        }
        // Back to listening after the result has been seen.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, self.isRunning, !self.isWorking else { return }
            self.show(.listening, "Listening", detail: "Say what you want done.")
        }
    }

    /// Counts down before a risky action. True to go ahead; false when the user cancels.
    private func confirm(_ what: String) async -> Bool {
        confirmation?.resume(returning: false)
        let ticker = Task { [weak self] in
            guard let self else { return }
            for left in stride(from: self.confirmSeconds, through: 1, by: -1) {
                self.countdown = left
                self.island.set(self.state(.confirming, "Sending in", detail: what, countdown: left))
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            self.confirmation?.resume(returning: true)
            self.confirmation = nil
        }
        let approved = await withCheckedContinuation { continuation in
            confirmation = continuation
        }
        ticker.cancel()
        countdown = nil
        return approved
    }

    // MARK: - Runner

    /// Uses the stored pairing with the iCTRL runner, or asks the user to approve a new one.
    private func connectRunner() async throws -> RunnerClient {
        if let stored = Keychain.get(.runner),
           let credentials = try? JSONDecoder().decode(RunnerCredentials.self, from: Data(stored.utf8)) {
            let client = RunnerClient(credentials: credentials)
            do {
                _ = try await client.call("device_info")
                return client
            } catch RunnerError.unauthorized {
                Keychain.remove(.runner) // The runner forgot this key: pair again.
            }
        }
        show(.confirming, "Pairing", detail: "Tap Allow on the runner's pairing notification.")
        let client = RunnerClient(credentials: nil)
        let credentials = try await client.pair(clientName: "Stardive")
        Keychain.set(String(decoding: try JSONEncoder().encode(credentials), as: UTF8.self), for: .runner)
        return client
    }

    // MARK: - Display

    private func add(_ kind: Entry.Kind, _ text: String) {
        entries.append(Entry(kind: kind, text: text))
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
    }

    private func show(_ phase: Phase, _ label: String, detail: String = "") {
        self.phase = phase
        status = label
        island.set(state(phase, label, detail: detail))
    }

    private func state(_ phase: Phase, _ label: String, detail: String, countdown: Int? = nil) -> IslandController.State {
        .init(phase: phase, label: label, heard: detail, countdown: countdown)
    }

    private static func label(for what: String) -> String {
        if what.hasPrefix("tapped") { return "Tapping" }
        if what.hasPrefix("typed") { return "Typing" }
        if what.hasPrefix("opened") { return "Opening" }
        if what.hasPrefix("swiped") { return "Scrolling" }
        if what.hasPrefix("waited") { return "Waiting" }
        return "Working"
    }

    private func describe(_ error: Error) -> String {
        if let failure = error as? Listener.Failure { return failure.errorDescription ?? "\(failure)" }
        if case RunnerError.unreachable = error {
            return "Can't reach the iCTRL runner. Open the runner app first (see the install guide), then try again."
        }
        if let runner = error as? RunnerError { return runner.errorDescription ?? "\(runner)" }
        return error.localizedDescription
    }
}
