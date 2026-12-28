//
//  PhoneApp.swift
//  Pythia for iPhone and the Duo
//
//  Pythia is free software under the GNU General Public License v3.
//  It builds on Moonlight (moonlight-stream), the visionOS port by RikuKunMS2
//  and tht7, and NeoMoonlight by NeoVectorX. See LICENSE.txt and NOTICE.md.
//
//  The same app as on the Vision Pro, on a phone. It shares the streaming core
//  (Limelight/), the model (Pythia/Model), the controller code (Pythia/Controllers),
//  the stream's machinery (Pythia/Stream) and the pairing and settings screens
//  (Pythia/Views). VR games and places are the headset's; this target does not build
//  them. Its own screens are in this folder: the library and the game.
//

import SwiftUI

@main
struct PythiaPhoneApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate
    @State private var store = HostStore.shared

    var body: some Scene {
        WindowGroup {
            PhoneRootView()
                .environment(store)
        }
    }
}

/// The core's app delegate (it keeps the saved PCs), with the one thing a phone adds: which
/// ways up the screen may be. Any but upside down; a game narrows it to the two on its side.
final class PhoneAppDelegate: AppDelegate {
    @MainActor static var orientations: UIInterfaceOrientationMask = .allButUpsideDown

    override func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientations
    }
}

/// Which ways up the screen may be, changed while the app runs.
@MainActor
enum PhoneOrientation {
    /// A game is a picture wider than it is tall: it is played with the phone on its side.
    static func set(_ mask: UIInterfaceOrientationMask) {
        PhoneAppDelegate.orientations = mask
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                NSLog("[Pythia] turning the screen was refused: %@", error.localizedDescription)
            }
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
        }
    }
}

extension PhoneRootView {
    /// A scene's phase in the test log's words.
    fileprivate static func word(for phase: ScenePhase) -> String {
        switch phase {
        case .active: return "in front"
        case .inactive: return "set aside"
        case .background: return "in the background"
        @unknown default: return "somewhere new"
        }
    }
}

/// The names the shared model knows the app's windows by. A phone has the one window; the
/// names are kept so that the model reads the same in both apps.
enum SceneID {
    static let library = "library"
    static let stream = "stream"
}

/// The phone's tabs.
enum PhoneTab: String {
    case games, settings
}

/// A game being played: what the stream screen is put up for.
struct PhoneSession: Identifiable {
    let id: String
    let config: StreamConfiguration
    let title: String
}

