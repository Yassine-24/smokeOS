import AppKit
import Speech
import Combine
import CryptoKit
import Foundation
@preconcurrency import Network
import SmokeOSCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published var question = ""
    @Published var transcriptPreview = ""
    @Published var speechEngine = ""
    @Published var answer = ""
    @Published var errorText = ""
    @Published var latencyText = ""
    @Published var statusText = DeviceStatus.idle.displayName
    @Published var modeText = "demo"
    @Published var frame = PixelFrame()
    @Published var connected = true
    @Published var canCheckAgain = false
    @Published var isBusy = false
    @Published var isListening = false
    @Published var credentialSummary = "No Keychain credential"
    @Published var hasSlackCredential = false
    @Published var slackConnectionStatus: SlackConnectionStatus = .notConnected
    @Published var fileCopyWarning = ""
    @Published var presentation: TextPresentation = .scroll
    @Published var recordingElapsed: TimeInterval = 0
    @Published var voiceSource: VoiceInputSource?
    @Published private(set) var changingCapture = false
    @Published var unreadCount = 0
    @Published var notifications: [SmokeNotification] = []
    @Published var showingNotifications = false
    @Published var notificationJump = false
    @Published var notificationStatus = ""
    @Published var notificationChirpEnabled = true
    private let playChirp: @MainActor (Double) -> Void
    @Published var panelOverlay = ""
    @Published var controlGuide = AwtrixShell().guide()
    @Published var awtrixScreenTitle = "CLOCK"

    let session: BridgeSession
    let simulator = TC002Simulator()
    let playback = SpeechPlayback()
    private let holdToTalk: any VoiceRecorder
    let inbox: NotificationEngine
    private let answersURL: URL
    private let transcribeClock: @MainActor (Data) async throws -> TranscriptPreview

    private let keychain = KeychainTokenStore()
    private var credentialSession: CredentialSession?
    private var liveClient: SlackHTTPClient?
    private var ipc: IPCServer?
    private var panel = SmokePanel()
    private var radio: ClockRadio?
    private let radioKey = KeychainTokenStore(service: "app.smokeos.smokeOS.bluetooth", account: "TC002")
    @Published private(set) var radioEnabled = false
    @Published var radioStatus = "Bluetooth off"
    @Published var accessStatus = ""
    private var accessVerified = false
    private var clockServer: ClockServer?
    private var clockGeneration = UUID()
    private var recentAudio = [Data]()
    private let pairing = KeychainTokenStore(service: "app.smokeos.smokeOS.clock", account: "TC002")
    @Published var clockIP = UserDefaults.standard.string(forKey: "TC002Address") ?? ""
    @Published var clockStatus = "Wi-Fi connection off"
    @Published private(set) var clockEnabled = false

    private var tick = 0
    private var scrollOffset = 0
    private var pageIndex = 0
    private var faceOverride: FaceExpression?
    private var displayText = ""
    private var status: DeviceStatus = .idle
    private var showingReply = false
    private var replyTick = 0
    private var animationTask: Task<Void, Never>?
    private var recordingClock: Task<Void, Never>?
    private var recordingStartedAt: Date?
    private var updatePollTask: Task<Void, Never>?
    private var tokenMaintenanceTask: Task<Void, Never>?
    private var jumpTicksRemaining = 0
    private var pendingJump = false
    private var pollFailures = 0
    private var pathMonitor: NWPathMonitor?
    private var sleepObservers: [NSObjectProtocol] = []
    private var panelMode: PanelMode = .home
    private var notificationBrowse: [SmokeNotification] = []
    private var notificationIndex = 0
    private var answerIndex: Int?
    private var recentAnswers: [String] = []
    private var pinReply = false
    private var overlayTicks = 0
    private var awtrix = AwtrixShell()
    private var markAllPage = false

    var isMacDictating: Bool { voiceSource == .macToggle && isListening }
    var isDialHolding: Bool { voiceSource == .dialHold && isListening }
    var recordingElapsedLabel: String { VoiceInputPolicy.elapsedLabel(recordingElapsed) }

    convenience init() {
        LegacyDataMigration.migrateIfNeeded()
        self.init(settings: AppSettings.load(), inbox: NotificationEngine(), answersURL: SmokeConfig.recentAnswersURL,
                  playChirp: NotificationChirp.play) {
            try await ClockTranscriber().transcribe($0)
        }
        notificationChirpEnabled = UserDefaults.standard.object(forKey: "notificationChirp") as? Bool ?? true
        Task { await bootstrap() }
    }

    init(settings loaded: AppSettings, inbox: NotificationEngine, answersURL: URL,
         playChirp: @escaping @MainActor (Double) -> Void = { _ in },
         recorder: any VoiceRecorder = HoldToTalk(),
         transcribeClock: @escaping @MainActor (Data) async throws -> TranscriptPreview) {
        self.inbox = inbox
        self.holdToTalk = recorder
        self.playChirp = playChirp
        self.answersURL = answersURL
        self.transcribeClock = transcribeClock
        settings = loaded
        presentation = loaded.textPresentation
        modeText = loaded.liveSlackEnabled ? "live" : "demo"
        session = BridgeSession(
            settings: loaded,
            appLauncher: WorkspaceAppLauncher(),
            appCatalog: InstalledAppCatalog()
        )
    }

    func bootstrap() async {
        let catalog = InstalledAppCatalog()
        if ApprovedAppDefaults.seedIfNeeded(&settings, catalog: catalog) {
            persistSettings()
        }
        modeText = settings.liveSlackEnabled ? "live" : "demo"
        await session.updateSettings(settings)
        applyLaunchAtLoginDefaultIfNeeded()
        SlackReconnectNotifier.requestAuthorization()
        await refreshCredentialState()
        await recoverSlackConnection()
        startTokenMaintenance()
        startIPC()
        if UserDefaults.standard.bool(forKey: "TC002Enabled") { configureClock(enabled: true) }
        startAnimation()
        startMonitors()
        if settings.liveSlackEnabled {
            await inbox.prepare()
        }
        recentAnswers = Self.loadRecentAnswers()
        awtrix.volume = settings.volume
        awtrix.brightness = settings.brightness
        await refreshNotificationState()
        startUpdatePolling()
        if UserDefaults.standard.bool(forKey: "TC002BLE") { configureRadio(true) }
        await render()
    }

    func importRadioKey() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = false
        picker.message = "Choose the Mac .smokepair file created during USB setup."
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard data.count == 33, data.first == 77 else { throw CocoaError(.fileReadCorruptFile) }
            try radioKey.saveData(Data(data.dropFirst()))
            configureRadio(true)
        } catch { radioStatus = "Could not import the Mac pairing file." }
    }

    func forgetRadio() {
        configureRadio(false)
        do { try radioKey.delete() } catch { radioStatus = "The pairing could not be removed from Keychain." }
    }

    func checkClockAccess() async {
        accessVerified = false
        do {
            guard let client = liveClient else { throw SlackTransportError.missingToken }
            let team = try await client.verifyClockAccess(team: keychain.load()?.teamID)
            guard liveClient === client else { return }
            accessVerified = true
            accessStatus = "Verified " + SmokeConfig.ownerUserID + " in " + team + ". Can read #smokeos-test."
        } catch { accessStatus = "Check your Slack sign-in and channel access." }
    }

    func configureRadio(_ enabled: Bool) {
        radio?.stop()
        radio = nil
        radioEnabled = false
        UserDefaults.standard.set(false, forKey: "TC002BLE")
        guard enabled else { radioStatus = "Bluetooth off"; return }
        guard let secret = try? radioKey.loadData(), secret.count == 32 else {
            radioStatus = "Import the Mac pairing file first."
            return
        }
        if clockEnabled { configureClock(enabled: false) }
        radioEnabled = true
        UserDefaults.standard.set(true, forKey: "TC002BLE")
        let live = settings.liveSlackEnabled
        if live { Task { await checkClockAccess() } }
        if WhisperLocator.find() == nil && SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { _ in }
        }
        radio = ClockRadio(secret: secret, live: live, ready: { [weak self] in
            guard let self, settings.liveSlackEnabled == live, !live || (accessVerified && pollFailures == 0) else { return false }
            return WhisperLocator.find() != nil || (SFSpeechRecognizer.authorizationStatus() == .authorized &&
                SFSpeechRecognizer()?.supportsOnDeviceRecognition == true)
        }, status: { [weak self] in self?.radioStatus = $0 }, transcript: { [weak self] audio in
            guard let self else { throw CancellationError() }
            return try await transcribeClock(audio).text
        }, answer: { [weak self] id, words, root, record in
            guard let self, live, settings.liveSlackEnabled, let client = liveClient else { throw CancellationError() }
            let inbox = self.inbox
            return try await ClockSlack.answer(client: client, id: id, question: words, root: root) { ts in
                await record(ts)
                await inbox.rememberQuestion(ts: ts, marker: "DONE " + id.prefix(8))
            }
        }, display: { [weak self] text in
            self?.answer = text
            self?.panel.show(.reply, text)
            self?.beginReplyDisplay(text)
        })
    }

    func configureClock(enabled: Bool, rotate: Bool = false) {
        if enabled && radioEnabled { configureRadio(false) }
        clockGeneration = UUID()
        clockServer?.stop()
        clockServer = nil
        clockEnabled = false
        guard enabled else {
            UserDefaults.standard.set(false, forKey: "TC002Enabled")
            clockStatus = "Wi-Fi connection off"
            return
        }
        guard let peer = ClockServer.privateAddress(clockIP) else {
            UserDefaults.standard.set(false, forKey: "TC002Enabled")
            clockStatus = "Enter the TC002’s private IPv4 address."
            return
        }
        do {
            let data: Data
            if !rotate, let saved = try pairing.loadData() {
                data = saved
            } else {
                data = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
                try pairing.saveData(data)
            }
            clockServer = try ClockServer(peer: peer, key: data.base64EncodedString()) { [weak self] request in
                self?.handleClock(request) ?? (503, Data())
            } status: { [weak self] message in self?.clockStatus = message }
            clockEnabled = true
            if settings.liveSlackEnabled { Task { await checkClockAccess() } }
            if WhisperLocator.find() == nil && SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                SFSpeechRecognizer.requestAuthorization { _ in }
            }
            UserDefaults.standard.set(clockIP, forKey: "TC002Address")
            UserDefaults.standard.set(true, forKey: "TC002Enabled")
        } catch { clockStatus = "Could not open the Wi-Fi connection or access the pairing key." }
    }

    func copyClockKey() {
        guard clockEnabled, let data = try? pairing.loadData() else {
            clockStatus = "Pairing key unavailable."
            return
        }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(data.base64EncodedString(), forType: .string)
        let revision = board.changeCount
        clockStatus = "Clock key copied for 60 seconds. Paste in AWTRIX → smokeOS → API keys."
        Task {
            try? await Task.sleep(for: .seconds(60))
            if board.changeCount == revision { board.clearContents() }
        }
    }

    private var homeReady: Bool {
        let canHear = WhisperLocator.find() != nil || (SFSpeechRecognizer.authorizationStatus() == .authorized &&
            SFSpeechRecognizer()?.supportsOnDeviceRecognition == true)
        return canHear && (!settings.liveSlackEnabled || (liveClient != nil && accessVerified && pollFailures == 0))
    }

    func handleClock(_ request: ClockRequest) -> (Int, Data) {
        switch request {
        case .homeState(let live):
            guard settings.liveSlackEnabled == live else { return (412, Data()) }
            let data: [String: Any] = [
                "host": "mac", "live": live, "ready": homeReady,
                "turn": panel.turn, "state": panel.state.rawValue, "seq": panel.seq, "text": panel.text,
                "unread": panel.unread, "notice": panel.notice
            ]
            return (200, (try? JSONSerialization.data(withJSONObject: data)) ?? Data())
        case .homeAudio(let audio, let live):
            guard settings.liveSlackEnabled == live else { return (412, Data()) }
            guard homeReady else { return (503, Data()) }
            return handleClock(.audio(audio))
        case .state:
            return (200, (try? JSONEncoder().encode(panel)) ?? Data())
        case .audio(let audio):
            guard !isBusy, !isListening, voiceSource == nil else { return (409, Data()) }
            let hash = Data(CryptoKit.SHA256.hash(data: audio))
            guard !recentAudio.contains(hash) else { return (409, Data()) }
            recentAudio = Array(recentAudio.suffix(15)) + [hash]
            let turn = UUID().uuidString
            let generation = clockGeneration
            let live = settings.liveSlackEnabled
            isBusy = true
            panel.show(.thinking, turn: turn)
            Task {
                do {
                    let preview = try await transcribeClock(audio)
                    guard clockGeneration == generation, settings.liveSlackEnabled == live else {
                        throw CancellationError()
                    }
                    speechEngine = preview.engine
                    question = preview.text
                    await ask(preview.text, turn: turn)
                } catch {
                    isBusy = false
                    errorText = error.localizedDescription
                    panel.show(.error, "VOICE ERROR. CHECK MAC", turn: turn)
                    await presentDeferredNotifications()
                }
            }
            return (202, Data(turn.utf8))
        default: return (400, Data())
        }
    }

    func askTyped() async {
        await ask(question)
    }

    func ask(_ text: String, turn: String = "") async {
        guard voiceSource == nil, !isListening, !isBusy || !turn.isEmpty else { return }
        panel.show(.thinking, turn: turn)
        isBusy = true
        errorText = ""
        answer = ""
        latencyText = ""
        status = .processing
        showingReply = false
        displayText = "ASKING"
        await render()
        let watch = Task { [session, inbox] in
            while !Task.isCancelled {
                if let pending = await session.pending {
                    await inbox.rememberQuestion(ts: pending.sentTS, marker: pending.marker.text)
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        let result = await session.ask(text, fromClock: !turn.isEmpty)
        watch.cancel()
        await rememberQuestion(from: result)
        await apply(result, turn: turn)
        if result.error?.contains("Reconnect Slack") == true {
            await handleCredentialRenewalFailure(SlackTransportError.reconnectRequired)
        } else {
            await applyCredentialHealth()
        }
        isBusy = false
        await presentDeferredNotifications()
        await render()
    }

    func checkAgain() async {
        guard !isBusy, !isListening else { return }
        panel.show(.thinking)
        isBusy = true
        let result = await session.checkAgain()
        await rememberQuestion(from: result)
        await apply(result)
        if result.error?.contains("Reconnect Slack") == true {
            await handleCredentialRenewalFailure(SlackTransportError.reconnectRequired)
        } else {
            await applyCredentialHealth()
        }
        isBusy = false
        await presentDeferredNotifications()
        await render()
    }

    func toggleMacDictation() async {
        if isMacDictating {
            await finishRecording(source: .macToggle, sendImmediately: false)
            return
        }
        await startRecording(source: .macToggle)
    }

    func beginDialHold() async {
        await startRecording(source: .dialHold)
    }

    func endDialHold() async {
        await finishRecording(source: .dialHold, sendImmediately: true)
    }

    func cancelRecording() {
        if isListening { panel.show(.idle) }
        recordingClock?.cancel()
        recordingClock = nil
        holdToTalk.cancel()
        isListening = false
        voiceSource = nil
        recordingElapsed = 0
        recordingStartedAt = nil
        transcriptPreview = ""
        status = .idle
        displayText = ""
        showingReply = false
        Task { await presentDeferredNotifications() }
    }

    func beginHoldToTalk() async {
        await beginDialHold()
    }

    func endHoldToTalk() async {
        await endDialHold()
    }

    func sendPreview() async {
        let text = transcriptPreview.isEmpty ? question : transcriptPreview
        transcriptPreview = ""
        await ask(text)
    }

    func cancelPreview() {
        transcriptPreview = ""
        cancelRecording()
    }

    func enableLiveSlack(_ enabled: Bool) async {
        accessVerified = false
        settings.liveSlackEnabled = enabled
        if radioEnabled { configureRadio(true) }
        persistSettings()
        await session.updateSettings(settings)
        modeText = enabled ? "live" : "demo"
        if enabled {
            await inbox.prepare()
            await refreshCredentialState()
            await recoverSlackConnection()
        } else {
            await applyCredentialHealth()
        }
    }

    func setNotificationChirp(_ enabled: Bool) {
        notificationChirpEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "notificationChirp")
    }

    func openNotifications() async {
        showingNotifications = true
        radio?.clear()
        await inbox.markAllRead()
        await refreshNotificationState()
        await render()
    }

    func clearNotifications() async {
        showingNotifications = false
        radio?.clear()
        await inbox.clearAll()
        await refreshNotificationState()
        await render()
    }

    func simulateDemoNotification() async {
        guard modeText != "live" else { return }
        let item = await inbox.simulate(text: "Demo update from Smoke. Nothing was sent to Slack.")
        radio?.notice(item)
        await handleIncomingNotifications()
    }

    func addLocalTestNotification() async {
        let item = await inbox.simulate(
            text: "Local test notification. Nothing was sent to Slack.",
            localTest: true
        )
        notificationStatus = "Local test notification added. Nothing was sent to Slack."
        radio?.notice(item)
        await handleIncomingNotifications()
    }

    func importExistingCredential() async {
        do {
            let credential = try CredentialFile.load()
            try CredentialFile.validateForLiveUse(credential)
            try keychain.save(credential)
            await attachLiveClient()
            await credentialSession?.noteCredentialReplaced()
            hasSlackCredential = true
            settings.slackReconnectNoticeShown = false
            persistSettings()
            credentialSummary = "Imported existing credential into Keychain. The original file was left unchanged."
            fileCopyWarning = "If smokeOS later refreshes this rotating token, the Phase 1 file copy can become stale. The app will not overwrite that file unless you explicitly export."
            await recoverSlackConnection()
            startTokenMaintenance()
        } catch {
            errorText = "Could not import the existing credential file."
        }
    }

    func signIn() async {
        do {
            let credential = try await OAuthFlow().signIn()
            try keychain.save(credential)
            await attachLiveClient()
            await credentialSession?.noteCredentialReplaced()
            hasSlackCredential = true
            settings.slackReconnectNoticeShown = false
            persistSettings()
            credentialSummary = "Signed in with Slack. Credential stored in Keychain."
            await refreshCredentialState()
            startTokenMaintenance()
        } catch {
            errorText = error.localizedDescription
        }
    }

    func exportCredentialToPhase1File() async {
        do {
            guard let credential = try keychain.load() else {
                errorText = "No Keychain credential to export."
                return
            }
            try CredentialFile.writeExplicitly(credential)
            fileCopyWarning = "Exported the current Keychain credential to the Phase 1 file because you asked."
        } catch {
            errorText = "Could not export the credential file."
        }
    }

    func addApprovedApplication() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Approve"
        panel.message = "Choose an installed Mac application to approve for local open commands."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let installed = InstalledAppCatalog.readApp(at: url) else {
            errorText = "That item is not a Mac application."
            return
        }
        if settings.approvedApps.contains(where: { $0.bundleIdentifier == installed.bundleIdentifier }) {
            errorText = "\(installed.displayName) is already approved."
            return
        }
        let approved = ApprovedApp(
            displayName: installed.displayName,
            bundleIdentifier: installed.bundleIdentifier,
            bundlePath: installed.bundlePath,
            aliases: AppAliasRegistry.aliases(displayName: installed.displayName, bundleIdentifier: installed.bundleIdentifier)
        )
        settings.approvedApps.append(approved)
        settings.approvedAppsSeeded = true
        persistSettings()
        Task { await session.updateSettings(settings) }
        errorText = ""
    }

    func removeApprovedApplication(_ bundleIdentifier: String) {
        settings.approvedApps.removeAll { $0.bundleIdentifier == bundleIdentifier }
        settings.approvedAppsSeeded = true
        persistSettings()
        Task { await session.updateSettings(settings) }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            settings.launchAtLogin = enabled
            settings.launchAtLoginDefaultApplied = true
            persistSettings()
        } catch {
            errorText = "Could not change launch at login."
            settings.launchAtLogin = LaunchAtLogin.isEnabled
        }
    }

    func setSpeakAnswers(_ enabled: Bool) {
        settings.speakAnswers = enabled
        persistSettings()
        if !enabled {
            playback.stop()
        }
    }

    func setPresentation(_ value: TextPresentation) async {
        presentation = value
        settings.textPresentation = value
        persistSettings()
        await session.updateSettings(settings)
        await render()
    }

    func handleSimulator(_ event: DeviceInputEvent) async {
        switch event {
        case .disconnected:
            connected = false
            await simulator.disconnect()
            await render()
        case .connected:
            connected = true
            try? await simulator.connect()
            await render()
        case .rotate(let step):
            await handleDevice(.rotate(step))
        case .buttonPress(let button):
            await handleDevice(.shortPress(button.control))
        case .buttonHold(let button):
            await handleDevice(.hold(button.control))
        case .buttonRelease(let button):
            await handleDevice(.release(button.control))
        }
    }

    func handleDevice(_ gesture: DeviceGesture) async {
        await dispatchDevice(gesture)
    }

    private func dispatchDevice(_ gesture: DeviceGesture) async {
        if status == .sleeping, case .shortPress = gesture, !awtrix.displayOff {
            await apply(.wake)
            return
        }
        awtrix.volume = settings.volume
        awtrix.brightness = settings.brightness
        let disposition = awtrix.handle(
            gesture,
            // A release must still reach the recorder while the permission dialog is open.
            recording: voiceSource != nil,
            dialHolding: voiceSource == .dialHold
        )
        syncAwtrixLevels()
        switch disposition {
        case .beginTalk:
            await beginDialHold()
            return
        case .endTalk:
            await endDialHold()
            return
        case .openNotifications:
            await openNotificationViewer()
            if panelMode != .notifications {
                awtrix.finishBorrowedNotifications()
            }
            await render()
            return
        case .forwardToSmokeOS:
            let action = DeviceControlRouter.action(for: gesture, state: controlState())
            await apply(action)
            if action == .closeNotifications || action == .returnHome || action == .clearUnread {
                awtrix.finishBorrowedNotifications()
                await render()
            }
            awtrix.volume = settings.volume
            awtrix.brightness = settings.brightness
            return
        case .handled:
            if awtrix.smokeOSActive, let level = awtrix.levelText {
                showOverlay(level)
            }
            await render()
        }
    }

    private func syncAwtrixLevels() {
        if settings.volume != awtrix.volume || settings.brightness != awtrix.brightness {
            settings.volume = awtrix.volume
            settings.brightness = awtrix.brightness
            persistSettings()
        }
    }

    private func controlState() -> DeviceControlState {
        DeviceControlState(
            mode: panelMode,
            notificationIndex: notificationIndex,
            answerIndex: answerIndex,
            showingAnswer: showingReply && panelMode != .notifications,
            asleep: status == .sleeping,
            recording: isListening,
            dialHolding: isDialHolding,
            volume: settings.volume,
            brightness: settings.brightness,
            notificationCount: notificationBrowse.isEmpty ? notifications.count : notificationBrowse.count,
            answerCount: recentAnswers.count,
            markAllPage: markAllPage
        )
    }

    private func apply(_ action: DeviceControlAction) async {
        switch action {
        case .none:
            break
        case .wake:
            await session.wakeFromSleep()
            status = await session.status
            displayText = ""
            showingReply = false
            pinReply = false
            panelMode = .home
        case .beginTalk:
            await beginDialHold()
            return
        case .endTalk:
            await endDialHold()
            return
        case .openNotifications:
            await openNotificationViewer()
        case .showNotification(let index):
            markAllPage = false
            await showNotification(at: index)
        case .showMarkAll:
            markAllPage = true
            displayText = "ALL READ"
            status = .needsAttention
            beginReplyDisplay("ALL READ")
            pinReply = true
            panelMode = .notifications
        case .closeNotifications, .returnHome:
            markAllPage = false
            returnHome()
        case .clearUnread:
            markAllPage = false
            radio?.clear()
            await inbox.markAllUnreadRead()
            await refreshNotificationState()
            returnHome()
            showOverlay("CLEARED")
        case .showAnswer(let index):
            showAnswer(at: index)
        case .revealCurrentNotification:
            showingNotifications = true
            if notificationBrowse.indices.contains(notificationIndex) {
                answer = notificationBrowse[notificationIndex].text
            }
        case .setVolume(let volume):
            settings.volume = volume
            persistSettings()
            showOverlay(DeviceControlRouter.volumeLabel(volume))
        case .setBrightness(let brightness):
            settings.brightness = brightness
            persistSettings()
            showOverlay(DeviceControlRouter.brightnessLabel(brightness))
        }
        await render()
    }

    private func openNotificationViewer() async {
        await refreshNotificationState()
        let unread = notifications.filter { !$0.read }.reversed()
        notificationBrowse = unread.isEmpty ? Array(notifications.reversed()) : Array(unread)
        guard !notificationBrowse.isEmpty else {
            showOverlay("NO NOTES")
            return
        }
        panelMode = .notifications
        markAllPage = false
        await showNotification(at: 0)
    }

    private func showNotification(at index: Int) async {
        guard notificationBrowse.indices.contains(index) else { return }
        notificationIndex = index
        let item = notificationBrowse[index]
        await inbox.markRead(ts: item.ts)
        await refreshNotificationState()
        displayText = item.text
        status = .needsAttention
        beginReplyDisplay(item.text)
        pinReply = true
        panelMode = .notifications
    }

    private func showAnswer(at index: Int) {
        guard recentAnswers.indices.contains(index) else { return }
        answerIndex = index
        panelMode = .answers
        displayText = recentAnswers[index]
        status = .completed
        beginReplyDisplay(recentAnswers[index])
        pinReply = true
    }

    private func returnHome() {
        panelMode = .home
        answerIndex = nil
        notificationBrowse = []
        notificationIndex = 0
        markAllPage = false
        pinReply = false
        showingReply = false
        displayText = ""
        if status == .completed || status == .needsAttention || status == .speaking {
            status = .idle
        }
    }

    private func showOverlay(_ text: String) {
        panelOverlay = text
        overlayTicks = 14
    }

    private func rememberAnswer(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        recentAnswers.removeAll { $0 == cleaned }
        recentAnswers.insert(cleaned, at: 0)
        if recentAnswers.count > 8 {
            recentAnswers = Array(recentAnswers.prefix(8))
        }
        saveRecentAnswers(recentAnswers)
    }

    private static func loadRecentAnswers() -> [String] {
        guard let data = try? Data(contentsOf: SmokeConfig.recentAnswersURL),
              let answers = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return answers
    }

    private func saveRecentAnswers(_ answers: [String]) {
        do {
            try FileManager.default.createDirectory(at: answersURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(answers)
            try data.write(to: answersURL, options: .atomic)
        } catch {
            // Recent answers are a convenience for the dial and should not interrupt the app.
        }
    }

    func applyCLI(_ command: CLICommand) async -> IPCResponse {
        if case .panel = command {
            let data = (try? JSONEncoder().encode(panel)) ?? Data()
            return IPCResponse(ok: true, message: String(decoding: data, as: UTF8.self))
        }
        let response = await session.applyCLI(command)
        // A read-only CLI query must not put a finished reply back on the display.
        switch command {
        case .statusQuery, .help: return response
        default: break
        }
        status = await session.status
        displayText = await session.displayText
        faceOverride = await session.faceOverride
        if case .speak(let text) = command {
            playback.speak(text, volume: settings.volume)
            status = .speaking
            beginReplyDisplay(text)
        } else if case .notify(let text) = command {
            displayText = text
            status = .needsAttention
            beginReplyDisplay(text)
            if !awtrix.smokeOSActive {
                awtrix.showNotification(text, recording: isListening)
            }
        } else if case .display(let text) = command {
            if !isBusy && !isListening { panel.show(.reply, text) }
            beginReplyDisplay(text)
            if !awtrix.smokeOSActive {
                awtrix.showAnswer(text)
            }
        } else if case .face = command {
            showingReply = false
        }
        await render()
        return response
    }

    private func startRecording(source: VoiceInputSource) async {
        guard !isBusy, !changingCapture, VoiceInputPolicy.canStart(active: voiceSource, requested: source) else { return }
        errorText = ""
        do {
            voiceSource = source
            changingCapture = true
            try await holdToTalk.start()
            changingCapture = false
            guard voiceSource == source else { holdToTalk.cancel(); return }
            panel.show(.listening)
            isListening = true
            speechEngine = holdToTalk.engineName
            status = .listening
            displayText = "LISTEN"
            showingReply = false
            recordingStartedAt = Date()
            recordingElapsed = 0
            startRecordingClock()
            await render()
        } catch {
            changingCapture = false
            guard voiceSource == source else { return }
            holdToTalk.cancel()
            panel.show(.error, "CHECK MIC")
            voiceSource = nil
            isListening = false
            errorText = error.localizedDescription
            status = .error
            await render()
        }
    }

    private func finishRecording(source: VoiceInputSource, sendImmediately: Bool) async {
        guard VoiceInputPolicy.canStop(active: voiceSource, requested: source) else { return }
        guard isListening else { cancelRecording(); return }
        guard !changingCapture else { return }
        recordingClock?.cancel()
        recordingClock = nil
        do {
            changingCapture = true
            let preview = try await holdToTalk.finish()
            changingCapture = false
            guard voiceSource == source else { return }
            panel.show(.idle)
            transcriptPreview = preview.text
            speechEngine = preview.engine
            question = preview.text
            isListening = false
            voiceSource = nil
            recordingElapsed = 0
            recordingStartedAt = nil
            status = .idle
            displayText = ""
            await render()
            if sendImmediately {
                let spoken = preview.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if spoken.isEmpty {
                    await presentDeferredNotifications()
                    await render()
                } else {
                    await ask(spoken)
                }
            } else {
                await presentDeferredNotifications()
            }
        } catch {
            changingCapture = false
            guard voiceSource == source else { return }
            holdToTalk.cancel()
            panel.show(.error, "CHECK MIC")
            isListening = false
            voiceSource = nil
            recordingElapsed = 0
            recordingStartedAt = nil
            errorText = error.localizedDescription
            status = .error
            displayText = ""
            await presentDeferredNotifications()
            await render()
        }
    }

    private func startRecordingClock() {
        recordingClock?.cancel()
        recordingClock = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let started = self.recordingStartedAt, let source = self.voiceSource else { return }
                self.recordingElapsed = Date().timeIntervalSince(started)
                if VoiceInputPolicy.shouldAutoStop(elapsed: self.recordingElapsed) {
                    await self.finishRecording(source: source, sendImmediately: source == .dialHold)
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func apply(_ result: AskResult, turn: String = "") async {
        panel.show(result.ok ? .reply : .error, result.ok ? result.answer : "CHECK MAC", turn: turn)
        canCheckAgain = result.canCheckAgain
        modeText = result.mode.rawValue
        if result.ok {
            answer = result.answer
            displayText = result.answer
            status = result.local ? (await session.status) : .completed
            rememberAnswer(result.answer)
            panelMode = .home
            answerIndex = nil
            pinReply = false
            beginReplyDisplay(result.answer)
            if !awtrix.smokeOSActive {
                awtrix.showAnswer(result.answer)
            }
            if let latency = result.latencyMS {
                latencyText = AnswerFormatter.latencyLabel(milliseconds: latency)
            }
            if settings.speakAnswers && !result.answer.isEmpty {
                playback.speak(result.answer, volume: settings.volume)
                status = .speaking
            }
        } else {
            errorText = result.error ?? "Something went wrong."
            status = await session.status
            displayText = await session.displayText
            showingReply = false
        }
        statusText = status.displayName
        fileCopyWarning = await session.fileCopyMayBeStale
            ? "smokeOS refreshed the rotating Slack token in Keychain. The Phase 1 file was left unchanged and may now be stale."
            : fileCopyWarning
    }

    private func beginReplyDisplay(_ text: String) {
        displayText = text
        showingReply = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        replyTick = 0
    }

    func refreshSettingsStatus() async {
        await refreshCredentialState()
    }

    private func refreshCredentialState() async {
        do {
            if let credential = try keychain.load() {
                hasSlackCredential = true
                credentialSummary = "Keychain credential present (\(credential.scopeSet.sorted().joined(separator: ", ")))."
                await attachLiveClient()
                await applyCredentialHealth()
            } else {
                hasSlackCredential = false
                slackConnectionStatus = .notConnected
                credentialSummary = "No Keychain credential. Import the existing file or sign in before enabling live Slack."
            }
        } catch {
            hasSlackCredential = false
            slackConnectionStatus = .notConnected
            credentialSummary = "Could not read Keychain."
        }
    }

    private func attachLiveClient() async {
        if credentialSession == nil {
            credentialSession = CredentialSession(store: keychain)
        }
        guard let credentialSession else { return }
        let client = SlackHTTPClient(tokenSession: credentialSession)
        accessVerified = false
        liveClient = client
        await session.attachLiveClient(client)
    }

    private func rememberQuestion(from result: AskResult) async {
        await inbox.rememberQuestion(ts: result.sentTS, marker: result.marker)
    }

    private func startUpdatePolling() {
        updatePollTask?.cancel()
        updatePollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let delay = await self.pollForUpdates()
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func pollForUpdates() async -> TimeInterval {
        guard settings.liveSlackEnabled else {
            notificationStatus = ""
            return SmokeConfig.updatePollInterval
        }
        guard let liveClient else {
            notificationStatus = "Notifications need a Slack credential."
            return SmokeConfig.updatePollInterval
        }
        do {
            let oldest = await inbox.historyOldest()
            let messages = try await UpdatePoller.fetchMessages(client: liveClient, oldest: oldest)
            pollFailures = 0
            if (radioEnabled || clockEnabled) && !accessVerified { await checkClockAccess() }
            notificationStatus = ""
            await receiveUpdates(messages)
            return SmokeConfig.updatePollInterval
        } catch {
            pollFailures += 1
            notificationStatus = "Could not check Smoke updates."
            if error as? SlackTransportError == .reconnectRequired {
                await handleCredentialRenewalFailure(error)
            } else {
                await applyCredentialHealth()
            }
            return UpdatePoller.backoff(after: error, failures: pollFailures)
        }
    }

    func receiveUpdates(_ messages: [SlackMessage]) async {
        let fresh = await inbox.ingest(messages)
        for item in fresh { radio?.notice(item) }
        if fresh.isEmpty {
            await refreshNotificationState()
        } else {
            await handleIncomingNotifications()
        }
    }

    private func handleIncomingNotifications() async {
        pendingJump = true
        await presentDeferredNotifications()
        await render()
    }

    // Coalesce each batch into one alert. Never play over recording or a spoken answer.
    private func presentDeferredNotifications() async {
        await refreshNotificationState()
        guard pendingJump, voiceSource == nil, !isListening, !isBusy, !showingReply else { return }
        pendingJump = false
        guard let latest = notifications.last(where: { !$0.read }) else { return }
        notificationJump = true
        jumpTicksRemaining = SimulatorRenderer.jumpDurationTicks
        if notificationChirpEnabled && settings.volume > 0 && !playback.isSpeaking {
            playChirp(settings.volume)
        }
        if !awtrix.smokeOSActive {
            awtrix.showNotification(latest.text, recording: false)
        }
    }

    private func refreshNotificationState() async {
        unreadCount = await inbox.unreadCount
        awtrix.unreadCount = unreadCount
        notifications = await inbox.allNotifications
        panel.update(unread: unreadCount, notice: notifications.last(where: { !$0.read })?.text ?? "")
        if unreadCount == 0 {
            showingNotifications = showingNotifications && !notifications.isEmpty
            pendingJump = false
            jumpTicksRemaining = 0
            notificationJump = false
        }
    }

    private func persistSettings() {
        try? settings.save()
    }

    private func startIPC() {
        let server = IPCServer { [weak self] command in
            await AppModel.handleCLI(model: self, command: command)
        }
        do {
            try server.start()
            ipc = server
        } catch {
            errorText = "Local CLI socket could not start."
        }
    }

    private func startAnimation() {
        animationTask?.cancel()
        animationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.animate()
                try? await Task.sleep(for: .milliseconds(SmokeConfig.displayTickMilliseconds))
            }
        }
    }

    private static func handleCLI(model: AppModel?, command: CLICommand) async -> IPCResponse {
        guard let model else {
            return IPCResponse(ok: false, message: "smokeOS is not running.")
        }
        return await model.applyCLI(command)
    }

    func animate() async {
        tick += 1
        awtrix.tick()
        if overlayTicks > 0 {
            overlayTicks -= 1
            if overlayTicks == 0 {
                panelOverlay = ""
            }
        }
        if showingReply {
            replyTick += 1
            if !pinReply && SimulatorRenderer.replyPlayback(text: displayText, elapsedTicks: replyTick).finished {
                // Clear the panel text while retaining the full answer in the Mac window.
                returnHome()
            }
        }
        if jumpTicksRemaining > 0 {
            jumpTicksRemaining -= 1
            notificationJump = jumpTicksRemaining > 0
        }
        if pendingJump && !showingReply && !isListening && !isBusy && voiceSource == nil {
            await presentDeferredNotifications()
        }
        if let finished = await session.tick() {
            displayText = finished.message
            status = .needsAttention
            beginReplyDisplay(finished.message)
            if settings.speakAnswers {
                playback.speak(finished.message, volume: settings.volume)
            }
            if !awtrix.smokeOSActive {
                awtrix.showAnswer(finished.message)
            }
        } else if let timer = await session.localEngine.timer {
            displayText = timer.displayText()
            status = .working
            showingReply = true
            replyTick = 0
            if !awtrix.smokeOSActive {
                awtrix.showAnswer(timer.displayText())
            }
        }
        await render()
    }

    private func render() async {
        statusText = status.displayName
        awtrix.tick()
        controlGuide = awtrix.guide(recording: isListening, notificationsOpen: panelMode == .notifications)
        awtrixScreenTitle = isListening ? "LISTEN" : awtrix.screenTitle

        if !connected {
            let disconnected = SimulatorRenderer.render(SimulatorInput(connected: false, tick: tick, brightness: UInt8(clamping: settings.brightness)))
            frame = disconnected
            try? await simulator.present(disconnected)
            return
        }

        if isListening || isBusy {
            await renderSmokeOS()
            return
        }

        if awtrix.smokeOSActive {
            await renderSmokeOS()
            return
        }

        awtrix.volume = settings.volume
        awtrix.brightness = settings.brightness
        awtrix.unreadCount = unreadCount
        let next = AwtrixRenderer.render(shell: awtrix, tick: tick)
        frame = next
        try? await simulator.present(next)
    }

    // The assistant stays visible in Ask while the separate simulator follows AWTRIX's app loop.
    var assistantFrame: PixelFrame {
        let input = SimulatorInput(
            status: status,
            faceOverride: faceOverride,
            text: displayText,
            connected: connected,
            tick: tick,
            scrollOffset: scrollOffset,
            pageIndex: pageIndex,
            presentation: presentation,
            brightness: UInt8(clamping: settings.brightness),
            showingReply: showingReply,
            replyTick: replyTick,
            unreadCount: (isListening || isBusy || showingReply || panelMode != .home) ? 0 : unreadCount,
            jumpTick: jumpTicksRemaining > 0 ? (SimulatorRenderer.jumpDurationTicks - jumpTicksRemaining + 1) : 0,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            overlayText: panelOverlay,
            pinReply: pinReply
        )
        return SimulatorRenderer.render(input)
    }

    private func renderSmokeOS() async {
        let next = assistantFrame
        frame = next
        try? await simulator.present(next)
    }

    private func startMonitors() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor in
                guard let self, offline else { return }
                await self.session.recoverAfterInterruption()
                self.canCheckAgain = await self.session.pending != nil
                self.errorText = "Network changed. If a question is pending, use Check again. smokeOS will not resend."
            }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        pathMonitor = monitor

        let center = NSWorkspace.shared.notificationCenter
        let sleep = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { @Sendable [weak self] _ in
            Task { @MainActor in
                self?.cancelRecording()
                await self?.session.cancelWait()
            }
        }
        let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.session.recoverAfterInterruption()
                self.canCheckAgain = await self.session.pending != nil
                if await self.session.pending != nil {
                    self.errorText = "Mac woke up. Use Check again to look for Smoke's reply. The question will not be resent."
                }
                await self.recoverSlackConnection()
                await self.refreshCredentialState()
            }
        }
        sleepObservers = [sleep, wake]
    }

    private func applyLaunchAtLoginDefaultIfNeeded() {
        guard !settings.launchAtLoginDefaultApplied else {
            settings.launchAtLogin = LaunchAtLogin.isEnabled
            return
        }
        do {
            try LaunchAtLogin.setEnabled(true)
            settings.launchAtLogin = true
            settings.launchAtLoginDefaultApplied = true
            persistSettings()
        } catch {
            errorText = "Could not enable launch at login."
        }
    }

    private func recoverSlackConnection() async {
        guard let credentialSession else { return }
        do {
            try await credentialSession.refreshIfNeeded()
            await applyCredentialHealth()
        } catch {
            await handleCredentialRenewalFailure(error)
        }
    }

    private func startTokenMaintenance() {
        tokenMaintenanceTask?.cancel()
        tokenMaintenanceTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let delay = await self.maintainSlackTokens()
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func maintainSlackTokens() async -> TimeInterval {
        guard let credentialSession else {
            return SmokeConfig.tokenMaintenanceMaxSleep
        }
        do {
            try await credentialSession.refreshIfNeeded()
            await applyCredentialHealth()
        } catch {
            await handleCredentialRenewalFailure(error)
        }
        return await credentialSession.secondsUntilMaintenance()
    }

    private func handleCredentialRenewalFailure(_ error: Error) async {
        await applyCredentialHealth()
        if error as? SlackTransportError == .reconnectRequired {
            if !settings.slackReconnectNoticeShown {
                SlackReconnectNotifier.notifyReconnectNeeded()
                settings.slackReconnectNoticeShown = true
                persistSettings()
            }
            errorText = "Slack needs to be reconnected. Open Settings → Slack connection and choose Reconnect Slack."
        }
    }

    private func applyCredentialHealth() async {
        let health = await credentialSession?.health ?? .missing
        switch health {
        case .missing:
            slackConnectionStatus = .notConnected
        case .needsReconnect:
            slackConnectionStatus = .needsReconnect
        case .temporarilyUnavailable:
            slackConnectionStatus = .temporarilyUnavailable
        case .ready:
            slackConnectionStatus = settings.liveSlackEnabled ? .connected : .signedIn
            if settings.slackReconnectNoticeShown {
                settings.slackReconnectNoticeShown = false
                persistSettings()
            }
        }
    }
}
