import Foundation

/// Capabilities a future physical clock may expose. Phase 2 does not assume a microphone or speaker.
public struct DeviceCapabilities: Equatable, Sendable {
    public var displayWidth: Int
    public var displayHeight: Int
    public var hasRotaryKnob: Bool
    public var hasButtons: Bool
    public var hasMicrophone: Bool
    public var hasSpeaker: Bool
    public var transportName: String

    public init(
        displayWidth: Int,
        displayHeight: Int,
        hasRotaryKnob: Bool,
        hasButtons: Bool,
        hasMicrophone: Bool,
        hasSpeaker: Bool,
        transportName: String
    ) {
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.hasRotaryKnob = hasRotaryKnob
        self.hasButtons = hasButtons
        self.hasMicrophone = hasMicrophone
        self.hasSpeaker = hasSpeaker
        self.transportName = transportName
    }

    /// Simulator matches the TC002 panel and controls. Voice stays on the Mac in this phase.
    public static let tc002Simulator = DeviceCapabilities(
        displayWidth: 52,
        displayHeight: 16,
        hasRotaryKnob: true,
        hasButtons: true,
        hasMicrophone: false,
        hasSpeaker: false,
        transportName: "simulator"
    )

    /// Placeholder for a later BLE link. Hardware audio is left unspecified on purpose.
    public static let futureBLE = DeviceCapabilities(
        displayWidth: 52,
        displayHeight: 16,
        hasRotaryKnob: true,
        hasButtons: true,
        hasMicrophone: false,
        hasSpeaker: false,
        transportName: "ble-unspecified"
    )
}

public enum DeviceButton: String, Sendable, Codable {
    case plus
    case minus
    case center
    case knob

    public var control: DeviceControl {
        switch self {
        case .plus: return .right
        case .minus: return .left
        case .center: return .center
        case .knob: return .knob
        }
    }
}

public enum DeviceInputEvent: Equatable, Sendable {
    case buttonPress(DeviceButton)
    case buttonHold(DeviceButton)
    case buttonRelease(DeviceButton)
    case rotate(Int)
    case connected
    case disconnected
}

/// Clean device surface for the simulator now and BLE hardware later.
public protocol SmokeDevice: Sendable {
    var capabilities: DeviceCapabilities { get async }
    var isConnected: Bool { get async }
    func connect() async throws
    func disconnect() async
    func present(_ frame: PixelFrame) async throws
    func events() async -> AsyncStream<DeviceInputEvent>
}

public enum DeviceError: Error, Equatable, Sendable {
    case notConnected
    case notImplemented
    case invalidFrame
}

/// In-memory TC002 simulator. Keyboard and on-screen controls feed the same event stream.
public actor TC002Simulator: SmokeDevice {
    public let capabilities = DeviceCapabilities.tc002Simulator
    public private(set) var isConnected = true
    public private(set) var lastFrame = PixelFrame()
    private var continuation: AsyncStream<DeviceInputEvent>.Continuation?
    private var stream: AsyncStream<DeviceInputEvent>

    public init() {
        var captured: AsyncStream<DeviceInputEvent>.Continuation?
        stream = AsyncStream { continuation in
            captured = continuation
        }
        continuation = captured
    }

    public func connect() async throws {
        isConnected = true
        continuation?.yield(.connected)
    }

    public func disconnect() async {
        isConnected = false
        continuation?.yield(.disconnected)
    }

    public func present(_ frame: PixelFrame) async throws {
        guard frame.pixels.count == PixelFrame.width * PixelFrame.height else {
            throw DeviceError.invalidFrame
        }
        guard isConnected else { throw DeviceError.notConnected }
        lastFrame = frame
    }

    public func events() async -> AsyncStream<DeviceInputEvent> {
        stream
    }

    public func emit(_ event: DeviceInputEvent) {
        continuation?.yield(event)
    }

    public func snapshot() -> PixelFrame {
        lastFrame
    }
}

/// Future BLE transport. Phase 2 defines the type and refuses to pretend hardware is present.
public actor BLESmokeDevice: SmokeDevice {
    public let capabilities = DeviceCapabilities.futureBLE
    public private(set) var isConnected = false
    private var stream: AsyncStream<DeviceInputEvent>
    private var continuation: AsyncStream<DeviceInputEvent>.Continuation?

    public init() {
        var captured: AsyncStream<DeviceInputEvent>.Continuation?
        stream = AsyncStream { continuation in
            captured = continuation
        }
        continuation = captured
    }

    public func connect() async throws {
        throw DeviceError.notImplemented
    }

    public func disconnect() async {
        isConnected = false
        continuation?.yield(.disconnected)
    }

    public func present(_ frame: PixelFrame) async throws {
        throw DeviceError.notImplemented
    }

    public func events() async -> AsyncStream<DeviceInputEvent> {
        stream
    }
}
