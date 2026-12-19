import PhoneAgent
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var session: Session
    @State private var confirmingForget = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        KeyEditor()
                    } label: {
                        HStack {
                            Label("Google AI Studio key", systemImage: "key.fill")
                            Spacer()
                            Text(preferences.hasKey ? "Saved" : "Add")
                                .foregroundStyle(preferences.hasKey ? Color.green : Color.accentColor)
                        }
                    }
                } header: {
                    Text("Gemini")
                } footer: {
                    Text("Free from aistudio.google.com, no card needed. Kept in this iPhone's Keychain.")
                }

                Section {
                    ForEach(GeminiModel.allCases, id: \.self) { model in
                        Button {
                            preferences.model = model
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(model.title).foregroundStyle(.primary)
                                    Text(model.blurb).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if preferences.model == model {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                    Toggle("Use a backup model when out of quota", isOn: $preferences.useBackupModel)
                    Picker("Thinking", selection: $preferences.thinking) {
                        Text("Minimal (fastest)").tag("minimal")
                        Text("Low").tag("low")
                        Text("Medium").tag("medium")
                        Text("High (most careful)").tag("high")
                    }
                } header: {
                    Text("Model")
                } footer: {
                    Text("The backup is \(preferences.backupModel.title), which has its own free quota. More thinking is more accurate but slower.")
                }

                Section {
                    Button("Forget runner pairing", role: .destructive) { confirmingForget = true }
                } header: {
                    Text("iCTRL runner")
                } footer: {
                    Text("Stardive will ask the runner to pair again next time you tap Talk.")
                }

                Section("Privacy") {
                    Text("While a request runs, Stardive sends screenshots and the on-screen text of your iPhone to Google's Gemini API. On the free tier Google may use that data to improve its products, so don't use Stardive on screens you wouldn't share. Speech is recognised by Apple, on-device when supported.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Credits") {
                    Text("Stardive was created by Daniel Ou (github.com/DanielOu1208/stardive). The on-phone runner is iCTRL by OpenMinis (github.com/OpenMinis/iCTRL). Both Apache 2.0. This version swaps in free Gemini models.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .alert("Forget the runner pairing?", isPresented: $confirmingForget) {
                Button("Forget", role: .destructive) { session.forgetRunner() }
                Button("Cancel", role: .cancel) {}
            }
            .disabled(!session.canConfigure)
        }
    }
}

private struct KeyEditor: View {
    @EnvironmentObject private var preferences: Preferences
    @State private var draft = ""
    @State private var checking = false
    @State private var result: GeminiClient.KeyCheck?
    @State private var saveFailed = false

    private var cleaned: String? {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return value
    }

    var body: some View {
        Form {
            Section {
                Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                    Label("Get a free key from Google AI Studio", systemImage: "arrow.up.right.square")
                }
            } footer: {
                Text("Sign in with your Google account, tap Create API key, then copy it and paste it below.")
            }

            Section {
                SecureField(preferences.hasKey ? "Paste a new key to replace it" : "Paste API key", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .onChange(of: draft) { result = nil }
                Button {
                    Task { await saveAndCheck() }
                } label: {
                    HStack {
                        Text("Save and test")
                        Spacer()
                        if checking { ProgressView() }
                    }
                }
                .disabled(cleaned == nil || checking)
                if let result {
                    Label(result.message, systemImage: result == .accepted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(result == .accepted ? Color.green : Color.orange)
                        .font(.subheadline)
                }
                if saveFailed {
                    Text("Couldn't save to the Keychain. Try again.").foregroundStyle(.red)
                }
            } header: {
                Text("API key")
            }

            if preferences.hasKey {
                Section {
                    Button("Test saved key") {
                        Task {
                            guard let key = Keychain.get(.geminiKey) else { return }
                            checking = true
                            result = await GeminiClient.check(key: key)
                            checking = false
                        }
                    }
                    Button("Remove key", role: .destructive) {
                        Keychain.remove(.geminiKey)
                        preferences.keyDidChange()
                        result = nil
                    }
                }
            }
        }
        .navigationTitle("Gemini key")
    }

    private func saveAndCheck() async {
        guard let key = cleaned else { return }
        checking = true
        let check = await GeminiClient.check(key: key)
        checking = false
        result = check
        // Keep a key Google rejected out of the Keychain; save it when the check merely couldn't run.
        guard check != .rejected else { return }
        saveFailed = !Keychain.set(key, for: .geminiKey)
        if !saveFailed { draft = "" }
        preferences.keyDidChange()
    }
}
