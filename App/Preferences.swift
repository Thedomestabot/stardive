import Foundation
import PhoneAgent

/// Choices remembered on this iPhone.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()

    @Published var model: GeminiModel {
        didSet { defaults.set(model.rawValue, forKey: "model") }
    }
    /// Ask a second free model when the first one's quota runs out.
    @Published var useBackupModel: Bool {
        didSet { defaults.set(useBackupModel, forKey: "useBackupModel") }
    }
    /// Thinking effort for Gemini 3 models: "minimal", "low", "medium" or "high".
    @Published var thinking: String {
        didSet { defaults.set(thinking, forKey: "thinking") }
    }
    @Published private(set) var hasKey: Bool

    private let defaults = UserDefaults.standard

    private init() {
        model = GeminiModel(rawValue: defaults.string(forKey: "model") ?? "") ?? .flash
        useBackupModel = defaults.object(forKey: "useBackupModel") as? Bool ?? true
        thinking = defaults.string(forKey: "thinking") ?? "low"
        hasKey = Keychain.get(.geminiKey) != nil
    }

    /// The model asked when `model` is out of quota.
    var backupModel: GeminiModel {
        model == .flashLite ? .flash : .flashLite
    }

    func keyDidChange() {
        hasKey = Keychain.get(.geminiKey) != nil
    }

    /// The planner for the current choices, or nil without a key.
    func makePlanner() -> (any ActionPlanner)? {
        guard let key = Keychain.get(.geminiKey) else { return nil }
        let primary = GeminiPlanner(client: GeminiClient(apiKey: key, model: model.rawValue), thinkingLevel: thinking)
        guard useBackupModel else { return primary }
        let backup = GeminiPlanner(client: GeminiClient(apiKey: key, model: backupModel.rawValue), thinkingLevel: thinking)
        return FallbackPlanner(primary: primary, secondary: backup)
    }
}
