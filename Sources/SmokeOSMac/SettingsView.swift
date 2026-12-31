import AppKit
import SwiftUI
import SmokeOSCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var section: SettingsSection? = .general
    @State private var showAdvanced = false

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $section) { item in
                Label(item.title, systemImage: item.symbol)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 168, ideal: 180, max: 200)
            .listStyle(.sidebar)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text((section ?? .general).title)
                        .font(.title.weight(.semibold))
                        .fontDesign(.rounded)
                    sectionContent
                    if !model.errorText.isEmpty {
                        Text(model.errorText)
                            .font(.callout)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(SmokeStyle.background)
        }
        .tint(SmokeStyle.accent)
        .frame(minWidth: 680, idealWidth: 740, minHeight: 480, idealHeight: 540)
        .onAppear {
            Task { await model.refreshSettingsStatus() }
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch section ?? .general {
        case .general:
            generalSection
        case .slack:
            slackSection
        case .clock:
            settingsCard {
                Text("TC002 Bluetooth").font(.headline)
                Text("Requires the smokeOS firmware. In live mode the paired dial sends spoken questions directly to Smoke. Enabling Bluetooth turns off the Wi-Fi listener.").foregroundStyle(.secondary)
                HStack {
                    Button("Import pairing file") { model.importRadioKey() }
                    Button(model.radioEnabled ? "Disable" : "Connect") { model.configureRadio(!model.radioEnabled) }
                    Button("Forget clock") { model.forgetRadio() }
                }
                Text(model.radioStatus).font(.callout)
                Button("Check Slack access without posting") { Task { await model.checkClockAccess() } }
                if !model.accessStatus.isEmpty { Text(model.accessStatus).font(.callout) }
            }
            settingsCard {
                Text("Use trusted home Wi-Fi only. The clock key, audio and display travel over local HTTP.")
                    .foregroundStyle(.secondary)
                TextField("TC002 IPv4 address", text: $model.clockIP)
                HStack {
                    Button(model.clockEnabled ? "Apply address" : "Enable Wi-Fi") {
                        model.configureClock(enabled: true)
                    }
                    if model.clockEnabled {
                        Button("Disable") { model.configureClock(enabled: false) }
                    }
                }
                if model.clockEnabled {
                    Divider()
                    HStack {
                        Button("Copy clock key") { model.copyClockKey() }
                        Button("Replace key") { model.configureClock(enabled: true, rotate: true) }
                    }
                }
                Text(model.clockStatus).font(.callout)
            }
        case .voice:
            voiceSection
        case .apps:
            appsSection
        }
    }

    private var generalSection: some View {
        settingsCard {
            settingsRow(
                title: "Launch at login",
                subtitle: "Keep smokeOS in the menu bar after you sign in. You can turn this off."
            ) {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.settings.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            Divider()
            settingsRow(
                title: "Notification chirp",
                subtitle: "Play a short sound on this Mac for new Smoke updates and test notifications."
            ) {
                Toggle("Notification chirp", isOn: Binding(
                    get: { model.notificationChirpEnabled },
                    set: { model.setNotificationChirp($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }
    }

    private var slackSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard {
                HStack(alignment: .center, spacing: 12) {
                    Circle()
                        .fill(connectionColor)
                        .frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(connectionTitle)
                            .font(.headline)
                        Text(connectionDetail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(model.hasSlackCredential ? "Reconnect Slack" : "Sign in with Slack") {
                        Task { await model.signIn() }
                    }
                    .buttonStyle(.borderedProminent)
                }

                Divider()

                settingsRow(
                    title: "Live Slack",
                    subtitle: model.settings.liveSlackEnabled
                        ? "Questions go to Smoke in #smokeos-test."
                        : "Demo mode stays on this Mac and sends nothing."
                ) {
                    Toggle("Live Slack", isOn: Binding(
                        get: { model.settings.liveSlackEnabled },
                        set: { value in Task { await model.enableLiveSlack(value) } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }

            if !model.fileCopyWarning.isEmpty {
                Text(model.fileCopyWarning)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(model.credentialSummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("Import copies the existing credential file into the Keychain and leaves the original file in place. If smokeOS later refreshes a rotating token, the other copy can become stale. smokeOS does not write that file unless you export.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Import existing credential") {
                            Task { await model.importExistingCredential() }
                        }
                        Button("Export credential") {
                            Task { await model.exportCredentialToPhase1File() }
                        }
                    }
                }
                .padding(.top, 8)
            }
            .padding(14)
            .background(SmokeStyle.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var voiceSection: some View {
        settingsCard {
            settingsRow(
                title: "Speak answers",
                subtitle: "Play Smoke’s reply on this Mac."
            ) {
                Toggle("Speak answers", isOn: Binding(
                    get: { model.settings.speakAnswers },
                    set: { model.setSpeakAnswers($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Dictation")
                    .font(.body.weight(.medium))
                Text("Click Dictate to start, then click again to stop. The dial stays hold-to-talk. Speech stays on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Approved apps can be opened with a direct command such as open Safari.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Add application…") {
                    model.addApprovedApplication()
                }
                .buttonStyle(.borderedProminent)
            }

            if model.settings.approvedApps.isEmpty {
                Text("No approved apps yet.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 12)], spacing: 12) {
                    ForEach(model.settings.approvedApps) { app in
                        VStack(spacing: 8) {
                            Image(nsImage: appIcon(for: app))
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 48, height: 48)
                            Text(app.displayName)
                                .font(.callout.weight(.medium))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                            Button("Remove") {
                                model.removeApprovedApplication(app.bundleIdentifier)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 132)
                        .background(SmokeStyle.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }

    private var connectionTitle: String {
        switch model.slackConnectionStatus {
        case .connected:
            return "Connected"
        case .signedIn:
            return "Signed in"
        case .needsReconnect:
            return "Reconnect needed"
        case .temporarilyUnavailable:
            return "Temporarily unavailable"
        case .notConnected:
            return "Not connected"
        }
    }

    private var connectionDetail: String {
        switch model.slackConnectionStatus {
        case .connected:
            return "smokeOS renews the Slack token automatically and can ask Smoke."
        case .signedIn:
            return "Turn on Live Slack when you want questions to reach Smoke."
        case .needsReconnect:
            return "The saved Slack refresh token expired or was revoked. Reconnect to continue."
        case .temporarilyUnavailable:
            return "smokeOS could not renew Slack just now and will retry automatically."
        case .notConnected:
            return "Sign in to connect smokeOS to Smoke."
        }
    }

    private var connectionColor: Color {
        switch model.slackConnectionStatus {
        case .connected:
            return .green
        case .signedIn:
            return SmokeStyle.accent
        case .needsReconnect:
            return .red
        case .temporarilyUnavailable:
            return .orange
        case .notConnected:
            return .secondary
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SmokeStyle.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SmokeStyle.line))
    }

    private func settingsRow<Accessory: View>(
        title: String,
        subtitle: String,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            accessory()
        }
    }

    private func appIcon(for app: ApprovedApp) -> NSImage {
        let image: NSImage
        if let url = WorkspaceAppLauncher.resolvedBundleURL(for: app) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        image.size = NSSize(width: 48, height: 48)
        return image
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general
    case slack
    case voice
    case clock
    case apps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .slack: return "Slack connection"
        case .clock: return "TC002"
        case .voice: return "Voice"
        case .apps: return "Apps"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .slack: return "bubble.left.and.bubble.right"
        case .clock: return "clock"
        case .voice: return "mic"
        case .apps: return "square.grid.2x2"
        }
    }
}
