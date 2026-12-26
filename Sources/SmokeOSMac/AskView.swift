import AppKit
import SwiftUI
import SmokeOSCore

struct AskView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @FocusState private var questionFocused: Bool

    private let coral = Color(red: 0.91, green: 0.48, blue: 0.38)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            liveDisplay
            notificationBar
            questionBox
            answerArea
            Spacer(minLength: 0)
            footer
        }
        .padding(24)
        .frame(minWidth: 440, minHeight: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(coral)
        .onAppear { questionFocused = true }
        .onExitCommand {
            if model.isListening {
                model.cancelRecording()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            SmokeIconView(size: 48)
                .offset(y: model.notificationJump ? -6 : 0)
                .animation(.spring(response: 0.28, dampingFraction: 0.45), value: model.notificationJump)
            VStack(alignment: .leading, spacing: 4) {
                Text("Smoke")
                    .font(.title2.weight(.semibold))
                HStack(spacing: 8) {
                    Text(model.modeText == "live" ? "Live" : "Demo")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(coral.opacity(0.16))
                        .clipShape(Capsule())
                    if model.unreadCount > 0 {
                        Text(NotificationCopy.macLabel(count: model.unreadCount))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(coral)
                    }
                }
            }
            Spacer()
            Button("Simulator") {
                openWindow(id: "simulator")
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.borderless)
        }
    }

    private var liveDisplay: some View {
        PixelCanvas(frame: model.frame, scale: 7)
            .frame(maxWidth: .infinity)
            .padding(10)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(coral.opacity(0.28), lineWidth: 1)
            )
            .accessibilityLabel("Live 52 by 16 clock display")
    }

    @ViewBuilder
    private var notificationBar: some View {
        if model.unreadCount > 0 || model.showingNotifications {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button {
                        Task { await model.openNotifications() }
                    } label: {
                        Text(model.unreadCount > 0 ? NotificationCopy.macLabel(count: model.unreadCount) : "Updates")
                            .font(.callout.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    Button("Clear") {
                        Task { await model.clearNotifications() }
                    }
                    .buttonStyle(.borderless)
                }

                if model.showingNotifications {
                    ForEach(model.notifications.reversed()) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            if item.localTest {
                                Text("Local test")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.text)
                                .font(.callout)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .padding(12)
            .background(coral.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        if model.modeText != "live" {
            Button("Simulate notification") {
                Task { await model.simulateDemoNotification() }
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        if !model.notificationStatus.isEmpty {
            Text(model.notificationStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var questionBox: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Ask Smoke or say open Safari", text: $model.question, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.title3)
                .lineLimit(2...4)
                .focused($questionFocused)
                .onSubmit {
                    Task { await model.askTyped() }
                }
                .padding(14)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )

            HStack(spacing: 12) {
                Button {
                    Task { await model.toggleMacDictation() }
                } label: {
                    Label(model.isMacDictating ? "Stop" : "Dictate", systemImage: model.isMacDictating ? "stop.fill" : "mic.fill")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.isBusy || model.isDialHolding)
                .help(model.isMacDictating ? "Click to stop dictation" : "Click to start dictation")

                if model.isMacDictating {
                    Text(model.recordingElapsedLabel)
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .foregroundStyle(coral)
                        .accessibilityLabel("Recording time \(model.recordingElapsedLabel)")
                }

                Spacer()

                Button("Send") {
                    Task { await model.askTyped() }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isBusy || model.isListening || model.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    @ViewBuilder
    private var answerArea: some View {
        if model.isBusy {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(model.statusText)
                    .foregroundStyle(.secondary)
            }
        }

        if !model.answer.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Smoke")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(coral)
                Text(model.answer)
                    .font(.title3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !model.latencyText.isEmpty {
                    Text(model.latencyText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }

        if model.canCheckAgain {
            Button("Check again") {
                Task { await model.checkAgain() }
            }
            .disabled(model.isBusy)
        }

        if !model.errorText.isEmpty {
            Text(model.errorText)
                .foregroundStyle(.red)
                .textSelection(.enabled)
        }
    }

    private var footer: some View {
        HStack {
            Text("Local commands such as timer 25 and open Safari stay on this Mac.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
        }
    }
}
