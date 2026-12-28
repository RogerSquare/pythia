//
//  LibraryView.swift
//  Pythia
//
//  The game library for one PC. Choosing a game opens the stream window
//  straight into it.
//
//  Laid out after the Steam Deck: first a row of the games played last, ending in a tile that
//  leads to all of them; behind that tile the whole library as a grid of covers with a line
//  of filters over it (GameRow.swift has both). This took the place of one long
//  row with a second, half cut off, under it.
//

import SwiftUI

struct LibraryView: View {
    @Environment(HostStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    let host: TemporaryHost
    /// False while another tab is up, so a controller does not move things that are not on show.
    var padEnabled = true

    @State private var launchError: String?
    /// Why a VR game could not be started or went away, in words.
    @State private var vrFailure: String?
    /// The game a controller has moved to. Nil until a controller is used.
    @State private var selectedID: String?
    @State private var pad = LibraryPad()
    /// A game not installed that was chosen: asked about before anything is sent to the PC.
    @State private var toInstall: HostStore.OwnedGame?
    /// What came of asking the PC to install a game, in words.
    @State private var installNote: String?
    /// A game that only runs in VR was chosen on a device that cannot show VR: said, not started.
    @State private var vrOnly: LibraryItem?
    /// A game that plays in a headset and on a screen was chosen: which way is being asked.
    @State private var vrChoice: LibraryItem?
    /// The game a controller asked the options of.
    @State private var optionsFor: LibraryEntry?
    /// Asked for with the Refresh button, and the PC has not answered yet.
    @State private var reloading = false
    /// The HUD's settings, or one VR game's own, open over the library.
    @State private var vrSettings: VRSettingsSheet?
    /// The game hidden a moment ago: a line at the foot of the window offers to undo it.
    @State private var justHidden: LibraryEntry?
    @State private var search = ""
    /// The whole library is on show, as a grid: not the row of the games played last.
    @State private var showsAll = LibraryView.startsOnGrid
    @AppStorage("pythia.library.filter") private var filterRaw = LibraryFilter.all.rawValue
    /// Covers across in the grid, as it was last laid out: a controller's up and down go by it.
    @State private var across = 6
    /// Names each game's hover group: a tile in the row and its art in the backdrop share one.
    @Namespace private var hover

    var body: some View {
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let games = store.library(for: host, sort: .recent)
        let items = searching ? store.library(for: host, search: search) : Array(games.prefix(GameRowLayout.shown))
        let filters = store.libraryFilters(for: host)
        // A filter can go away under the choice: the last non-Steam game removed, say.
        let filter = LibraryFilter(rawValue: filterRaw).flatMap { wanted in filters.contains { $0.filter == wanted } ? wanted : nil } ?? .all
        let entries = showsAll && !searching ? store.library(for: host, filter: filter) : []
        // A search looks through the whole library: the games on the PC, and the ones not installed.
        let found: [LibraryEntry] = searching
            ? items.map { .installed($0) }
                + store.notInstalled(for: host).filter { $0.name.localizedCaseInsensitiveContains(search.trimmingCharacters(in: .whitespaces)) }.map { .owned($0) }
            : []

        Group {
            if searching {
                if found.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    LibraryGrid(filters: [], filter: .constant(.all), entries: found, selectedID: nil,
                                ownedVR: { store.vrKind(steamID: $0.id, on: host) },
                                ownedInstall: { store.installState(of: $0, on: host) },
                                play: launch, install: { toInstall = $0 }, hide: hide, quit: quit, hideOwned: hide)
                }
            } else if games.isEmpty {
                emptyState
            } else if showsAll {
                LibraryGrid(filters: filters, filter: Binding(get: { filter }, set: { filterRaw = $0.rawValue }),
                            entries: entries,
                            selectedID: entries.contains { $0.id == selectedID } ? selectedID : nil,
                            ownedVR: { store.vrKind(steamID: $0.id, on: host) },
                            ownedInstall: { store.installState(of: $0, on: host) },
                            acrossChanged: { across = $0 },
                            play: launch, install: { toInstall = $0 }, hide: hide, quit: quit, hideOwned: hide, show: show,
                            hiddenNote: { store.isHiddenInSteam($0, on: host) ? "Hidden in Steam" : nil })
            } else {
                GameRowLayout(items: items,
                              total: filters.first { $0.filter == .all }?.count ?? games.count,
                              wideArt: { store.wideArt(for: $0) },
                              hover: hover,
                              selectedID: items.contains { $0.id == selectedID } || selectedID == GameRowLayout.allGamesID ? selectedID : nil,
                              setupHint: store.showsKeyHint(for: host) ? SetupHint(
                                title: "Games you own but haven't installed can show here",
                                text: PCSetup.ToDo.addSteamKey.howTo(on: host.name),
                                dismiss: { store.dismissKeyHint(for: host) }) : nil,
                              showAll: { open(grid: true) },
                              play: launch, hide: hide, quit: quit)
            }
        }
        .background {
            // Dark, with the art of the game being looked at behind the row: the Deck's backdrop.
            // Behind the grid it is only dark: a cover there has no banner to show.
            let row = searching || showsAll ? [] : items
            LibraryBackdrop(layers: row.compactMap { item in
                                store.wideArt(for: item)
                                    .map { LibraryBackdrop.Layer(id: item.id, title: item.title, art: $0.backdrop) }
                            },
                            restID: row.first { $0.id == selectedID }?.id ?? row.first?.id,
                            restCover: (row.first { $0.id == selectedID } ?? row.first)?.cover,
                            followsEyes: !row.contains { $0.id == selectedID },
                            hover: hover)
        }
        .searchable(text: $search, prompt: "Search games")
        .toolbar {
            if showsAll, !searching {
                // The way back from the whole library to the row of the games played last.
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        open(grid: false)
                    } label: {
                        Label("Recent", systemImage: "chevron.backward")
                    }
                    .help("Back to the games played last")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    guard !reloading else { return }
                    reloading = true
                    Task {
                        await reload()
                        reloading = false
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .symbolEffect(.rotate, isActive: reloading)     // until the PC has answered
                }
                .help("Ask \(host.name) for its games again")
            }
            // The PC's desktop and Steam's Big Picture mode, each a button of its own, when the PC
            // has such an entry. Neither is a game, so neither is in the rows.
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let desktop = store.entry(named: ["Desktop"], on: host) {
                    // Picture and word side by side, not a Label: the bar shows a Label as its
                    // picture alone, and three small pictures of screens in a row tell nobody anything.
                    Button {
                        launch(desktop)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "display")
                            Text(desktop.isRunning ? "Desktop (running)" : "Desktop")
                        }
                    }
                    .help("Show \(host.name)'s desktop")
                }
                // Apollo calls its own entry "Steam Big Picture"; this PC's is named "Steam".
                if let bigPicture = store.entry(named: ["Steam Big Picture", "Big Picture", "Steam"], on: host) {
                    Button {
                        launch(bigPicture)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "gamecontroller")
                            Text(bigPicture.isRunning ? "Big Picture (running)" : "Big Picture")
                        }
                    }
                    .help("Open Steam's Big Picture mode on \(host.name)")
                }
                // SteamVR by itself, with no game: its own Home, and Steam's environments to walk
                // about in. Where this headset can show VR and the PC says it can open SteamVR
                // alone.
                if VRTest.isOn, store.opensSteamVR(on: host) {
                    Button {
                        openSteamVR()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "visionpro")
                            Text("SteamVR")
                        }
                    }
                    .help("Open SteamVR on \(host.name) by itself: its Home and Steam's environments, with no game")
                }
            }
            // Where this headset can show VR and the PC has some to show.
            if VRTest.isOn, store.opensSteamVR(on: host) || games.contains(where: { $0.vr != nil }) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        vrSettings = .everyGame
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                            Text("HUD")
                        }
                    }
                    .help("The HUD in VR games: whether there is one, and its settings")
                    .accessibilityIdentifier("hud-settings")
                }
            }
        }
        .sheet(item: $vrSettings) { VRSettingsSheetView($0, on: host) }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if store.launchBlocked.contains(host.uuid) {
                    PermissionBanner(hostName: host.name) {
                        Task { await reload() }
                    }
                }
                VRPlayBanner()
            }
        }
        .task(id: host.uuid) {
            applyDebugLibraryOptions()
            await reload()
            runDebugLaunch()
            await runDebugInstall()
            // Pick up games installed or removed on the PC while the library is open: once a
            // minute, and every two seconds while a game is on its way there, so its cover
            // shows how far it has got. The window is closed during a stream, which cancels this.
            var ticks = 0
            var wasInstalling = false
            while (try? await Task.sleep(for: .seconds(2))) != nil {
                ticks += 1
                let installing = store.isInstalling(on: host)
                // A game that has just finished arriving is among the installed ones now.
                if ticks % 30 == 0 || (wasInstalling && !installing) { await store.refreshApps(for: host) }
                if ticks % 30 == 0 || installing || wasInstalling { await store.refreshNotInstalled(for: host) }
                wasInstalling = installing
            }
        }
        .onAppear {
            pad.onMove = { move(with: $0) }
            if padEnabled && !VRPlay.shared.keepsRadioQuiet { pad.start() }
        }
        .onDisappear { pad.stop() }
        .task {
            // For the test log: what the library is doing with the controller and the radio,
            // once a second, so a stretch of poor connection can be laid against it.
            var seconds = 0
            while (try? await Task.sleep(for: .seconds(1))) != nil {
                // While a VR game is played the radio is the stream's: one report in ten.
                let quiet = VRPlay.shared.keepsRadioQuiet
                seconds += 1
                if quiet && seconds % 10 != 0 { continue }
                TestLog.send("LIBRARY\nControllers: \(pad.directPads) read directly, \(pad.systemPads) through the system"
                             + ", navigation \(quiet ? "off for a VR game" : padEnabled ? "on" : "paused")\(selectedID == nil ? "" : ", a game is selected")"
                             + "\nBluetooth: \(ControllerProbe.shared.radioNote)\(pad.isScanning ? " (the library asked for this scan)" : "")",
                             toHostAt: host.activeAddress ?? host.address)
            }
        }
        // Not while a VR game is started or played either: this window is closed for it, but what
        // it runs goes on, and the reader keeps asking for a Bluetooth scan when it finds nothing.
        .onChange(of: padEnabled && !VRPlay.shared.keepsRadioQuiet) { _, enabled in
            if enabled { pad.start() } else { pad.stop() }
        }
        .alert("Install \(toInstall?.name ?? "this game")?", isPresented: Binding(get: { toInstall != nil }, set: { if !$0 { toInstall = nil } }),
               presenting: toInstall) { game in
            Button("Install on \(host.name)") { requestInstall(game) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            let way = store.installWay(for: host)
            if way.quiet {
                // The PC begins the download itself: where it goes, and that Steam restarts for it.
                Text("It downloads on \(host.name) in the background"
                     + (way.drive.isEmpty ? "." : ", to drive \(way.drive.uppercased()) (\(ByteCountFormatter.string(fromByteCount: way.free, countStyle: .file)) free).")
                     + " Steam restarts there to begin.")
            } else {
                Text("Steam will ask on \(host.name)'s own screen where to put it. Nothing downloads until that is answered there.")
            }
        }
        .alert("Install", isPresented: Binding(get: { installNote != nil }, set: { if !$0 { installNote = nil } })) {
            if let desktop = store.library(for: host, everything: true).first(where: { $0.title.caseInsensitiveCompare("Desktop") == .orderedSame }) {
                Button("Show the PC's screen") { launch(desktop) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(installNote ?? "")
        }
        .alert("\(vrOnly?.title ?? "This game") only runs in VR", isPresented: Binding(get: { vrOnly != nil }, set: { if !$0 { vrOnly = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("VR games need an Apple Vision Pro with visionOS 26.4 or later. This one has no screen mode, so starting it here would only show \(host.name)'s desktop.")
        }
        .alert("Play \(vrChoice?.title ?? "this game") in VR?",
               isPresented: Binding(get: { vrChoice != nil }, set: { if !$0 { vrChoice = nil } }),
               presenting: vrChoice) { item in
            Button("In VR") { playInVR(item) }
            Button("On a screen") { stream(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It plays in a headset and on a screen. If the screen shows only \(host.name)'s desktop, it needs VR.")
        }
        // A controller's Y on a game: the same options a long pinch on its cover gives.
        .confirmationDialog(optionsTitle, isPresented: Binding(get: { optionsFor != nil }, set: { if !$0 { optionsFor = nil } }),
                            titleVisibility: .visible, presenting: optionsFor) { entry in
            switch entry {
            case .installed(let item):
                GameMenu(item: item, play: launch, hide: hide, quit: quit, show: store.isHidden(item, on: host) ? { show(.installed($0)) } : nil)
            case .owned(let game):
                // (One that is on its way has nothing to offer until it is here.)
                if store.installState(of: game, on: host) == nil {
                    OwnedGameMenu(game: game, install: { toInstall = $0 }, hide: hide,
                                  show: store.hiddenState(on: host).hides(game) ? { show(.owned($0)) } : nil)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn't play in VR", isPresented: Binding(get: { vrFailure != nil }, set: { if !$0 { vrFailure = nil } })) {
            Button("OK", role: .cancel) { vrFailure = nil }
        } message: {
            Text(vrFailure ?? "")
        }
        // Also when the library comes back after VR ended badly while it was closed.
        .onChange(of: VRPlay.shared.phase, initial: true) { _, now in
            if case .failed(let words) = now {
                vrFailure = words
                VRPlay.shared.clearFailure()
            }
        }
        // A game ended from its panel to be started again (a choice SteamVR only takes when it
        // starts): started from here, where there is what opening the VR space takes. The
        // library is brought back when VR closes, so it is here for it.
        .onChange(of: VRPlay.shared.restartWanted, initial: true) { _, wanted in
            guard wanted, let again = VRPlay.shared.takeRestart() else { return }
            VRPlay.shared.start(steamID: again.steamID, title: again.title, on: again.host,
                                open: openImmersiveSpace, dismiss: dismissImmersiveSpace)
        }
        .environment(\.playInVR, playInVR)
        .environment(\.openVRSettings, { item in item.vrGame.map { vrSettings = .game($0) } })
        // A game hidden a moment ago: said at the foot of the window for a few seconds, with the way back.
        .overlay(alignment: .bottom) {
            if let hidden = justHidden {
                HStack(spacing: 14) {
                    Label("\(hidden.name) is hidden", systemImage: "eye.slash")
                        .lineLimit(1)
                    Button("Undo") { show(hidden) }
                }
                .padding(.leading, 22)
                .padding(.trailing, 10)
                .padding(.vertical, 10)
                .frame(maxWidth: 560)
                .fixedSize()
                .glassBackgroundEffect(in: .capsule)
                .padding(.bottom, 28)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: hidden.id) {
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled { withAnimation(.snappy) { justHidden = nil } }
                }
            }
        }
        .animation(.snappy, value: justHidden?.id)
        #if DEBUG
        // `-pythia.debug.gizmo3D ...`: the gizmo of a hand, here, to look at it without hands.
        .overlay {
            if let spec = UserDefaults.standard.string(forKey: "pythia.debug.gizmo3D") {
                VRGizmoDebugView(spec: spec)
            }
        }
        // `-pythia.debug.hud glance|open|hold`: Pythia's parts from VR, here, to look at them without VR.
        // (`-pythia.debug.hudPlace left` stands it at the left of the window's foot. A test's pinch
        // in the middle of the foot goes to nothing, whatever is there, a button of the system's
        // too; over the row of games likewise.)
        .overlay(alignment: UserDefaults.standard.string(forKey: "pythia.debug.hudPlace") == "left" ? .bottomLeading : .bottom) {
            if UserDefaults.standard.string(forKey: "pythia.debug.hud") != nil {
                Group {
                    if VRHud.shared.isOpen {
                        VRHudPanel(leave: {})
                    } else {
                        VRHudGlance(shown: true)
                    }
                }
                .padding(.bottom, 24)
                .padding(.leading, UserDefaults.standard.string(forKey: "pythia.debug.hudPlace") == "left" ? 40 : 0)
            }
        }
        #endif
        .alert("Couldn't start the game", isPresented: errorBinding) {
            Button("OK", role: .cancel) { launchError = nil }
        } message: {
            Text(launchError ?? "")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 12) {
            if store.refreshingHosts.contains(host.uuid) || host.state == .unknown {
                ProgressView()
                Text("Loading your games")
            } else if store.wakingHosts.contains(host.uuid) {
                ProgressView()
                Text("Waking \(host.name)")
            } else if host.state == .offline {
                Image(systemName: "powersleep").font(.largeTitle)
                Text("\(host.name) is offline")
                if store.canWake(host) {
                    Button("Wake") { store.wake(host) }
                }
                Button("Try again") { Task { await reload() } }
            } else {
                Image(systemName: "gamecontroller").font(.largeTitle)
                Text("No games found on \(host.name)")
                // Why, when the PC can say: no Steam there, nobody signed in, Pythia Host missing.
                if let toDo = store.setup(for: host).toDo, toDo != .addSteamKey {
                    Text(toDo.howTo(on: host.name))
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                }
                Button("Refresh") { Task { await reload() } }
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reload() async {
        await store.update(host)
        await store.refreshHostPolicy(for: host)
        applyDebugHostPolicy()
        await store.refreshApps(for: host)
        await store.refreshNotInstalled(for: host)
    }

    /// `-pythia.debug.installFirstOwned YES` asks the PC to install the first game of the
    /// not-installed row once the library has loaded, and logs the answer: nothing in the
    /// simulator can press the button that does it.
    private func runDebugInstall() async {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "pythia.debug.installFirstOwned"),
              let game = store.notInstalledByHost[host.uuid]?.first else { return }
        let asked = await store.requestInstall(game, on: host)
        NSLog("[Pythia debug] asked the PC to install %@ (%d): %@", game.name, game.id, asked ? "taken" : "refused")
        #endif
    }

    private func requestInstall(_ game: HostStore.OwnedGame) {
        Task {
            let asked = await store.requestInstall(game, on: host)
            if !asked {
                installNote = "\(host.name) did not take the request. It needs Pythia Host running on the PC, with its icon by the clock, and this device needs the Launch Apps permission."
            } else if !store.installWay(for: host).quiet {
                installNote = "\(host.name) has been asked to install \(game.name). Steam is waiting on the PC's screen for you to confirm it."
            }
            // (A PC that begins the download itself needs no note: the game's cover shows how far it has got.)
            await store.refreshNotInstalled(for: host)
        }
    }

    /// `-pythia.debug.deskMonitor on|off` and `-pythia.debug.deskAudio on|off`
    /// set the policy at library load, for unattended simulator runs.
    private func applyDebugHostPolicy() {
        #if DEBUG
        let defaults = UserDefaults.standard
        let monitor = defaults.string(forKey: "pythia.debug.deskMonitor").map { $0 == "on" }
        let audio = defaults.string(forKey: "pythia.debug.deskAudio").map { $0 == "on" }
        guard monitor != nil || audio != nil, !DebugFlags.didSetHostPolicy else { return }
        DebugFlags.didSetHostPolicy = true
        Task {
            await store.setHostPolicy(for: host, deskMonitorOn: monitor, deskAudioOn: audio)
            NSLog("[Pythia debug] host policy now %@", String(describing: store.hostPolicies[host.uuid]))
        }
        #endif
    }

    /// `-pythia.debug.search <text>` starts with a search typed in, since
    /// nothing can type in the simulator from a script.
    private func applyDebugLibraryOptions() {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: "pythia.debug.search") { search = text }
        #endif
    }

    /// Goes to the whole library, or back to the row of the games played last. A controller's
    /// place goes along: to the grid's first game, or back onto the tile that led there.
    private func open(grid: Bool) {
        withAnimation(.snappy) { showsAll = grid }
        guard selectedID != nil else { return }
        selectedID = grid ? store.library(for: host, filter: currentFilter).first?.id : GameRowLayout.allGamesID
    }

    /// The filter in use: the one chosen, if this PC still has games under it.
    private var currentFilter: LibraryFilter {
        let filters = store.libraryFilters(for: host)
        return LibraryFilter(rawValue: filterRaw).flatMap { wanted in filters.contains { $0.filter == wanted } ? wanted : nil } ?? .all
    }

    /// A controller's move. In the row: left and right along it and onto the tile that leads to
    /// all games, the bottom face button to play or to open. In the grid: left, right, up and
    /// down among the covers, the shoulder buttons through the filters, and the button beside
    /// the bottom one back to the row. The first press of anything only shows where the
    /// controller is, on the first game.
    private func move(with move: LibraryPad.Move) {
        guard search.trimmingCharacters(in: .whitespaces).isEmpty, launchError == nil,
              toInstall == nil, installNote == nil, vrOnly == nil, vrChoice == nil, optionsFor == nil, vrSettings == nil else { return }
        let games = store.library(for: host, sort: .recent)
        guard !games.isEmpty else { return }

        if showsAll {
            let filters = store.libraryFilters(for: host).map(\.filter)
            let filter = currentFilter
            // The shoulder buttons step through the filters. A selection follows to the first game.
            if move == .previousTab || move == .nextTab {
                guard let at = filters.firstIndex(of: filter) else { return }
                let next = filters[min(max(at + (move == .nextTab ? 1 : -1), 0), filters.count - 1)]
                guard next != filter else { return }
                filterRaw = next.rawValue
                if selectedID != nil { selectedID = store.library(for: host, filter: next).first?.id }
                return
            }
            if move == .back {
                open(grid: false)
                return
            }
            let entries = store.library(for: host, filter: filter)
            guard !entries.isEmpty else { return }
            guard let index = entries.firstIndex(where: { $0.id == selectedID }) else {
                selectedID = entries[0].id
                return
            }
            let columns = max(across, 1)
            switch move {
            case .left: selectedID = entries[max(index - 1, 0)].id
            case .right: selectedID = entries[min(index + 1, entries.count - 1)].id
            case .up: if index - columns >= 0 { selectedID = entries[index - columns].id }
            // Down from above a short last row goes to that row's last game.
            case .down: if index / columns < (entries.count - 1) / columns { selectedID = entries[min(index + columns, entries.count - 1)].id }
            case .select:
                switch entries[index] {
                case .installed(let item): if filter == .hidden { show(entries[index]) } else { launch(item) }
                case .owned(let game):
                    if filter == .hidden { show(entries[index]) } else if store.installState(of: game, on: host) == nil { toInstall = game }
                }
            case .options: optionsFor = entries[index]
            case .previousTab, .nextTab, .back: break
            }
            return
        }

        // The row: its games, then the tile that leads to all of them.
        let ids = games.prefix(GameRowLayout.shown).map(\.id) + [GameRowLayout.allGamesID]
        guard let index = ids.firstIndex(where: { $0 == selectedID }) else {
            selectedID = ids[0]
            return
        }
        switch move {
        case .left: selectedID = ids[max(index - 1, 0)]
        case .right: selectedID = ids[min(index + 1, ids.count - 1)]
        case .up, .down, .previousTab, .nextTab, .back: break
        case .options: if ids[index] != GameRowLayout.allGamesID { optionsFor = .installed(games[index]) }
        case .select:
            if ids[index] == GameRowLayout.allGamesID {
                open(grid: true)
            } else {
                launch(games[index])
            }
        }
    }

    /// What the options are of, for the list's heading.
    private var optionsTitle: String {
        switch optionsFor {
        case .installed(let item): return item.title
        case .owned(let game): return game.name
        case nil: return ""
        }
    }

    /// `-pythia.debug.libraryGrid YES` opens the library on the grid of all games, for pictures
    /// from the simulator (`-pythia.library.filter vr` and the like choose its filter).
    private static var startsOnGrid: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "pythia.debug.libraryGrid")
        #else
        return false
        #endif
    }

    private func launch(_ item: LibraryItem) {
        guard !store.isStreaming else { return }
        #if DEBUG
        // A scripted controller (`-pythia.debug.padMoves`) never starts a real game. On
        // a test run once lost its other switches on the way (zsh does not split a
        // variable into words), so the script's "select" landed on a real library
        // and played a game on a real PC. With a script, only the made-up stream is started.
        if UserDefaults.standard.string(forKey: "pythia.debug.padMoves") != nil,
           !UserDefaults.standard.bool(forKey: "pythia.debug.fakeStream") {
            NSLog("[Pythia debug] a scripted controller does not start a real game: %@ (add -pythia.debug.fakeStream YES)", item.title)
            return
        }
        #endif
        // One kind of stream at a time: a game on a screen is not started into a VR session.
        if VRTest.sessionIsActive {
            launchError = VRPlay.shared.isBusy
                ? "\(VRPlay.shared.title) is open in VR. End it first."
                : "A VR test is connected. End it first: Stream quality, VR, Connect by address."
            return
        }
        // A game that only runs in a headset is played in VR. One that is already running on the
        // PC's screen can still be gone to there, to see what it is doing or to quit it.
        if item.vr == .only, !item.isRunning {
            playInVR(item)
            return
        }
        // A game that plays both ways is asked about every time. It used to start on a screen, with
        // VR in its menu: but Steam starts some of them in VR whatever is wanted, and then SteamVR
        // comes up on the PC for a headset that is not there and the screen has nothing of the game
        // (seen with DeoVR).
        if item.vr == .supported, !item.isRunning, VRTest.isOn {
            vrChoice = item
            return
        }
        stream(item)
    }

    /// Starts a game on a screen.
    private func stream(_ item: LibraryItem) {
        guard !store.isStreaming, !VRTest.sessionIsActive else { return }
        #if DEBUG
        // A game of the stand-in library has no PC behind it: with `fakeStream` its window comes
        // up all the same (as on the iPhone), for pictures of it.
        if item.app == nil, !StreamScreen.connects {
            let config = StreamConfiguration()
            let settings = StreamSettings.current
            config.width = Int32(settings.width)
            config.height = Int32(settings.height)
            config.frameRate = Int32(settings.frameRate)
            config.bitRate = Int32(settings.bitrateKbps)
            config.appName = item.title
            openWindow(id: SceneID.stream, value: store.beginSampleSession(config, name: item.title, art: item.cover))
            return
        }
        #endif
        guard let app = item.app else { return }
        guard let config = store.streamConfiguration(for: app) else {
            launchError = "This PC isn't reachable right now."
            return
        }
        // Asked again right before every launch: it is how the PC knows this
        // device carries its own desk controls, even after the PC restarted.
        Task { await store.refreshHostPolicy(for: host) }
        let sessionID = store.beginSession(config, app: app)
        openWindow(id: SceneID.stream, value: sessionID)
        // The stream window closes the library once it is on screen, and
        // brings it back when the session ends.
    }

    /// Starts a VR game in VR: the PC gets SteamVR ready, the headset connects, the game starts.
    private func playInVR(_ item: LibraryItem) {
        guard !store.isStreaming, !VRTest.sessionIsActive else { return }
        #if !DEBUG
        // A device that cannot show VR says so. (Test builds go on, to try the PC's half.)
        guard VRTest.isOn else {
            vrOnly = item
            return
        }
        #endif
        guard let app = item.app, let steamID = store.steamID(of: app) else { return }
        Task {
            // The headset shows one surrounding at a time: the place goes before the game comes.
            await PlacePlayer.shared.leave(using: dismissImmersiveSpace)
            VRPlay.shared.start(steamID: steamID, title: item.title, on: host,
                                open: openImmersiveSpace, dismiss: dismissImmersiveSpace)
        }
    }

    /// Opens SteamVR by itself: the PC gets SteamVR ready, the headset connects, and nothing is
    /// started into it. Asked for by SteamVR's own number in a game's place.
    private func openSteamVR() {
        guard !store.isStreaming, !VRTest.sessionIsActive else { return }
        Task {
            // The headset shows one surrounding at a time: the place goes before SteamVR comes.
            await PlacePlayer.shared.leave(using: dismissImmersiveSpace)
            VRPlay.shared.start(steamID: HostStore.steamVRItself, title: "SteamVR", on: host,
                                open: openImmersiveSpace, dismiss: dismissImmersiveSpace)
        }
    }

    private func hide(_ item: LibraryItem) {
        store.hide(item, on: host)
        justHidden = .installed(item)
    }

    private func hide(_ game: HostStore.OwnedGame) {
        store.hide(game, on: host)
        justHidden = .owned(game)
    }

    /// Puts a hidden game back in the library.
    private func show(_ entry: LibraryEntry) {
        switch entry {
        case .installed(let item): store.unhide(item, on: host)
        case .owned(let game): store.unhide(game, on: host)
        }
        if justHidden?.id == entry.id { justHidden = nil }
    }

    private func quit(_ item: LibraryItem) {
        Task { await store.quitRunningApp(on: host) }
    }

    /// `-pythia.debug.launchApp <name>` starts that app once the list has
    /// loaded, for simulator runs where nothing can tap a cover.
    private func runDebugLaunch() {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "pythia.debug.hide"), !DebugFlags.didHide,
           let item = store.library(for: host, everything: true).first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
            DebugFlags.didHide = true
            hide(item)
        }
        // Never onto a screen, whatever the PC says the game is: for trying the PC's half of VR.
        if let name = UserDefaults.standard.string(forKey: "pythia.debug.playVR"), !DebugFlags.didAutoLaunch,
           let item = store.library(for: host, everything: true).first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
            DebugFlags.didAutoLaunch = true
            NSLog("[Pythia debug] playing %@ in VR", item.title)
            playInVR(item)
            return
        }
        guard let name = UserDefaults.standard.string(forKey: "pythia.debug.launchApp"),
              !DebugFlags.didAutoLaunch,
              let item = store.library(for: host, everything: true).first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) else {
            return
        }
        DebugFlags.didAutoLaunch = true
        NSLog("[Pythia debug] launching %@", item.title)
        launch(item)
        #endif
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { launchError != nil }, set: { if !$0 { launchError = nil } })
    }
}

// MARK: - Layouts

/// The actions every cover offers from its menu.
extension EnvironmentValues {
    /// Starts a game in VR. Set by the library; nil where VR games cannot be started from.
    @Entry var playInVR: ((LibraryItem) -> Void)? = nil
}

/// A game's options. One list, reached three ways: a long pinch on the game's cover, the small
/// button at the cover's corner (TileOptionsButton), and a controller's Y on the game it is
/// on. An option added here is in all three.
struct GameMenu: View {
    let item: LibraryItem
    let play: (LibraryItem) -> Void
    let hide: (LibraryItem) -> Void
    let quit: (LibraryItem) -> Void
    /// Set for a game that is hidden: puts it back, and takes the place of hiding it.
    var show: ((LibraryItem) -> Void)? = nil
    @Environment(\.playInVR) private var playInVR
    @Environment(\.openVRSettings) private var openVRSettings

    var body: some View {
        Button(item.isRunning ? "Resume" : "Play", systemImage: "play.fill") { play(item) }
        // A game that plays both ways is asked about when chosen; this goes straight to VR.
        if item.vr == .supported, !item.isRunning, VRTest.isOn, let playInVR {
            Button("Play in VR", systemImage: "visionpro") { playInVR(item) }
        }
        if item.vrGame != nil, VRTest.isOn, let openVRSettings {
            Button("VR Settings", systemImage: "slider.horizontal.3") { openVRSettings(item) }
        }
        if item.isRunning {
            Button("Quit Game", systemImage: "xmark.circle", role: .destructive) { quit(item) }
        }
        if let show {
            Button("Show in Library", systemImage: "eye") { show(item) }
        } else {
            Button("Hide from Library", systemImage: "eye.slash") { hide(item) }
        }
    }
}

/// The options of a game that is not installed. The same three ways lead to it.
struct OwnedGameMenu: View {
    let game: HostStore.OwnedGame
    let install: (HostStore.OwnedGame) -> Void
    var hide: ((HostStore.OwnedGame) -> Void)? = nil
    /// Set for a game that is hidden: puts it back, and takes the place of hiding it.
    var show: ((HostStore.OwnedGame) -> Void)? = nil

    var body: some View {
        Button("Install", systemImage: "arrow.down.circle") { install(game) }
        if let show {
            Button("Show in Library", systemImage: "eye") { show(game) }
        } else if let hide {
            Button("Hide from Library", systemImage: "eye.slash") { hide(game) }
        }
    }
}

/// The way to a game's options without holding a pinch: a small button at the cover's corner,
/// there only while the cover (or the button) is looked at. It shares the cover's hover group,
/// which is what tells it the cover is being looked at.
struct TileOptionsButton<Items: View>: View {
    let group: HoverEffectGroup
    /// On show without being looked at: a test's stand-in for the eyes.
    var shown = false
    @ViewBuilder let items: Items

    var body: some View {
        let shown = shown
        Menu {
            items
        } label: {
            Image(systemName: "ellipsis")
                .font(.footnote.weight(.heavy))
                .frame(width: 36, height: 36)
                .background(.black.opacity(0.62), in: Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1) }
                .contentShape(.hoverEffect, Circle())
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .hoverEffect(in: group) { effect, active, _ in
            effect.opacity(active || shown ? 1 : 0)
        }
        .accessibilityLabel("Options")
        .help("Options. A long pinch on the cover opens the same.")
    }
}

// MARK: - Pieces

/// Shown when the PC has paired with this device but not let it start games.
private struct PermissionBanner: View {
    let hostName: String
    let recheck: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "lock")
                .font(.title2)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(hostName) hasn't allowed this device to start games")
                    .font(.headline)
                Text("On the PC, click the Pythia Host icon by the clock and choose Open the web console. Go to PIN, then Device Management, and turn on Launch Apps and the Input permissions for this device.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Check again", action: recheck)
        }
        .padding(18)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .padding(.horizontal, 40)
        .padding(.bottom, 16)
    }
}

#if DEBUG
enum DebugFlags {
    static var didAutoLaunch = false
    static var didSetHostPolicy = false
    static var didHide = false
}
#endif
