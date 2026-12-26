import XCTest
@testable import SmokeOSCore

final class AppLaunchTests: XCTestCase {
    private let safari = ApprovedApp(
        displayName: "Safari",
        bundleIdentifier: "com.apple.Safari",
        bundlePath: "/Applications/Safari.app",
        aliases: ["safari"]
    )
    private let chrome = ApprovedApp(
        displayName: "Google Chrome",
        bundleIdentifier: "com.google.Chrome",
        bundlePath: "/Applications/Google Chrome.app",
        aliases: ["chrome", "google chrome"]
    )

    func testParserAcceptsDirectLaunchCommands() {
        XCTAssertEqual(AppLaunchParser.parse("open Safari")?.requestedName, "safari")
        XCTAssertEqual(AppLaunchParser.parse("launch Spotify")?.requestedName, "spotify")
        XCTAssertEqual(AppLaunchParser.parse("open Notes")?.requestedName, "notes")
        XCTAssertEqual(AppLaunchParser.parse("can you open Safari?")?.requestedName, "safari")
        XCTAssertEqual(AppLaunchParser.parse("open Safari please")?.requestedName, "safari")
        XCTAssertEqual(AppLaunchParser.parse("Please launch the Notes")?.requestedName, "notes")
        XCTAssertEqual(AppLaunchParser.parse("open Chrome")?.requestedName, "chrome")
        XCTAssertEqual(AppLaunchParser.parse("open VS Code")?.requestedName, "vs code")
    }

    func testParserLeavesQuestionsAndNonAppPhrasesForSmoke() {
        XCTAssertNil(AppLaunchParser.parse("Like if i ask you to open an app what would handle that"))
        XCTAssertNil(AppLaunchParser.parse("open a new topic"))
        XCTAssertNil(AppLaunchParser.parse("What happens if I open Safari?"))
        XCTAssertNil(AppLaunchParser.parse("timer 25"))
        XCTAssertNil(AppLaunchParser.parse("open /Applications/Safari.app"))
        XCTAssertNil(AppLaunchParser.parse("open https://example.com"))
    }

    func testResolverUsesApprovedAppsAndAliases() {
        let installed = [
            InstalledApp(displayName: "Safari", bundleIdentifier: "com.apple.Safari"),
            InstalledApp(displayName: "Google Chrome", bundleIdentifier: "com.google.Chrome", aliases: ["chrome"]),
            InstalledApp(displayName: "Spotify", bundleIdentifier: "com.spotify.client", aliases: ["spotify"]),
        ]
        XCTAssertEqual(
            AppLaunchResolver.resolve("safari", approved: [safari], installed: installed),
            .approved(safari)
        )
        XCTAssertEqual(
            AppLaunchResolver.resolve("chrome", approved: [chrome], installed: installed),
            .approved(chrome)
        )
        XCTAssertEqual(
            AppLaunchResolver.resolve("spotify", approved: [safari], installed: installed),
            .notApproved("Spotify")
        )
        XCTAssertEqual(
            AppLaunchResolver.resolve("calculator", approved: [safari], installed: installed),
            .notFound("calculator")
        )
    }

    func testAmbiguousApprovedNamesDoNotLaunch() {
        let first = ApprovedApp(displayName: "Editor One", bundleIdentifier: "app.one", aliases: ["editor"])
        let second = ApprovedApp(displayName: "Editor Two", bundleIdentifier: "app.two", aliases: ["editor"])
        let resolution = AppLaunchResolver.resolve("editor", approved: [first, second], installed: [])
        XCTAssertEqual(resolution, .ambiguous(["Editor One", "Editor Two"]))
    }

    func testDirectLaunchStaysLocalAndUsesMockLauncher() async {
        let demo = DemoTransport(pollsBeforeReply: 0)
        let launcher = MockAppLauncher()
        let catalog = MockAppCatalog(apps: [
            InstalledApp(displayName: "Safari", bundleIdentifier: "com.apple.Safari", aliases: ["safari"]),
        ])
        let session = BridgeSession(
            settings: AppSettings(approvedApps: [safari], approvedAppsSeeded: true),
            demoClient: demo,
            appLauncher: launcher,
            appCatalog: catalog
        )

        let opened = await session.ask("can you open Safari?")
        XCTAssertTrue(opened.ok)
        XCTAssertTrue(opened.local)
        XCTAssertEqual(opened.answer, "Opened Safari.")
        let launched = await launcher.launched
        XCTAssertEqual(launched.map(\.bundleIdentifier), ["com.apple.Safari"])
        let posts = await demo.postedTexts
        XCTAssertTrue(posts.isEmpty)
    }

