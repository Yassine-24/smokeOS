import Foundation

public enum TransportMode: String, Sendable, Codable {
    case demo
    case live
}

public struct AskResult: Equatable, Sendable {
    public var ok: Bool
    public var answer: String
    public var rawAnswer: String?
    public var error: String?
    public var latencyMS: Double?
    public var marker: String?
    public var sentTS: String?
    public var replyTS: String?
    public var mode: TransportMode
    public var local: Bool
    public var canCheckAgain: Bool
    public var sendUncertain: Bool

    public init(
        ok: Bool,
        answer: String,
        rawAnswer: String? = nil,
        error: String? = nil,
        latencyMS: Double? = nil,
        marker: String? = nil,
        sentTS: String? = nil,
        replyTS: String? = nil,
        mode: TransportMode,
        local: Bool = false,
        canCheckAgain: Bool = false,
        sendUncertain: Bool = false
    ) {
        self.ok = ok
        self.answer = answer
        self.rawAnswer = rawAnswer
        self.error = error
        self.latencyMS = latencyMS
        self.marker = marker
        self.sentTS = sentTS
        self.replyTS = replyTS
        self.mode = mode
        self.local = local
        self.canCheckAgain = canCheckAgain
        self.sendUncertain = sendUncertain
    }
}

public actor BridgeSession {
    public private(set) var settings: AppSettings
    public private(set) var status: DeviceStatus = .idle
    public private(set) var faceOverride: FaceExpression?
    public private(set) var displayText: String = "SMOKE"
    public private(set) var lastResult: AskResult?
    public private(set) var pending: PendingAsk?
    public private(set) var localEngine = LocalCommandEngine()
    public private(set) var lastError: String?
    public private(set) var fileCopyMayBeStale = false

    private var liveClient: SlackAPIClient?
    private var demoClient: DemoTransport
    private var waiter: ReplyWaiter
    private var sendInFlight = false
    private let cancelFlag = CancelFlag()
    private let appLauncher: any AppLaunching
    private let appCatalog: any AppCatalog

    public init(
        settings: AppSettings = AppSettings(),
        liveClient: SlackAPIClient? = nil,
        demoClient: DemoTransport = DemoTransport(),
        waiter: ReplyWaiter = ReplyWaiter(),
        appLauncher: any AppLaunching = UnavailableAppLauncher(),
        appCatalog: any AppCatalog = EmptyAppCatalog()
    ) {
        self.settings = settings
        self.liveClient = liveClient
        self.demoClient = demoClient
        self.waiter = waiter
        self.appLauncher = appLauncher
        self.appCatalog = appCatalog
    }

    public var mode: TransportMode {
        settings.liveSlackEnabled ? .live : .demo
    }

    public func updateSettings(_ settings: AppSettings) {
        self.settings = settings
        waiter.timeout = min(max(settings.replyTimeout, SmokeConfig.minReplyTimeout), SmokeConfig.maxReplyTimeout)
    }

    public func attachLiveClient(_ client: SlackAPIClient?) {
        liveClient = client
    }

    public func noteFileCopyMayBeStale(_ value: Bool) {
        fileCopyMayBeStale = value
    }

    public func setFace(_ face: FaceExpression) {
        faceOverride = face
        displayText = face.rawValue.uppercased()
    }

    public func wakeFromSleep() {
        guard status == .sleeping || localEngine.status == .sleeping else { return }
        let result = localEngine.handle(.wake)
        if let status = result.status {
            self.status = status
        }
        displayText = ""
    }

    public func setStatus(_ status: DeviceStatus) {
        self.status = status
        localEngine.status = status
        if status != .completed {
            faceOverride = nil
        }
        displayText = status.displayName.uppercased()
    }

    public func setDisplay(_ text: String) {
        displayText = text
        faceOverride = nil
    }

    public func applyCLI(_ command: CLICommand, now: Date = Date()) -> IPCResponse {
        switch command {
        case .help:
            return IPCResponse(ok: true, message: CLIParser.usage, status: status.rawValue)
        case .face(let face):
            setFace(face)
            return IPCResponse(ok: true, message: "Face set to \(face.rawValue).", status: status.rawValue, face: face.rawValue)
        case .panel:
            return IPCResponse(ok: false, message: "Panel requires the menu-bar app.")
        case .statusQuery:
            var message = "status=\(status.displayName) mode=\(mode.rawValue)"
            if let timer = localEngine.timer {
                message += " timer=\(timer.displayText(now: now))"
            }
            return IPCResponse(ok: true, message: message, status: status.rawValue, face: faceOverride?.rawValue)
        case .statusSet(let status):
            setStatus(status)
            return IPCResponse(ok: true, message: "Status set to \(status.displayName).", status: status.rawValue)
        case .speak(let text), .display(let text), .notify(let text):
            displayText = text
            if case .speak = command {
                status = .speaking
            } else if case .notify = command {
                status = .needsAttention
            }
            return IPCResponse(ok: true, message: text, status: status.rawValue)
        case .timer(let minutes):
            let result = localEngine.handle(.timer(minutes: minutes), now: now)
            applyLocal(result)
            return IPCResponse(ok: true, message: result.message, status: status.rawValue)
        }
    }

    public func tick(now: Date = Date()) -> LocalCommandResult? {
        if let result = localEngine.tick(now: now) {
            applyLocal(result)
            return result
        }
        if let timer = localEngine.timer {
            displayText = timer.displayText(now: now)
        }
        return nil
    }

    /// Ask Smoke, or handle a local command. Never resends automatically.
    public func ask(_ rawQuestion: String, fromClock: Bool = false) async -> AskResult {
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        if question.isEmpty {
            return fail("Type or speak a question first.", local: true)
        }
        if question.count > SmokeConfig.questionMaxLength {
            return fail("Question is longer than \(SmokeConfig.questionMaxLength) characters.", local: true)
        }

        if let command = LocalCommandParser.parse(question) {
            let result = localEngine.handle(command)
            applyLocal(result)
            let ask = AskResult(ok: true, answer: result.message, mode: mode, local: true)
            lastResult = ask
            return ask
        }

        if let request = AppLaunchParser.parse(question) {
            if fromClock { return fail("Open apps from the Mac only.", local: true) }
            return await launchApprovedApp(request)
        }

        if sendInFlight {
            return fail("A send is already in progress. smokeOS will not send a duplicate.", local: false)
        }

        cancelFlag.reset()
        status = .processing
        displayText = "ASKING"
        faceOverride = nil

        let marker = CompletionMarker.fresh()
        let outbound = OutboundMessage.slackText(
            question: question,
            smokeUserID: SmokeConfig.smokeUserID,
            marker: marker
        )

        let client: SlackAPIClient
        if mode == .live {
            guard let liveClient else {
                return fail("Live Slack is enabled, but no Slack credential is loaded. Import the existing file or sign in.", local: false)
            }
            client = liveClient
        } else {
            client = demoClient
        }

        sendInFlight = true
        let started = Date()
        let post: SlackPostResult
        do {
            post = try await client.postMessage(channel: SmokeConfig.channelID, text: outbound)
        } catch let error as SlackTransportError where error.isPreSendAuthFailure {
            sendInFlight = false
            status = .error
            displayText = "ERROR"
            return fail(Self.preSendAuthMessage(error), local: false)
        } catch {
            sendInFlight = false
            status = .error
            displayText = "ERROR"
            // The request may have reached Slack. Do not send again.
            let result = AskResult(
                ok: false,
                answer: "",
                error: "Send result is uncertain (\(Redaction.scrub(String(describing: error)))). smokeOS will not resend. Use Check again only if a message timestamp is known.",
                mode: mode,
                canCheckAgain: pending != nil,
                sendUncertain: true
            )
            lastResult = result
            lastError = result.error
            return result
        }
        sendInFlight = false

        guard post.ok, let sentTS = post.ts else {
            status = .error
            displayText = "ERROR"
            let code = post.error ?? "send_failed"
            if code == "token_expired" {
                return fail("Slack did not accept the message (token_expired). smokeOS renewed the token and retried once.", local: false)
            }
            return fail("Slack did not accept the message (\(code)). Nothing was retried.", local: false)
        }

        let pendingAsk = PendingAsk(
            question: question,
            marker: marker,
            sentTS: sentTS,
            channelID: SmokeConfig.channelID,
            smokeUserID: SmokeConfig.smokeUserID,
            sentAt: started
        )
        pending = pendingAsk
        status = .working
        displayText = "WAITING"
        return await waitForPending(client: client, started: started)
    }

    /// Resume waiting for a late reply. Does not post another Slack message.
    public func checkAgain() async -> AskResult {
        guard let pending else {
            return fail("There is no pending question to check.", local: true)
        }
        cancelFlag.reset()
        status = .working
        displayText = "WAITING"
        let client: SlackAPIClient = mode == .live ? (liveClient ?? demoClient) : demoClient
        if mode == .live && liveClient == nil {
            return fail("Live Slack is enabled, but no Slack credential is loaded.", local: false)
        }
        return await waitForPending(client: client, started: pending.sentAt)
    }

    public func cancelWait() {
        cancelFlag.cancel()
    }

    /// After sleep or a network change, keep the pending ask and allow Check again. Never resend.
    public func recoverAfterInterruption() {
        if pending != nil {
            status = .needsAttention
            displayText = "CHECK"
            lastError = "The wait was interrupted. Use Check again to look for Smoke's reply. The question will not be resent."
        } else if status == .processing || status == .working {
            status = .needsAttention
            displayText = "CHECK"
        }
    }

    private func waitForPending(client: SlackAPIClient, started: Date) async -> AskResult {
        guard let pending else {
            return fail("There is no pending question to check.", local: true)
        }
        let flag = cancelFlag
        let outcome = await waiter.wait(client: client, pending: pending) {
            flag.isCancelled
        }
        switch outcome.status {
        case .received:
            guard let reply = outcome.reply else {
                return fail("Smoke replied, but the message could not be read.", local: false)
            }
            let raw = reply.text ?? ""
            let display = AnswerFormatter.displayAnswer(from: raw, marker: pending.marker.text)
            let latency = Date().timeIntervalSince(started) * 1000
            var updated = pending
            updated.acceptedReplyTS = reply.ts
            self.pending = nil
            status = .completed
            displayText = display.isEmpty ? "DONE" : display
            let result = AskResult(
                ok: true,
                answer: display,
                rawAnswer: raw,
                latencyMS: latency,
                marker: pending.marker.text,
                sentTS: pending.sentTS,
                replyTS: reply.ts,
                mode: mode
            )
            lastResult = result
            lastError = nil
            return result
        case .timeout:
            status = .needsAttention
            displayText = "LATE?"
            let result = AskResult(
                ok: false,
                answer: "",
                error: "Timed out waiting for Smoke. Use Check again to keep looking. The question will not be resent.",
                marker: pending.marker.text,
                sentTS: pending.sentTS,
                mode: mode,
                canCheckAgain: true
            )
            lastResult = result
            lastError = result.error
            return result
        case .readError:
            status = .error
            displayText = "ERROR"
            let result = AskResult(
                ok: false,
                answer: "",
                error: "Could not read Slack (\(outcome.readError ?? "read_error")). The question will not be resent.",
                marker: pending.marker.text,
                sentTS: pending.sentTS,
                mode: mode,
                canCheckAgain: true
            )
            lastResult = result
            lastError = result.error
            return result
        case .cancelled:
            status = .needsAttention
            displayText = "CHECK"
            let result = AskResult(
                ok: false,
                answer: "",
                error: "Wait cancelled. Use Check again to look for a late reply. The question will not be resent.",
                marker: pending.marker.text,
                sentTS: pending.sentTS,
                mode: mode,
                canCheckAgain: true
            )
            lastResult = result
            return result
        }
    }

    /// Launches only from a direct local ask. Slack replies and notifications never call this.
    private func launchApprovedApp(_ request: AppLaunchRequest) async -> AskResult {
        let resolution = AppLaunchResolver.resolve(
            request.requestedName,
            approved: settings.approvedApps,
            installed: appCatalog.installedApps()
        )
        switch resolution {
        case .approved(let app):
            let outcome = await appLauncher.launch(app)
            switch outcome {
            case .opened(let name):
                let message = "Opened \(name)."
                status = .completed
                displayText = message
                faceOverride = nil
                let result = AskResult(ok: true, answer: message, mode: mode, local: true)
                lastResult = result
                lastError = nil
                return result
            case .failed(let message):
                status = .error
                displayText = message
                let result = AskResult(ok: false, answer: "", error: message, mode: mode, local: true)
                lastResult = result
                lastError = message
                return result
            }
        case .notApproved, .notFound, .ambiguous:
            let message = AppLaunchResolver.message(for: resolution)
            status = .needsAttention
            displayText = message
            let result = AskResult(ok: true, answer: message, mode: mode, local: true)
            lastResult = result
            lastError = nil
            return result
        }
    }

    private func applyLocal(_ result: LocalCommandResult) {
        if let status = result.status {
            self.status = status
        }
        displayText = result.message
        faceOverride = nil
        lastError = nil
    }

    private static func preSendAuthMessage(_ error: SlackTransportError) -> String {
        switch error {
        case .missingToken:
            return "Live Slack is enabled, but no Slack credential is loaded. Import the existing file or sign in."
        case .reconnectRequired:
            return "Slack needs to be reconnected. Open Settings → Slack connection and choose Reconnect Slack."
        case .refreshTemporarilyUnavailable:
            return "Could not renew the Slack connection. smokeOS will retry automatically. Nothing was sent."
        default:
            return "Could not use the Slack credential. Nothing was sent."
        }
    }

    private func fail(_ message: String, local: Bool) -> AskResult {
        status = local ? status : .error
        if !local {
            displayText = "ERROR"
        }
        let result = AskResult(ok: false, answer: "", error: message, mode: mode, local: local, canCheckAgain: pending != nil)
        lastResult = result
        lastError = message
        return result
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    func reset() {
        lock.lock()
        cancelled = false
        lock.unlock()
    }
}
