import AppKit
import SwiftUI
import SmokeOSCore

struct AskView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var questionFocused: Bool
    @State private var copied = false

    private var demo: Bool { model.modeText != "live" }
    private var canSend: Bool {
        !model.isBusy && model.voiceSource == nil && !model.isListening &&
            !model.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            display
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    answerArea
                    if !model.notificationStatus.isEmpty {
                        Text(model.notificationStatus)
                            .font(.callout)
                            .foregroundStyle(SmokeStyle.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }
            .id(model.answer)
            .scrollBounceBehavior(.basedOnSize)
            questionBox
        }
        .frame(maxWidth: 650)
        .padding(20)
        .frame(minWidth: 460, maxWidth: .infinity, minHeight: 516, maxHeight: .infinity)
        .background(SmokeStyle.background)
        .tint(SmokeStyle.accent)
        .onAppear { questionFocused = true }
        .onExitCommand {
            if model.voiceSource != nil { model.cancelRecording() }
        }
        .sheet(isPresented: $model.showingNotifications) { inbox }
    }

    private var header: some View {
        HStack(spacing: 10) {
            SmokeIconView(size: 48)
                .offset(y: !reduceMotion && model.notificationJump ? -6 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.5), value: model.notificationJump)
            VStack(alignment: .leading, spacing: 3) {
                Text("smokeOS")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                HStack(spacing: 6) {
                    Circle()
                        .fill(demo || model.slackConnectionStatus != .connected ? SmokeStyle.accent : SmokeStyle.live)
                        .frame(width: 7, height: 7)
                    Text(demo ? "Offline demo" : model.slackConnectionStatus == .connected
                         ? "Live · #smokeos-test" : "Check Slack connection")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(SmokeStyle.secondary)
                }
            }
            Spacer()
            Button {
                if model.unreadCount > 0 {
                    Task { await model.openNotifications() }
                } else {
                    model.showingNotifications = true
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.unreadCount > 0 ? "bell.fill" : "bell")
                    if model.unreadCount > 0 { Text("\(model.unreadCount) new").monospacedDigit() }
                }
            }
            .buttonStyle(SmokeButton(prominent: model.unreadCount > 0))
            .accessibilityLabel("Notifications, \(model.unreadCount) unread")
            .help("Open notifications and mark them read")
            SettingsLink {
                Image(systemName: "gearshape")
            }
            .buttonStyle(SmokeButton())
            .accessibilityLabel("Settings")
            .help("Open smokeOS settings")
        }
    }

    private var display: some View {
        VStack(spacing: 8) {
            SmokeDisplay(frame: model.assistantFrame, scale: 7.5)
                .accessibilityValue(model.statusText)
            HStack {
                Text("52 × 16")
                    .monospacedDigit()
                Text("·")
                Text(model.connected ? model.statusText.capitalized : "Disconnected")
                Spacer()
                Button {
                    openWindow(id: "simulator")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Simulator", systemImage: "macwindow.badge.plus")
                }
                .buttonStyle(.borderless)
                .help("Open the TC002 simulator and dial controls")
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(SmokeStyle.secondary)
            .padding(.horizontal, 3)
        }
    }

    private var questionBox: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("", text: $model.question, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.title3)
                .lineLimit(2...4)
                .overlay(alignment: .topLeading) {
                    if model.question.isEmpty {
                        Text("Ask Smoke…")
                            .font(.title3)
                            .foregroundStyle(SmokeStyle.secondary)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .focused($questionFocused)
                .onSubmit(send)
                .accessibilityLabel("Question for Smoke")
            HStack(spacing: 10) {
                Button {
                    Task {
                        await model.toggleMacDictation()
                        if !model.isListening { questionFocused = true }
                    }
                } label: {
                    if model.changingCapture && model.voiceSource != nil {
                        Text(model.isListening ? "Transcribing…" : "Opening mic…")
                    } else {
                        Label(model.isMacDictating ? "Stop" : "Dictate",
                              systemImage: model.isMacDictating ? "stop.fill" : "mic")
                    }
                }
                .buttonStyle(SmokeButton())
                .disabled(model.isBusy || model.isDialHolding || model.changingCapture)
                .help(model.isMacDictating ? "Stop and review the transcript" : "Click to dictate, then click again to review")
                if model.voiceSource != nil && !model.changingCapture {
                    Text(model.recordingElapsedLabel)
                        .monospacedDigit()
                        .foregroundStyle(SmokeStyle.accent)
                        .accessibilityLabel("Recording time \(model.recordingElapsedLabel)")
                }
                if model.voiceSource != nil {
                    Button("Cancel") { model.cancelRecording() }
                        .buttonStyle(.borderless)
                }
                Spacer()
                Button(action: send) {
                    HStack(spacing: 8) {
                        Text("Send")
                        Image(systemName: "arrow.up").fontWeight(.bold)
                    }
                }
                .buttonStyle(SmokeButton(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSend)
            }
        }
        .padding(14)
        .background(SmokeStyle.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(questionFocused ? SmokeStyle.accent : SmokeStyle.line, lineWidth: questionFocused ? 1.5 : 1))
    }

    private func send() {
        guard canSend else { return }
        Task { await model.askTyped() }
    }

    @ViewBuilder
    private var answerArea: some View {
        if model.isBusy {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(model.statusText.capitalized).foregroundStyle(SmokeStyle.secondary)
            }
        } else if model.answer.isEmpty && model.errorText.isEmpty && !model.canCheckAgain {
            Text("Try on this Mac")
                .font(.headline)
            HStack(spacing: 8) {
                suggestion("timer 25", icon: "timer")
                suggestion("open Safari", icon: "safari")
                if demo {
                    Button {
                        Task { await model.simulateDemoNotification() }
                    } label: {
                        Label("Test notification", systemImage: "bell.badge")
                    }
                    .buttonStyle(SmokeButton())
                    .help("Simulate a notification without contacting Slack")
                }
            }
        }

        if !model.answer.isEmpty {
            HStack {
                Text("Smoke").font(.headline)
                if !model.latencyText.isEmpty {
                    Text(model.latencyText)
                        .font(.caption)
                        .foregroundStyle(SmokeStyle.secondary)
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.answer, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .task(id: copied) {
                    if copied {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
            }
            Text(model.answer)
                .font(.title3)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !model.errorText.isEmpty {
            Text(model.errorText)
                .foregroundStyle(.red)
                .textSelection(.enabled)
        }
        if model.canCheckAgain {
            Button("Check again") { Task { await model.checkAgain() } }
                .buttonStyle(SmokeButton())
                .disabled(model.isBusy || model.isListening)
        }
    }

    private func suggestion(_ command: String, icon: String) -> some View {
        Button {
            model.question = command
            questionFocused = true
        } label: {
            Label(command, systemImage: icon)
        }
        .buttonStyle(SmokeButton())
        .disabled(model.isListening || model.isBusy)
        .help("Fill in this local command for review")
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Notifications")
                    .font(.title2.bold())
                Spacer()
                if !model.notifications.isEmpty {
                    Button("Clear all") { Task { await model.clearNotifications() } }
                        .buttonStyle(.borderless)
                }
                Button("Done") { model.showingNotifications = false }
                    .keyboardShortcut(.cancelAction)
            }
            if model.notifications.isEmpty {
                ContentUnavailableView("No updates yet", systemImage: "bell")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(model.notifications.reversed()) { item in
                            Divider()
                            HStack {
                                Text(item.localTest ? "Local test" : "Smoke").fontWeight(.semibold)
                                if !item.read { Text("New").foregroundStyle(SmokeStyle.accent) }
                                Spacer()
                                Text(item.receivedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.callout)
                                    .foregroundStyle(SmokeStyle.secondary)
                            }
                            Text(item.text)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 420, height: 320)
        .background(SmokeStyle.background)
    }
}
