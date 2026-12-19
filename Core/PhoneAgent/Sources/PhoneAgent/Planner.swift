import Foundation
import StardiveProtocol

/// One action a model decided on, and whether it needs the user's go-ahead first.
public struct PlannedAction: Sendable, Equatable {
    public var action: Action
    /// Sends, posts, pays, buys, deletes, calls, or otherwise can't be undone.
    public var risky: Bool

    public init(_ action: Action, risky: Bool = false) {
        self.action = action
        self.risky = risky
    }
}

/// What the agent asks a model each step.
public struct PlanRequest: Sendable {
    public var instruction: String
    public var observation: Observation
    public var history: [CompletedStep]
    public var step: Int
    public var maxSteps: Int
    /// Extra guidance for this step, such as a warning that the last actions repeated.
    public var notes: [String]

    public init(instruction: String, observation: Observation, history: [CompletedStep] = [],
                step: Int = 1, maxSteps: Int = 25, notes: [String] = []) {
        self.instruction = instruction
        self.observation = observation
        self.history = history
        self.step = step
        self.maxSteps = maxSteps
        self.notes = notes
    }
}

/// Decides the next actions from one look at the screen.
public protocol ActionPlanner: Sendable {
    var name: String { get }
    func plan(_ request: PlanRequest) async throws -> [PlannedAction]
}

/// Asks `primary`, and `secondary` when `primary` fails with a transient error such as a used-up
/// free quota.
public struct FallbackPlanner: ActionPlanner {
    public let primary: any ActionPlanner
    public let secondary: any ActionPlanner

    public init(primary: any ActionPlanner, secondary: any ActionPlanner) {
        self.primary = primary
        self.secondary = secondary
    }

    public var name: String { "\(primary.name) → \(secondary.name)" }

    public func plan(_ request: PlanRequest) async throws -> [PlannedAction] {
        do {
            return try await primary.plan(request)
        } catch let error as GeminiError where error.isTransient {
            return try await secondary.plan(request)
        }
    }
}

/// Plans with a Gemini model through function calling. Each step is one stateless request: the
/// instruction, what was done so far, the element list and the screenshot.
public struct GeminiPlanner: ActionPlanner {
    public let client: GeminiClient
    /// "low" keeps Gemini 3's thinking short so actions come back quickly; nil uses the model default.
    public var thinkingLevel: String?
    public var sendsScreenshot: Bool
    private let sleep: @Sendable (Double) async throws -> Void

    public init(client: GeminiClient, thinkingLevel: String? = "low", sendsScreenshot: Bool = true,
                sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        self.client = client
        self.thinkingLevel = thinkingLevel
        self.sendsScreenshot = sendsScreenshot
        self.sleep = sleep
    }

    public var name: String { client.model }

    public func plan(_ request: PlanRequest) async throws -> [PlannedAction] {
        var thinking = thinkingLevel
        var attempt = 0
        while true {
            attempt += 1
            do {
                let response = try await client.generate(Prompt.request(for: request, thinkingLevel: thinking,
                                                                       sendsScreenshot: sendsScreenshot))
                return try Prompt.actions(from: response, observation: request.observation)
            } catch GeminiError.badRequest(let message) where thinking != nil && message.localizedCaseInsensitiveContains("think") {
                // A model without thinking levels: ask again without one.
                thinking = nil
            } catch let error as GeminiError where error.isTransient && attempt < 2 {
                if case .rateLimited(let after) = error {
                    // Wait for short limits (per-minute); a long one (per-day) won't clear soon.
                    guard let after, after <= 8 else { throw error }
                    try await sleep(after)
                } else {
                    try await sleep(0.5)
                }
            }
        }
    }
}
