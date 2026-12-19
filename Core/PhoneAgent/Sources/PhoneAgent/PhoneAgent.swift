import Foundation
import StardiveProtocol

/// What the agent is doing, for the screen and the Dynamic Island.
public enum AgentEvent: Sendable, Equatable {
    /// Looking at the screen and asking the model.
    case thinking(step: Int)
    /// About to perform an action; the text says what, such as `tapped "Send"`.
    case acting(String)
    /// A risky action is waiting for the user; the countdown runs in the app.
    case confirming(String)
}

/// How a request ended.
public enum AgentOutcome: Sendable, Equatable {
    /// The model called finish; its reply to the user.
    case finished(String)
    /// The user cancelled a risky action.
    case cancelled
    /// The step limit was reached.
    case gaveUp(String)
    case failed(String)
}

public struct AgentConfig: Sendable {
    public var maxSteps = 25
    /// How long to let the screen settle after acting before looking again, in seconds.
    public var settleDelay = 0.8
    /// Longer settle after opening an app.
    public var openSettleDelay = 1.5
    /// Give up after this many model failures in a row.
    public var maxModelFailures = 2

    public init() {}
}

/// Carries out one spoken or typed request: look, ask the model, act, repeat until it finishes.
///
/// Cancel the task running `run` to stop at once. Risky actions wait for `confirm`.
public struct PhoneAgent: Sendable {
    public typealias Confirm = @Sendable (_ what: String) async -> Bool
    public typealias Events = @Sendable (AgentEvent) -> Void

    public let phone: any PhoneControl
    public let planner: any ActionPlanner
    public var config: AgentConfig
    private let sleep: @Sendable (Double) async throws -> Void

    public init(phone: any PhoneControl, planner: any ActionPlanner, config: AgentConfig = AgentConfig(),
                sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        self.phone = phone
        self.planner = planner
        self.config = config
        self.sleep = sleep
    }

    public func run(_ instruction: String, events: Events = { _ in },
                    confirm: Confirm) async throws -> AgentOutcome {
        var history: [CompletedStep] = []
        var failures = 0
        for step in 1...max(1, config.maxSteps) {
            try Task.checkCancellation()
            events(.thinking(step: step))
            let observation: Observation
            do {
                observation = try await phone.observe(includeImage: true)
            } catch let error as CancellationError {
                throw error
            } catch {
                return .failed("Couldn't read the screen: \(error.localizedDescription)")
            }

            let plan: [PlannedAction]
            do {
                plan = try await planner.plan(PlanRequest(
                    instruction: instruction, observation: observation, history: history,
                    step: step, maxSteps: config.maxSteps, notes: Self.notes(for: history)))
                failures = 0
            } catch let error as CancellationError {
                throw error
            } catch let error as GeminiError {
                failures += 1
                guard error.isTransient, failures < config.maxModelFailures else { return .failed(error.description) }
                try await sleep(1)
                continue
            } catch {
                return .failed(error.localizedDescription)
            }

            var settle = config.settleDelay
            for (position, planned) in plan.enumerated() {
                try Task.checkCancellation()
                let action = planned.action
                if case .done(let summary) = action { return .finished(summary) }
                guard action.touchesPhone else { continue }

                let target = Self.target(of: action, in: observation)
                let what = Prompt.describe(action, target: target)
                if planned.risky {
                    events(.confirming(what))
                    guard await confirm(what) else { return .cancelled }
                    try Task.checkCancellation()
                }
                events(.acting(what))
                do {
                    try await phone.perform(action, decidedFrom: observation)
                    history.append(CompletedStep(action: action, target: target))
                } catch let error as CancellationError {
                    throw error
                } catch {
                    history.append(CompletedStep(action: action, target: target,
                                                 outcome: "failed: \(Prompt.clip(error.localizedDescription, 120))"))
                    break
                }
                if case .open = action { settle = config.openSettleDelay }
                // Element numbers and points belong to the screen they were decided from: stop
                // once an action may have changed it, unless the next one doesn't depend on it.
                guard position + 1 < plan.count, Self.canFollow(action, with: plan[position + 1].action) else { break }
            }
            try await sleep(settle)
        }
        return .gaveUp("Stopped after \(config.maxSteps) steps without finishing.")
    }

    /// Whether `next` can run from the same look at the screen as `previous`.
    static func canFollow(_ previous: Action, with next: Action) -> Bool {
        switch (previous, next) {
        case (_, .done), (_, .wait), (.type, .enter), (.wait, _): true
        case (.tap, .type), (.tapPoint, .type): true
        default: previous.isTap && next.isTap
        }
    }

    /// The label of what a tap touches, so later steps know what was tapped.
    static func target(of action: Action, in observation: Observation) -> String {
        switch action {
        case .tap(let index):
            guard let element = observation.element(index) else { return "" }
            return element.label.isEmpty ? element.identifier : element.label
        case .tapPoint(let x, let y):
            let hit = observation.elements
                .filter { x >= $0.x && x <= $0.x + $0.width && y >= $0.y && y <= $0.y + $0.height }
                .min { $0.width * $0.height < $1.width * $1.height }
            return hit?.label ?? ""
        default:
            return ""
        }
    }

    /// A warning when the last three actions were the same, which usually means they aren't working.
    static func notes(for history: [CompletedStep]) -> [String] {
        let last = history.suffix(3)
        guard last.count == 3, let first = last.first,
              last.allSatisfy({ $0.action == first.action && $0.target == first.target }) else { return [] }
        return ["Your last 3 actions were all \"\(Prompt.describe(first.action, target: first.target))\" and may not be working. Try something different, or finish and explain."]
    }
}
