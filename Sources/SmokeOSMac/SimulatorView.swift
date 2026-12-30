import SwiftUI
import SmokeOSCore

struct SimulatorView: View {
    @ObservedObject var model: AppModel
    @State private var knobAngle: Double = 0
    @State private var lastDrag: Double?
    @State private var knobMoved = false
    @State private var holdStarted = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                SmokeIconView(size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("TC002 simulator")
                        .font(.title2.bold()).fontDesign(.rounded)
                    Text("\(model.modeText == "live" ? "Live Slack" : "Offline demo") · \(model.statusText.capitalized)")
                        .foregroundStyle(SmokeStyle.secondary)
                }
                Spacer()
                Button(model.connected ? "Disconnect" : "Reconnect") {
                    Task { await model.handleSimulator(model.connected ? .disconnected : .connected) }
                }
                .buttonStyle(SmokeButton())
            }
            VStack(spacing: 12) {
                SmokeDisplay(frame: model.frame, scale: 10)
                    .accessibilityValue(model.awtrixScreenTitle)
                HStack(spacing: 16) {
                    ControlPad(title: "−", help: "Press to lower the volume. Hold to reduce brightness.") { phase in
                        Task { await send(.minus, phase: phase) }
                    }
                    ControlPad(title: "Center", help: "Press to go back or open notifications. Hold to switch apps.") { phase in
                        Task { await send(.center, phase: phase) }
                    }
                    ControlPad(title: "+", help: "Press to raise the volume. Hold to increase brightness.") { phase in
                        Task { await send(.plus, phase: phase) }
                    }
                    Spacer()
                    knob
                }
                .padding(.horizontal, 18)
            }
            .padding(14)
            .background(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.15)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
            legend
            Divider()
            HStack {
                Button {
                    Task { await model.addLocalTestNotification() }
                } label: {
                    Label("Test notification", systemImage: "bell.badge")
                }
                .buttonStyle(SmokeButton())
                .help("Add a local test notification. Nothing is sent to Slack.")
                Spacer()
                Text("Nothing is sent to Slack.")
                    .font(.callout)
                    .foregroundStyle(SmokeStyle.secondary)
            }
        }
        .padding(22)
        .frame(minWidth: 632, maxWidth: 740, minHeight: 596)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SmokeStyle.background)
        .tint(SmokeStyle.accent)
        .focusable()
        .focusEffectDisabled()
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
        VStack(alignment: .leading, spacing: 10) {
            Text(model.awtrixScreenTitle)
                .font(.caption.bold())
                .tracking(1.4)
                .foregroundStyle(SmokeStyle.accent)
            Text(model.controlGuide)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                shortcut("Space", "Hold to talk")
                shortcut("↵", "Press dial")
                shortcut("← →", "Turn")
                shortcut("C", "Center")
                shortcut("− +", "Volume")
                shortcut("D", model.connected ? "Disconnect" : "Reconnect")
            }
        }
    }

    private func shortcut(_ key: String, _ action: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(SmokeStyle.surface, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(SmokeStyle.line))
            Text(action).font(.caption).foregroundStyle(SmokeStyle.secondary)
        }
    }

    private var knob: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.29), Color(white: 0.19)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.45), radius: 3, y: 3)
            Circle()
                .strokeBorder(holdStarted ? SmokeStyle.peach : Color.white.opacity(0.25), lineWidth: 1.5)
            Capsule()
                .fill(SmokeStyle.peach)
                .frame(width: 4, height: 13)
                .offset(y: -30)
                .rotationEffect(.degrees(knobAngle))
            Image(systemName: model.isDialHolding ? "waveform" : "mic")
                .font(.title2)
                .foregroundStyle(model.isDialHolding ? SmokeStyle.peach : Color.white)
        }
        .frame(width: 84, height: 84)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard !holdStarted, hypot(value.location.x - 42, value.location.y - 42) > 8 else { return }
                    let angle = atan2(value.location.y - 42, value.location.x - 42) * 180 / .pi
                    guard let previous = lastDrag else {
                        lastDrag = angle
                        return
                    }
                    guard hypot(value.translation.width, value.translation.height) >= 6 else { return }
                    // Wrap the angle at the left edge so a small turn never reverses direction.
                    let delta = (angle - previous + 540).truncatingRemainder(dividingBy: 360) - 180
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
                    lastDrag = nil
                    knobMoved = false
                    holdStarted = false
                }
        )
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5)
                .onEnded { _ in
                    guard !knobMoved else { return }
                    holdStarted = true
                    Task { await model.handleDevice(.hold(.knob)) }
                }
        )
        .help("Hold to talk. The guide below lists what a short press and rotation do on this screen.")
        .accessibilityLabel("Dial")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { Task { await model.handleDevice(.shortPress(.knob)) } }
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : -1
            Task { await model.handleDevice(.rotate(step)) }
        }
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
            .font(title == "Center" ? .body.weight(.semibold) : .title2.weight(.medium))
            .foregroundStyle(holding ? SmokeStyle.peach : Color.white)
            .frame(width: title == "Center" ? 104 : 72, height: 46)
            .background(Color(white: holding ? 0.16 : 0.24), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(holding ? SmokeStyle.peach : Color.white.opacity(0.18)))
            .shadow(color: .black.opacity(0.35), radius: 2, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 12))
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
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { send(.short) }
    }
}