/// With a PC paired: the games and the settings, a tab each. Without one: finding and
/// pairing a PC, and nothing else. A game is played over all of it.
struct PhoneRootView: View {
    @Environment(HostStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = PhoneRootView.firstTab
    @State private var session: PhoneSession?
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    var body: some View {
        Group {
            if let host = store.currentHost {
                TabView(selection: $tab) {
                    Tab("Games", systemImage: "gamecontroller", value: PhoneTab.games) {
                        NavigationStack {
                            // A controller moves through the library only while the library is
                            // what is on show: not under a game, behind Settings, or in the background.
                            PhoneLibraryView(host: host,
                                             padEnabled: tab == .games && session == nil && scenePhase == .active,
                                             play: play)
                        }
                    }
                    Tab("Settings", systemImage: "gearshape", value: PhoneTab.settings) {
                        SettingsView(first: Self.firstSettingsPage)
                    }
                }
            } else {
                NavigationStack {
                    HostSetupView()
                }
            }
        }
        #if DEBUG
        .modifier(DebugFakeScreen())
        #endif
        // Light or dark as the phone is, unless Settings says one of the two.
        .preferredColorScheme(Appearance(rawValue: appearance)?.scheme)
        // For the test log, for finding why the app stopped when it was left on an
        // iPhone Duo: each time the app goes from in front to set aside to the background
        // and back, and whether a game was up. With the line the app writes when it starts,
        // the log then shows whether a run ended at being left.
        .onChange(of: scenePhase) { old, new in
            TestLog.send("APP\n\(Self.word(for: old)) to \(Self.word(for: new))\(session == nil ? "" : ", with a game up")",
                         toHostAt: store.currentHost?.activeAddress, always: true)
            // Back in front: anything the app has noted about itself meanwhile (a hang it came
            // through) is sent now, not at the next start.
            if new == .active { CrashReports.shared.send(toHostAt: store.currentHost?.activeAddress) }
            // And how the library was laid out meanwhile: iOS lays an app out at other sizes
            // as it puts it away (for its pictures of it), which nothing on screen shows.
            if new != .inactive, let layouts = PythiaLayoutNotes() {
                TestLog.send("LAYOUT\n" + layouts, toHostAt: store.currentHost?.activeAddress, always: true)
            }
        }
        .task {
            store.start()
            TestLog.context = { [weak store] in store?.testLogContext ?? "no store" }
            // As the headset app does: the controller reader's first scan is over before a game starts.
            _ = ControllerProbe.shared.start(for: "app")
            // Why the app last stopped, if the system has a report of it: kept, and sent to the
            // test log once a PC is known. (Asked for a little after the start: the report
            // comes when it comes.)
            CrashReports.shared.start()
            // The covers of games not installed that the phone already keeps are in hand before
            // any PC has answered; fetching the rest waits while a game is streaming (it would
            // share the Wi-Fi the picture arrives on), and says in the test log what it did.
            OwnedCovers.shared.holdsOff = { [weak store] in store?.isStreaming ?? false }
            OwnedCovers.shared.finished = { [weak store] words in
                TestLog.send("LIBRARY\n" + words, toHostAt: store?.currentHost?.activeAddress, always: true)
            }
            OwnedCovers.shared.takeInHand()
            let began = Date()
            Task {
                var said = false
                for _ in 0..<12 {
                    try? await Task.sleep(for: .seconds(5))
                    let address = store.currentHost?.activeAddress
                    // Once, as soon as there is a PC to say it to: that this is a new run of the app.
                    if !said, address != nil {
                        said = true
                        TestLog.send("APP\nstarted \(Int(Date().timeIntervalSince(began).rounded())) s ago", toHostAt: address, always: true)
                    }
                    CrashReports.shared.send(toHostAt: address)
                }
            }
            #if DEBUG
            // `-pythia.debug.coverCheck 300`: see CoverCheck.swift.
            Task { await store.runCoverCheck() }
            // `-pythia.debug.hang 7`: the main thread is held for that many seconds, eight
            // seconds in, to see the hang watch write down where.
            // `-pythia.debug.stalls YES`: the log says each time the main thread was away for
            // more than a fifth of a second, and how long.
            if UserDefaults.standard.bool(forKey: "pythia.debug.stalls") { PythiaStartStallMeter() }
            let held = UserDefaults.standard.double(forKey: "pythia.debug.hang")
            if held > 0 {
                Task {
                    try? await Task.sleep(for: .seconds(8))
                    NSLog("[Pythia debug] holding the main thread for %.0f seconds", held)
                    Thread.sleep(forTimeInterval: held)
                }
            }
            // `-pythia.debug.landscape YES` turns the phone on its side from the start: nothing
            // can turn a simulator from a script.
            if UserDefaults.standard.bool(forKey: "pythia.debug.landscape") {
                // (`-pythia.debug.landscapeSide left|right`: that way up, not whichever comes.)
                let side = UserDefaults.standard.string(forKey: "pythia.debug.landscapeSide")
                PhoneOrientation.set(side == "left" ? .landscapeLeft : side == "right" ? .landscapeRight : .landscape)
            }
            // `-pythia.debug.upright YES` the other way: a simulator stays as the last run left it.
            if UserDefaults.standard.bool(forKey: "pythia.debug.upright") {
                PhoneOrientation.set(.portrait)
            }
            // `-pythia.debug.phoneStream YES` (with `sampleLibrary` and `fakeStream`) goes straight
            // into the first stand-in game, for pictures of the game's screen.
            if UserDefaults.standard.bool(forKey: "pythia.debug.phoneStream"), let first = SampleLibrary.items.first {
                try? await Task.sleep(for: .seconds(1))
                play(first)
            }
            #endif
        }
        .fullScreenCover(item: $session) { session in
            PhoneStreamScreen(session: session) {
                self.session = nil
            }
            .environment(store)
        }
    }

    /// Starts a game on this screen.
    private func play(_ item: LibraryItem) {
        guard session == nil, !store.isStreaming else { return }
        #if DEBUG
        // A game of the stand-in library has no PC behind it: its screen comes up all the same.
        if item.app == nil {
            let config = StreamConfiguration()
            let settings = StreamSettings.current
            config.width = Int32(settings.width)
            config.height = Int32(settings.height)
            config.frameRate = Int32(settings.frameRate)
            config.bitRate = Int32(settings.bitrateKbps)
            config.appName = item.title
            PhoneScreenFit.apply(to: config)
            NSLog("[Pythia debug] asking for a picture of %d x %d (the screen is %.3f to 1)", config.width, config.height, PhoneScreenFit.aspect)
            let id = store.beginSampleSession(config, name: item.title, art: item.cover)
            session = PhoneSession(id: id, config: config, title: item.title)
            return
        }
        #endif
        guard let app = item.app, let host = store.currentHost else { return }
        guard let config = store.streamConfiguration(for: app) else { return }
        PhoneScreenFit.apply(to: config)
        // Asked again right before every launch: it is how the PC knows this device carries its
        // own desk controls, even after the PC restarted.
        Task { await store.refreshHostPolicy(for: host) }
        let id = store.beginSession(config, app: app)
        session = PhoneSession(id: id, config: config, title: item.title)
    }

    /// `-pythia.debug.settingsPage pc|stream|controllers|about` opens Settings on that page.
    private static var firstSettingsPage: SettingsPage? {
        #if DEBUG
        if let word = UserDefaults.standard.string(forKey: "pythia.debug.settingsPage") { return SettingsPage(rawValue: word) }
        #endif
        return nil
    }

    /// `-pythia.debug.phoneTab settings` opens on that tab, for pictures.
    private static var firstTab: PhoneTab {
        #if DEBUG
        if let word = UserDefaults.standard.string(forKey: "pythia.debug.phoneTab"), let tab = PhoneTab(rawValue: word) { return tab }
        #endif
        return .games
    }
}

#if DEBUG
/// `-pythia.debug.fakeSize 951x669` lays the app out at that size in points, drawn as large as
/// fits the screen it is really on: the open Duo's screen, which its simulator cannot show.
/// `-pythia.debug.fakeColumn 44` keeps that much of its right edge clear, as the Duo's status
/// column does.
private struct DebugFakeScreen: ViewModifier {
    private static let size: CGSize? = {
        guard let words = UserDefaults.standard.string(forKey: "pythia.debug.fakeSize") else { return nil }
        let parts = words.lowercased().split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }()

    func body(content: Content) -> some View {
        if let size = Self.size {
            GeometryReader { area in
                let scale = min(area.size.width / size.width, area.size.height / size.height)
                content
                    .safeAreaInset(edge: .trailing, spacing: 0) {
                        Color.clear.frame(width: CGFloat(UserDefaults.standard.double(forKey: "pythia.debug.fakeColumn")))
                    }
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(scale)
                    .frame(width: area.size.width, height: area.size.height)
            }
            .ignoresSafeArea()
            .background(.black)
        } else {
            content
        }
    }
}
#endif
