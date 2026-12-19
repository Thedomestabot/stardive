import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var preferences: Preferences
    @State private var showingSettings = false
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 16) {
            header

            if !preferences.hasKey {
                Button { showingSettings = true } label: {
                    Label("Add your free Gemini key to get started", systemImage: "key.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(12)
                        .background(.green.opacity(0.18), in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
            }

            StatusCard()
                .padding(.horizontal, 20)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if session.entries.isEmpty {
                            Hints().padding(.top, 8)
                        }
                        ForEach(session.entries) { entry in
                            EntryRow(entry: entry).id(entry.id)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .onChange(of: session.entries.count) {
                    if let last = session.entries.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }

            if !session.problem.isEmpty {
                Text(session.problem)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            inputBar
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .onChange(of: session.canConfigure) { _, idle in
            if !idle { showingSettings = false }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Stardive").font(.largeTitle.weight(.bold))
                Text(preferences.model.title + " · free")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Settings", systemImage: "gearshape") { showingSettings = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .disabled(!session.canConfigure)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
    }

    private var inputBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                TextField("Or type a request…", text: $typed)
                    .focused($typing)
                    .submitLabel(.go)
                    .onSubmit(send)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(.white.opacity(0.08), in: .capsule)
                Button("Send", systemImage: "arrow.up.circle.fill", action: send)
                    .labelStyle(.iconOnly)
                    .font(.title)
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty || session.isStarting)
            }

            Button {
                Task {
                    if session.isRunning || session.isStarting { await session.stop() } else { await session.start() }
                }
            } label: {
                Label(talkTitle, systemImage: session.isRunning || session.isStarting ? "stop.fill" : "waveform")
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(session.isRunning || session.isStarting ? .red : .blue)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }

    private var talkTitle: String {
        if session.isStarting { return "Cancel" }
        return session.isRunning ? "Stop" : "Talk"
    }

    private func send() {
        let text = typed
        typed = ""
        typing = false
        Task { await session.submit(text) }
    }
}

private struct StatusCard: View {
    @EnvironmentObject private var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: session.phase.symbol)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                Text(session.status).font(.headline)
                Spacer()
                if let seconds = session.countdown {
                    Button("Cancel (\(seconds))", systemImage: "xmark") { session.cancelPendingAction() }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                }
            }
            if session.isRunning {
                GeometryReader { geometry in
                    Capsule().fill(.white.opacity(0.08))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.cyan)
                                .frame(width: max(6, geometry.size.width * CGFloat(session.level)))
                                .animation(.linear(duration: 0.1), value: session.level)
                        }
                }
                .frame(height: 6)
            }
            if !session.heard.isEmpty {
                Text(session.heard).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 16))
    }

    private var tint: Color {
        switch session.phase {
        case .listening: .cyan
        case .thinking: .indigo
        case .acting: .blue
        case .confirming: .orange
        case .done: .green
        case .error: .red
        }
    }
}

private struct EntryRow: View {
    let entry: Session.Entry

    var body: some View {
        switch entry.kind {
        case .you:
            Text(entry.text)
                .padding(10)
                .background(.blue.opacity(0.25), in: .rect(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .step:
            Label(entry.text, systemImage: "hand.tap")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .reply:
            Text(entry.text)
                .padding(10)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 12))
        case .problem:
            Label(entry.text, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
    }
}

private struct Hints: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Try saying").font(.subheadline.weight(.semibold))
            ForEach(["“What's 25 times 17 on the calculator?”",
                     "“Open Settings and turn on Dark Mode.”",
                     "“Set a timer for 10 minutes.”",
                     "“Search YouTube for lo-fi beats.”"], id: \.self) { hint in
                Text(hint).foregroundStyle(.secondary)
            }
            Text("Say “stop” any time. Anything that sends, pays or deletes waits 3 seconds so you can cancel.")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
    }
}
