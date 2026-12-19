import Foundation
import StardiveProtocol
import XCTest
@testable import PhoneAgent

/// A phone that records what it was asked to do.
final class FakePhone: PhoneControl, @unchecked Sendable {
    let lock = NSLock()
    var performed: [Action] = []
    var looks = 0
    var failOn: Action?
    let screen = Observation(jpeg: Data([1]), width: 400, height: 800, elements: [
        ScreenElement(index: 1, kind: "Button", label: "Send", x: 300, y: 700, width: 80, height: 40),
    ])

    func observe(includeImage: Bool) async throws -> Observation {
        lock.withLock { looks += 1 }
        return screen
    }

    func perform(_ action: Action, decidedFrom observation: Observation) async throws {
        try lock.withLock {
            if action == failOn { throw URLError(.timedOut) }
            performed.append(action)
        }
    }
}

/// A planner that answers from a script, one entry per step, and records its requests.
final class ScriptedPlanner: ActionPlanner, @unchecked Sendable {
    let lock = NSLock()
    var script: [Result<[PlannedAction], Error>]
    var requests: [PlanRequest] = []
    let name = "scripted"

    init(_ script: [Result<[PlannedAction], Error>]) { self.script = script }

    func plan(_ request: PlanRequest) async throws -> [PlannedAction] {
        try lock.withLock {
            requests.append(request)
            guard !script.isEmpty else { return [PlannedAction(.wait(seconds: 1))] }
            return try script.removeFirst().get()
        }
    }
}

final class PhoneAgentTests: XCTestCase {
    func agent(_ phone: FakePhone, _ planner: ScriptedPlanner, steps: Int = 25) -> PhoneAgent {
        var config = AgentConfig()
        config.maxSteps = steps
        return PhoneAgent(phone: phone, planner: planner, config: config, sleep: { _ in })
    }

    func testRunsUntilFinishAndRecordsHistory() async throws {
        let phone = FakePhone()
        let planner = ScriptedPlanner([
            .success([PlannedAction(.open(app: "Messages"))]),
            .success([PlannedAction(.tap(element: 1))]),
            .success([PlannedAction(.done(summary: "All done"))]),
        ])
        let outcome = try await agent(phone, planner).run("do it", confirm: { _ in true })
        XCTAssertEqual(outcome, .finished("All done"))
        XCTAssertEqual(phone.performed, [.open(app: "Messages"), .tap(element: 1)])
        XCTAssertEqual(planner.requests.last?.history.map(\.target), ["", "Send"])
        XCTAssertEqual(planner.requests.last?.step, 3)
    }

    func testRiskyActionWaitsForConfirmation() async throws {
        let phone = FakePhone()
        let planner = ScriptedPlanner([.success([PlannedAction(.tap(element: 1), risky: true)])])
        let asked = Box<[String]>([])
        let outcome = try await agent(phone, planner).run("send", confirm: { what in
            asked.mutate { $0.append(what) }
            return false
        })
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(asked.value, ["tapped \"Send\""])
        XCTAssertTrue(phone.performed.isEmpty)
    }

    func testStopsBatchAfterScreenChangingAction() async throws {
        let phone = FakePhone()
        let planner = ScriptedPlanner([
            .success([PlannedAction(.tap(element: 1)), PlannedAction(.tap(element: 1)),
                      PlannedAction(.type(text: "hi")), PlannedAction(.enter),
                      PlannedAction(.open(app: "Notes")), PlannedAction(.tap(element: 1))]),
            .success([PlannedAction(.done(summary: "ok"))]),
        ])
        _ = try await agent(phone, planner).run("x", confirm: { _ in true })
        XCTAssertEqual(phone.performed, [.tap(element: 1), .tap(element: 1), .type(text: "hi"), .enter])
    }

    func testFailedActionIsReportedToTheModel() async throws {
        let phone = FakePhone()
        phone.failOn = .swipe(.up)
        let planner = ScriptedPlanner([
            .success([PlannedAction(.swipe(.up))]),
            .success([PlannedAction(.done(summary: "ok"))]),
        ])
        _ = try await agent(phone, planner).run("x", confirm: { _ in true })
        XCTAssertTrue(planner.requests[1].history[0].outcome.hasPrefix("failed:"))
    }

    func testTransientModelErrorRetriesThenGivesUp() async throws {
        let phone = FakePhone()
        let retried = ScriptedPlanner([.failure(GeminiError.server(503, "")), .success([PlannedAction(.done(summary: "ok"))])])
        let first = try await agent(phone, retried).run("x", confirm: { _ in true })
        XCTAssertEqual(first, .finished("ok"))
        let broken = ScriptedPlanner([.failure(GeminiError.rateLimited(retryAfter: nil)), .failure(GeminiError.rateLimited(retryAfter: nil))])
        let second = try await agent(phone, broken).run("x", confirm: { _ in true })
        XCTAssertEqual(second, .failed(GeminiError.rateLimited(retryAfter: nil).description))
        let badKey = ScriptedPlanner([.failure(GeminiError.badKey)])
        let third = try await agent(phone, badKey).run("x", confirm: { _ in true })
        XCTAssertEqual(third, .failed(GeminiError.badKey.description))
    }

    func testStepLimitAndRepetitionNote() async throws {
        let phone = FakePhone()
        let planner = ScriptedPlanner(Array(repeating: .success([PlannedAction(.tap(element: 1))]), count: 5))
        let outcome = try await agent(phone, planner, steps: 5).run("x", confirm: { _ in true })
        XCTAssertEqual(outcome, .gaveUp("Stopped after 5 steps without finishing."))
        XCTAssertTrue(planner.requests[3].notes.first?.contains("last 3 actions") == true)
        XCTAssertTrue(planner.requests[2].notes.isEmpty)
    }

    func testFallbackPlannerUsesSecondOnTransientError() async throws {
        let primary = ScriptedPlanner([.failure(GeminiError.rateLimited(retryAfter: 60)), .failure(GeminiError.badKey)])
        let secondary = ScriptedPlanner([.success([PlannedAction(.home)])])
        let fallback = FallbackPlanner(primary: primary, secondary: secondary)
        let request = PlanRequest(instruction: "x", observation: FakePhone().screen)
        let first = try await fallback.plan(request)
        XCTAssertEqual(first, [PlannedAction(.home)])
        do {
            _ = try await fallback.plan(request)
            XCTFail("a bad key should not fall back")
        } catch {
            XCTAssertEqual(error as? GeminiError, .badKey)
        }
    }

    func testCancellationStopsTheRun() async throws {
        let phone = FakePhone()
        let planner = ScriptedPlanner([])
        let agent = PhoneAgent(phone: phone, planner: planner, config: AgentConfig(),
                               sleep: { _ in try await Task.sleep(nanoseconds: 50_000_000) })
        let task = Task { try await agent.run("x", confirm: { _ in true }) }
        try await Task.sleep(nanoseconds: 20_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {}
    }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T { lock.withLock { stored } }
    func mutate(_ change: (inout T) -> Void) { lock.withLock { change(&stored) } }
}
