import AppIntents
import SwiftUI

@main
struct StardiveApp: App {
    @StateObject private var session = Session.shared
    @StateObject private var preferences = Preferences.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .environmentObject(preferences)
                .preferredColorScheme(.dark)
        }
    }
}

/// Starts a session from the Action Button, Shortcuts or Siri. It opens the app because iOS
/// only lets an app start recording and a Live Activity while it is in front.
struct StartSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Stardive"
    static var description = IntentDescription("Start listening so you can tell your iPhone what to do.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await Session.shared.start()
        return .result()
    }
}

struct StardiveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSessionIntent(),
            phrases: ["Start \(.applicationName)"],
            shortTitle: "Start Stardive",
            systemImageName: "waveform"
        )
    }
}
