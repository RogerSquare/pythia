//
//  RootView.swift
//  Pythia
//

import SwiftUI

/// The library window's tabs, in the system's tab bar at the window's side.
enum AppTab: String {
    case games, places, settings
}

/// With a PC paired: the games, the places and the settings, a tab each. Without one: finding
/// and pairing a PC, and nothing else.
struct RootView: View {
    @Environment(HostStore.self) private var store
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.scenePhase) private var scenePhase
    /// Games each time the window opens: it is what the app is for.
    @State private var tab = Self.firstTab

    #if DEBUG
    private static var closedForDebug = false
    #endif

    /// `-pythia.debug.firstRun YES` shows the first screen as someone with no PC paired gets
    /// it, without forgetting the PC this simulator is paired with.
    static var showsFirstRun: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "pythia.debug.firstRun")
        #else
        return false
        #endif
    }

    var body: some View {
        Group {
            if let host = store.currentHost, !Self.showsFirstRun {
                TabView(selection: $tab) {
                    Tab("Games", systemImage: "gamecontroller", value: AppTab.games) {
                        NavigationStack {
                            // A controller moves through the games only while they are on show.
                            LibraryView(host: host, padEnabled: tab == .games)
                        }
                    }
                    Tab("Places", systemImage: "mountain.2", value: AppTab.places) {
                        NavigationStack {
                            PlacesPage()
                        }
                    }
                    Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                        // Only while it is the tab on show. A tab's pages live on when another
                        // tab is chosen, and some of these work all the while they live (the
                        // Controllers page reads and draws thirty times a second).
                        if tab == .settings {
                            SettingsView(first: Self.firstSettingsPage)
                        } else {
                            Color.clear
                        }
                    }
                }
            } else {
                NavigationStack {
                    HostSetupView()
                }
            }
        }
        .task {
            store.start()
            TestLog.context = { [weak store] in store?.testLogContext ?? "no store" }
            // The controller reader scans for 20 seconds the first time it starts, and a Bluetooth
            // scan takes radio time from Wi-Fi. Start it here, with the library, so that scan is
            // over and the controller is already connected by the time a game starts. It then
            // stays up for as long as the app runs.
            _ = ControllerProbe.shared.start(for: "app")
            await PlaceDebug.run(open: openImmersiveSpace, dismiss: dismissImmersiveSpace)
            await debugTabAfter()
        }
        .onAppear {
            store.libraryVisible = true
            if let finished = store.sessionToClose {
                store.sessionToClose = nil
                dismissWindow(id: SceneID.stream, value: finished)
            }
        }
        .onDisappear {
            store.libraryVisible = false
            PlacePlayer.shared.libraryShowing = false
            // (A place stays up when the window goes: it has its own way back to the window
            // and its own way out, PlaceWayBack.swift. Until 2026-12-27 the place was taken
            // down here, which on the headset did not happen: a closed window is put in the
            // background and this is not called.)
        }
        // A window the wearer closes is not taken apart: it goes to the background. That, and
        // not this view going away, is what says the window is no longer showing.
        .onChange(of: scenePhase, initial: true) { _, phase in
            PlacePlayer.shared.libraryShowing = phase != .background
            #if DEBUG
            // `-pythia.debug.closeLibraryAfter <seconds>`: close this window that long after
            // it first shows, as a press on its close button would (nothing can press in the
            // simulator), to see what a place does with no window.
            let wait = UserDefaults.standard.double(forKey: "pythia.debug.closeLibraryAfter")
            if wait > 0, phase == .active, !Self.closedForDebug {
                Self.closedForDebug = true
                Task {
                    try? await Task.sleep(for: .seconds(wait))
                    dismissWindow(id: SceneID.library)
                }
            }
            #endif
        }
    }

    /// `-pythia.debug.tabAfter "games@8"` goes to that tab after so many seconds, as a press on
    /// the tab bar would, and then says once a second for a while how often the Controllers
    /// page was worked out: it should not be at all while another tab is up.
    private func debugTabAfter() async {
        #if DEBUG
        guard let words = UserDefaults.standard.string(forKey: "pythia.debug.tabAfter") else { return }
        let parts = words.split(separator: "@")
        guard parts.count == 2, let next = AppTab(rawValue: String(parts[0])), let wait = Double(parts[1]) else { return }
        var before = ControllersView.debugDraws
        for second in 1...Int(wait) {
            try? await Task.sleep(for: .seconds(1))
            NSLog("[Pythia debug] idle work: second %d on %@, the Controllers page worked out %d times", second, tab.rawValue, ControllersView.debugDraws - before)
            before = ControllersView.debugDraws
        }
        tab = next
        for second in 1...8 {
            try? await Task.sleep(for: .seconds(1))
            NSLog("[Pythia debug] idle work: second %d on %@, the Controllers page worked out %d times", second, tab.rawValue, ControllersView.debugDraws - before)
            before = ControllersView.debugDraws
        }
        #endif
    }

    /// For pictures from the simulator, where no tab can be pressed:
    ///   -pythia.debug.tab games|places|settings   the tab the window opens on
    ///   -pythia.debug.settingsPage pc|stream|controllers|vr|about   the Settings tab, on that page
    ///   -pythia.debug.showHosts YES               the Settings tab, on its PC page
    ///   -pythia.debug.showControllers YES         the Settings tab, on its Controllers page
    ///   -pythia.debug.showStreamSettings YES|VR   the Settings tab, on Stream or on VR
    private static var firstTab: AppTab {
        #if DEBUG
        if debugSettingsPage != nil { return .settings }
        if let name = UserDefaults.standard.string(forKey: "pythia.debug.tab"), let tab = AppTab(rawValue: name) { return tab }
        #endif
        return .games
    }

    /// The page Settings opens on: the PC, unless a test switch names another.
    private static var firstSettingsPage: SettingsPage {
        #if DEBUG
        if let page = debugSettingsPage { return page }
        #endif
        return .pc
    }

    #if DEBUG
    private static var debugSettingsPage: SettingsPage? {
        let defaults = UserDefaults.standard
        if let name = defaults.string(forKey: "pythia.debug.settingsPage"), let page = SettingsPage(rawValue: name) { return page }
        if defaults.bool(forKey: "pythia.debug.showControllers") { return .controllers }
        if let word = defaults.string(forKey: "pythia.debug.showStreamSettings") {
            if word == "VR" { return .vr }
            if (word as NSString).boolValue { return .stream }
        }
        if defaults.bool(forKey: "pythia.debug.showHosts") { return .pc }
        return nil
    }
    #endif
}
