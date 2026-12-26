import SwiftUI
import SmokeOSCore

struct SimulatorView: View {
    @ObservedObject var model: AppModel
    @State private var knobAngle: Double = 0
    @State private var lastDrag: Double = 0
    @State private var knobMoved = false
    @State private var holdStarted = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                SmokeIconView(size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("TC002 Simulator")
                        .font(.title2.weight(.semibold))
                    Text(model.awtrixScreenTitle)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.connected ? "Disconnect" : "Reconnect") {
                    Task {
                        await model.handleSimulator(model.connected ? .disconnected : .connected)
                    }
                }
            }

            PixelCanvas(frame: model.frame, scale: 10)
                .frame(maxWidth: .infinity)

            HStack(alignment: .center, spacing: 22) {
                controlButton("−", help: "Left button. The guide below lists what it does on this screen.") { phase in
                    Task { await send(.minus, phase: phase) }
                }
                controlButton("Center", help: "Center button. Press to go back or open notifications. Hold for half a second to open the app switcher.") { phase in
                    Task { await send(.center, phase: phase) }
                }
                controlButton("+", help: "Right button. The guide below lists what it does on this screen.") { phase in
                    Task { await send(.plus, phase: phase) }
                }
                knob
            }
            .frame(maxWidth: .infinity)

            legend

            Button("Add local test notification") {
                Task { await model.addLocalTestNotification() }
            }
            .help("Adds a notification on this Mac. Nothing is sent to Slack, even in live mode.")
            Text("This stays on this Mac and is labeled as a local test. It is not a Smoke update.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("Status: \(model.statusText) · Mode: \(model.modeText)")
                .font(.callout)
        }
        .padding(20)
        .frame(minWidth: 760, minHeight: 680)
        .focusable()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.return) {
            Task { await model.handleDevice(.shortPress(.knob)) }
            return .handled
        }
        .onKeyPress(.leftArrow) {
            Task { await model.handleDevice(.rotate(-1)) }
            return .handled
        }
        .onKeyPress(.rightArrow) {
            Task { await model.handleDevice(.rotate(1)) }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "-[")) { _ in
            Task { await model.handleDevice(.shortPress(.left)) }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "=]")) { _ in
            Task { await model.handleDevice(.shortPress(.right)) }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "cC")) { _ in
            Task { await model.handleDevice(.shortPress(.center)) }
            return .handled
        }
        .onKeyPress(.space, phases: [.down, .up]) { press in
            if press.phase == .down {
                Task { await model.handleDevice(.hold(.knob)) }
            } else if press.phase == .up {
                Task { await model.handleDevice(.release(.knob)) }
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "dD")) { _ in
            Task {
                await model.handleSimulator(model.connected ? .disconnected : .connected)
            }
            return .handled
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.controlGuide)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Text("Keys: Space hold to talk, Return knob press, arrows rotate, C center, − and +, D disconnect.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var knob: some View {
        ZStack {
            Circle()
                .fill(Color.gray.opacity(0.25))
                .frame(width: 84, height: 84)
            Circle()
                .fill(Color.orange)
                .frame(width: 14, height: 14)
                .offset(y: -26)
                .rotationEffect(.degrees(knobAngle))
            Text("Knob")
                .font(.caption)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let angle = atan2(value.location.y - 42, value.location.x - 42) * 180 / .pi
                    let delta = angle - lastDrag
                    if abs(delta) > 12 {
                        knobMoved = true
                        let step = delta > 0 ? 1 : -1
                        knobAngle += Double(step) * 18
                        lastDrag = angle
                        Task { await model.handleDevice(.rotate(step)) }
                    }
                }
                .onEnded { value in
                    let distance = hypot(value.translation.width, value.translation.height)
                    if holdStarted {
                        Task { await model.handleDevice(.release(.knob)) }
                    } else if distance < 6 && !knobMoved {
                        Task { await model.handleDevice(.shortPress(.knob)) }
                    }
                    lastDrag = 0
                    knobMoved = false
                    holdStarted = false
                }
        )
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5)
                .onEnded { _ in
                    holdStarted = true
                    Task { await model.handleDevice(.hold(.knob)) }
                }
        )
        .help("Hold to talk. The guide below lists what a short press and rotation do on this screen.")
        .accessibilityLabel("Knob")
    }

    private func controlButton(
        _ title: String,
        help: String,
        send: @escaping (ControlPhase) -> Void
    ) -> some View {
        ControlPad(title: title, help: help, send: send)
    }

    private func send(_ button: DeviceButton, phase: ControlPhase) async {
        switch phase {
        case .short:
            await model.handleDevice(.shortPress(button.control))
        case .hold:
            await model.handleDevice(.hold(button.control))
        case .release:
            await model.handleDevice(.release(button.control))
        }
    }
}

private enum ControlPhase {
    case short
    case hold
    case release
}

private struct ControlPad: View {
    let title: String
    let help: String
    let send: (ControlPhase) -> Void
    @State private var holding = false

    var body: some View {
        Text(title)
            .font(.body.weight(.semibold))
            .frame(width: title == "Center" ? 92 : 64, height: 64)
            .background(Color.primary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { _ in
                        if holding {
                            send(.release)
                        } else {
                            send(.short)
                        }
                        holding = false
                    }
            )
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5)
                    .onEnded { _ in
                        holding = true
                        send(.hold)
                    }
            )
            .help(help)
            .accessibilityLabel(title)
    }
}