    func testUnapprovedMissingAndFailedLaunchesDoNotOpenApps() async {
        let launcher = MockAppLauncher()
        let catalog = MockAppCatalog(apps: [
            InstalledApp(displayName: "Safari", bundleIdentifier: "com.apple.Safari", aliases: ["safari"]),
            InstalledApp(displayName: "Spotify", bundleIdentifier: "com.spotify.client", aliases: ["spotify"]),
        ])
        let session = BridgeSession(
            settings: AppSettings(approvedApps: [safari], approvedAppsSeeded: true),
            appLauncher: launcher,
            appCatalog: catalog
        )

        let blocked = await session.ask("open Spotify")
        XCTAssertEqual(blocked.answer, "Spotify is installed but not approved. Add it in Settings.")
        let missing = await session.ask("open Calculator")
        XCTAssertEqual(missing.answer, "Could not find an app named calculator.")
        let launchedBeforeFailure = await launcher.launched
        XCTAssertTrue(launchedBeforeFailure.isEmpty)

        let failing = MockAppLauncher(outcome: .failed("Could not open Safari."))
        let failingSession = BridgeSession(
            settings: AppSettings(approvedApps: [safari], approvedAppsSeeded: true),
            appLauncher: failing,
            appCatalog: catalog
        )
        let failed = await failingSession.ask("open Safari")
        XCTAssertFalse(failed.ok)
        XCTAssertEqual(failed.error, "Could not open Safari.")
    }

    func testQuestionsAboutOpeningAppsStillGoToSmoke() async {
        let demo = DemoTransport(pollsBeforeReply: 0)
        let launcher = MockAppLauncher()
        let clock = ManualWaitClock()
        let waiter = ReplyWaiter(timeout: 9, pollInterval: 2, clock: clock, sleeper: ImmediateWaitSleeper(clock: clock))
        let session = BridgeSession(
            settings: AppSettings(approvedApps: [safari], approvedAppsSeeded: true),
            demoClient: demo,
            waiter: waiter,
            appLauncher: launcher,
            appCatalog: MockAppCatalog(apps: [
                InstalledApp(displayName: "Safari", bundleIdentifier: "com.apple.Safari", aliases: ["safari"]),
            ])
        )

        let asked = await session.ask("Like if i ask you to open an app what would handle that")
        XCTAssertTrue(asked.ok)
        XCTAssertFalse(asked.local)
        let topic = await session.ask("open a new topic")
        XCTAssertTrue(topic.ok)
        XCTAssertFalse(topic.local)
        let launched = await launcher.launched
        XCTAssertTrue(launched.isEmpty)
        let posts = await demo.postedTexts
        XCTAssertEqual(posts.count, 2)
    }

    func testOldSettingsDecodeWithoutApprovedApps() throws {
        let json = """
        {"liveSlackEnabled":true,"speakAnswers":false,"launchAtLogin":false,"replyTimeout":90,"textPresentation":"scroll","importedCredentialNoticeShown":false}
        """.data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        XCTAssertTrue(settings.liveSlackEnabled)
        XCTAssertTrue(settings.approvedApps.isEmpty)
        XCTAssertFalse(settings.approvedAppsSeeded)
    }

    func testSeedUsesOnlyInstalledBuiltInApps() {
        let catalog = MockAppCatalog(apps: [
            InstalledApp(displayName: "Safari", bundleIdentifier: "com.apple.Safari", bundlePath: "/Applications/Safari.app"),
            InstalledApp(displayName: "Notes", bundleIdentifier: "com.apple.Notes", bundlePath: "/System/Applications/Notes.app"),
        ])
        let seeded = ApprovedAppDefaults.seed(from: catalog)
        XCTAssertEqual(Set(seeded.map(\.bundleIdentifier)), ["com.apple.Safari", "com.apple.Notes"])
        XCTAssertFalse(seeded.contains { $0.bundleIdentifier == "com.apple.Music" })
    }
}
