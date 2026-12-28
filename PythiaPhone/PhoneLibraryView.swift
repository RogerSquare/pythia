//
//  PhoneLibraryView.swift
//  Pythia for iPhone and the Duo
//
//  The library on a phone, in the two ways a phone is held.
//
//  On its side (and the Duo open and on its side) it is the Vision Pro app's library, which is
//  the Steam Deck's home: one row of the games played last, the first of them wide, ending in a
//  tile that leads to all of them; behind that tile the whole library as a grid, with the kinds
//  of game in a line over it. Behind the row is the art of the game in focus, dim. The phone is
//  then a console in two hands, a controller either side, and the controller works all of it:
//  left and right along the row, the lower face button to play or to open, the top one for what
//  else can be done with a game, the shoulders through the kinds, the button beside the lower
//  one back from the grid. Everything a controller can reach is drawn by Pythia: iOS gives a
//  controller no way into its own alerts and menus.
//
//  Upright it is a grid of covers under a search field, for a thumb. A controller moves through
//  that too.
//
//  The tabs are the system's own in both: on the Duo iOS puts them in its side column, which
//  is where that phone's controls belong.
//
//  Sideways, the games are a row, so that they can be gone through with a controller. It moves
//  only sideways, holds a set number of games and ends in a way into the grid of them all, has
//  the focused game's art behind it, and leaves its controls to the Duo's side column: the
//  Vision Pro app's library, on a phone.
//

import GameController
import SwiftUI

struct PhoneLibraryView: View {
    @Environment(HostStore.self) private var store
    let host: TemporaryHost
    /// False while the library is not what is on show (another tab, a game, the app in the
    /// background): a controller then moves nothing here, and its reader is let go.
    var padEnabled = true
    let play: (LibraryItem) -> Void

    /// Games in the row before the tile that leads to the rest: the Vision Pro app's number.
    private static let inRow = 10
    /// What a controller is on when it is on that tile.
    private static let allGamesID = "all-games"
    /// Between the row's tiles. A tile in focus grows into half of it and no further.
    private static let rowSpacing: CGFloat = 16
    /// What a controller is on when it is on one of the two buttons over the row.
    private static let desktopID = "top-desktop"
    private static let bigPictureID = "top-big-picture"
    /// The room those buttons take at the top of the row's page: their height and the gap over them.
    private static let topStrip: CGFloat = PhoneTopButton.height + 12

    @AppStorage("pythia.library.filter") private var filterRaw = LibraryFilter.all.rawValue
    @State private var search = ""
    /// The game a controller is on. On its side the library always has one; upright, from the
    /// first move of a controller.
    @State private var selectedID: String?
    @State private var pad = LibraryPad()
    /// The game whose options are up, and which of them a controller is on.
    @State private var optionsFor: LibraryEntry?
    @State private var optionIndex = 0
    @State private var note: String?
    /// On its side: the whole library is on show, as a grid, and not the row of the games played last.
    @State private var showsAll = PhoneLibraryView.startsOnGrid
    /// As last laid out: on its side or upright, and how many covers across the grid is.
    @State private var isSideways = false
    @State private var across = 3
    @State private var controllerConnected = false
    /// What the controller was on in the row before it went up to the buttons over it: where
    /// down takes it back to, and whose art stays behind the row meanwhile.
    @State private var rowFocusID: String?

    var body: some View {
        let filters = offeredFilters
        let filter = currentFilter(among: filters)
        let entries = shown(of: store.library(for: host, filter: filter))
        let recent = recentGames
        let top = topButtons
        GeometryReader { area in
            let sideways = Self.onItsSide(area)
            // The Duo's status column, when the phone is on its side and has one.
            let column = sideways ? PhoneSideColumn(area.safeAreaInsets) : nil
            Group {
                if !sideways {
                    uprightGrid(entries, top: top, width: area.size.width)
                } else if showsAll {
                    sidewaysGrid(entries, filters: filters, filter: filter, size: area.size, column: column)
                        .environment(\.colorScheme, .dark)
                } else {
                    recentRow(recent, total: filters.first { $0.filter == .all }?.count ?? recent.count, top: top,
                              size: area.size, insets: area.safeAreaInsets)
                        .environment(\.colorScheme, .dark)
                }
            }
            // On its side the page is the library alone: no bar across the top, and with it no
            // name over the games. The tabs stay, where the system puts them: along the foot of
            // a phone, in the side column of a Duo.
            .toolbar(sideways ? .hidden : .automatic, for: .navigationBar)
            // On the Duo the grid's controls stand in the status column, not across the top:
            // the way back to the row and the kinds of game, each a round button.
            .overlay {
                if showsAll, let column {
                    PhoneSideRail(column: column, filters: filters, filter: filter,
                                  choose: { filterRaw = $0.rawValue }, back: { open(grid: false) })
                        .environment(\.colorScheme, .dark)
                }
            }
            .toolbarColorScheme(sideways ? .dark : nil, for: .tabBar)
            .onChange(of: sideways, initial: true) { isSideways = sideways }
        }
        .background {
            if isSideways {
                // Dark, with the art of the game in focus behind the row: the Deck's backdrop.
                // Behind the grid it is only dark: a cover there has no banner to show.
                let focus = showsAll ? nil : (recent.first { $0.id == selectedID } ?? recent.first { $0.id == rowFocusID } ?? recent.first)
                PhoneBackdrop(art: focus.flatMap(backdropArt), key: focus?.id ?? "none")
            }
        }
        .navigationTitle("Games")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $search, prompt: "Search games")
        .toolbar {
            if filters.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Show", selection: $filterRaw) {
                            ForEach(filters, id: \.filter) { entry in
                                Text("\(entry.filter.label) (\(entry.count))").tag(entry.filter.rawValue)
                            }
                        }
                    } label: {
                        Label(filter.label, systemImage: filter == .all ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    }
                }
            }
        }
        .overlay {
            if let entry = optionsFor {
                PhoneOptionsPanel(title: entry.name, footnote: footnote(for: entry), options: options(for: entry),
                                  index: optionIndex, close: { optionsFor = nil })
            }
        }
        .task(id: host.uuid) {
            await reload()
            // As the headset's library does: games installed or removed on the PC show up within
            // a minute, and one on its way there shows how far it has got every two seconds
            // (every eight under a game: the answer comes over the Wi-Fi the picture is on).
            var ticks = 0
            var wasInstalling = false
            while (try? await Task.sleep(for: .seconds(2))) != nil {
                ticks += 1
                let arriving = store.isInstalling(on: host)
                let now = arriving && (!store.isStreaming || ticks % 4 == 0)
                if ticks % 30 == 0 || (wasInstalling && !arriving) { await store.refreshApps(for: host) }
                if ticks % 30 == 0 || now || (wasInstalling && !arriving) { await store.refreshNotInstalled(for: host) }
                wasInstalling = arriving
            }
        }
        // On its side there is always something the controller is on: the first game of the row
        // or of the grid, until it is moved.
        .onChange(of: "\(isSideways) \(showsAll) \(recent.first?.id ?? "") \(entries.first?.id ?? "") \(entries.count)", initial: true) {
            guard isSideways else { return }
            if showsAll {
                if !entries.contains(where: { $0.id == selectedID }) { selectedID = entries.first?.id }
            } else if selectedID != Self.allGamesID, !recent.contains(where: { $0.id == selectedID }),
                      !top.contains(where: { $0.id == selectedID }) {
                selectedID = recent.first?.id ?? Self.allGamesID
            }
        }
        // What a move of the controller does is handed to the pad afresh whenever what it
        // goes by has changed. Handed over once, when the page first appeared, the pad kept
        // that moment's copy of this page: one that first appeared before the app was in front
        // went on believing the controller was off, and every move after it did nothing until
        // the page was built again (seen as scripted moves that moved nothing, 2026-12-27).
        .onChange(of: "\(padEnabled) \(host.uuid)", initial: true) {
            pad.onMove = { move(with: $0) }
        }
        #if DEBUG
        .onChange(of: selectedID) { old, new in
            NSLog("[Pythia debug] the controller is on %@ (was on %@)", new ?? "nothing", old ?? "nothing")
        }
        #endif
        .onChange(of: padEnabled, initial: true) { _, enabled in
            if enabled { pad.start() } else { pad.stop() }
        }
        // The games not installed, as soon as the PC has said which they are and whenever the
        // list changes: their covers are taken from the phone's own files, and the ones not
        // yet kept are fetched in the background, before the grid is ever opened.
        .task(id: "\(host.uuid) \(store.notInstalled(for: host).count)") {
            OwnedCovers.shared.prepare(store.notInstalled(for: host).map(\.id))
        }
        .onDisappear { pad.stop() }
        .task {
            // Whether there is a controller to give hints to, looked at now and then.
            while !Task.isCancelled {
                controllerConnected = pad.directPads + pad.systemPads > 0 || Self.showsHints
                guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            }
        }
        .alert("Pythia", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
            Button("OK") { note = nil }
        } message: {
            Text(note ?? "")
        }
    }

    /// Whether the page is laid out on its side: by the whole of the screen it is laid out in,
    /// the parts under the system's bars included, and never by what the bars leave of it.
    ///
    /// It went by what the bars leave until 2026-12-27, and on its side the page hides the bar
    /// across the top. On a screen only a little taller than wide the two then contradict each
    /// other: with the bar, what is left is wider than tall, so the page is on its side and
    /// hides the bar; without the bar it is taller than wide, so the page is upright and
    /// shows the bar; and so on without end, inside one layout. iOS lays an app out for its
    /// other screen sizes while it puts it away, and ends an app that takes ten seconds over
    /// it: on the open Duo that was every time the app was left ("scene-update watchdog";
    /// each of five leaves from the open screen ended that way, none of six from the cover
    /// screen). The whole screen does not change with the bar, so nothing here can go round.
    private static func onItsSide(_ area: GeometryProxy) -> Bool {
        let insets = area.safeAreaInsets
        var sideways = area.size.width + insets.leading + insets.trailing > area.size.height + insets.top + insets.bottom
        #if DEBUG
        // For showing what the rule as it was did, on a simulator whose screens are none of
        // them in the trap. `-pythia.debug.lessTall 200`: the page reckons with a screen that
        // much less tall than it is. `-pythia.debug.oldSideways YES`: by the rule as it was.
        let less = CGFloat(UserDefaults.standard.double(forKey: "pythia.debug.lessTall"))
        sideways = area.size.width + insets.leading + insets.trailing > area.size.height + insets.top + insets.bottom - less
        if UserDefaults.standard.bool(forKey: "pythia.debug.oldSideways") { sideways = area.size.width > area.size.height - less }
        #endif
        // (And a note of the layout, for the hang watch and the test log.)
        let number = PythiaNoteLayout(Double(area.size.width), Double(area.size.height), Double(insets.top), Double(insets.bottom),
                                      Double(insets.leading), Double(insets.trailing), sideways ? 1 : 0)
        #if DEBUG
        if number > 0, number <= 60 || number % 1000 == 0 {
            NSLog("[Pythia debug] layout %lu: %.0f x %.0f, taken top %.0f bottom %.0f sides %.0f and %.0f: %@", number,
                  area.size.width, area.size.height, insets.top, insets.bottom, insets.leading, insets.trailing,
                  sideways ? "on its side" : "upright")
        }
        #endif
        return sideways
    }

    /// The PC's desktop and Steam's Big Picture mode. Neither is a game, so neither is in the
    /// row or the grid: each is a button of its own at the top, as in the Vision Pro app, when
    /// the PC has such an entry.
    private var topButtons: [PhoneTopEntry] {
        #if DEBUG
        // `-pythia.debug.noTopButtons YES`: the library as on a PC with neither entry, for pictures.
        if UserDefaults.standard.bool(forKey: "pythia.debug.noTopButtons") { return [] }
        #endif
        var list: [PhoneTopEntry] = []
        if let desktop = store.entry(named: ["Desktop"], on: host) {
            list.append(PhoneTopEntry(id: Self.desktopID, item: desktop, word: "Desktop", symbol: "display",
                                      about: "\(host.name)'s desktop"))
        }
        // Apollo calls its own entry "Steam Big Picture"; this PC's is named "Steam".
        if let bigPicture = store.entry(named: ["Steam Big Picture", "Big Picture", "Steam"], on: host) {
            list.append(PhoneTopEntry(id: Self.bigPictureID, item: bigPicture, word: "Big Picture", symbol: "gamecontroller",
                                      about: "Steam's Big Picture mode on \(host.name)"))
        }
        return list
    }

    /// The games of the row: the ones on the PC played last, without those that only run in a headset.
    private var recentGames: [LibraryItem] {
        Array(store.library(for: host, sort: .recent).filter { $0.vr != .only }.prefix(Self.inRow))
    }

    /// The art behind the row for a game: its banner, made dim and soft beforehand, or where the
    /// PC has none its cover far out of focus.
    private func backdropArt(_ item: LibraryItem) -> UIImage? {
        if let art = store.wideArt(for: item) { return art.backdrop }
        return item.cover.map { BakedArt.picture($0, for: .farBackdrop) }
    }

    /// From the row to the whole library, and back. The controller goes with it: onto the
    /// grid's first game, and back onto the tile it came through.
    private func open(grid: Bool) {
        withAnimation(.snappy(duration: 0.25)) { showsAll = grid }
        selectedID = grid ? shown(of: store.library(for: host, filter: currentFilter(among: offeredFilters))).first?.id : Self.allGamesID
    }

    // MARK: On its side: the row of the games played last

    private func recentRow(_ recent: [LibraryItem], total: Int, top: [PhoneTopEntry], size: CGSize, insets: EdgeInsets) -> some View {
        // As tall as leaves the wide tile about two fifths of the screen, so that three or four
        // covers stand beside it: sized from the height alone, the open Duo's row was the wide
        // tile, one cover and nothing else. And no taller
        // than the screen has room for, with the lines under it.
        // (With the buttons at the top, no taller than leaves them their strip as well. A game
        // on its way to the PC is said in that strip too, at its other end.)
        let arriving = store.arriving(on: host)
        let strip = top.isEmpty && arriving.isEmpty ? 0 : Self.topStrip
        let room = max(size.height - 58 - max(strip, 20) - 16, 110) / PhoneGameTile.chosenScale
        let height = min(room, max(size.width * 0.24, 140))
        let rowHeight = height * PhoneGameTile.chosenScale + 16
        let focus: LibraryItem? = recent.first { $0.id == selectedID }
        let topFocus: PhoneTopEntry? = top.first { $0.id == selectedID }
        // In the middle of the screen's height: the covers' own middle on the screen's, their
        // game's name under them. (At first a little above it, after the Deck, which on a Duo
        // looked too high.) The whole screen's middle, not that of
        // the part the system's insets leave: it is the glass the eye measures by. Higher only
        // where the name under the row would otherwise leave the page, and lower only where
        // the buttons at the top need the room.
        let screenHeight = size.height + insets.top + insets.bottom
        let above = min(max((screenHeight - rowHeight) / 2 - insets.top, strip > 0 ? strip + 4 : 0),
                        max(size.height - rowHeight - 58, 0))
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: above)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .center, spacing: Self.rowSpacing) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, item in
                            rowTile(item, wide: index == 0, height: height, chosen: item.id == selectedID)
                                .id(item.id)
                        }
                        PhoneAllGamesTile(count: total, height: height, chosen: selectedID == Self.allGamesID,
                                          showsButton: controllerConnected) { open(grid: true) }
                            .id(Self.allGamesID)
                    }
                    .padding(.horizontal, 30)
                    .frame(height: rowHeight)
                }
                .scrollIndicators(.hidden)
                // A tile in focus stands larger than its place in the row: let that show past
                // the row's own edge, not be cut by it.
                .scrollClipDisabled()
                // Sideways only: the row is exactly as tall as what is in it, so there is
                // nothing to pull up or down.
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .frame(height: rowHeight)
                .onChange(of: selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                }
            }

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedID == Self.allGamesID ? "All Games" : topFocus?.word ?? focus?.title ?? "")
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    Text(selectedID == Self.allGamesID ? (total == 1 ? "1 game" : "\(total) games")
                         : topFocus.map { $0.item.isRunning ? "\($0.about), running" : $0.about } ?? focus.map { stateWords(.installed($0)) } ?? "")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if controllerConnected {
                    if let topFocus {
                        PhoneButtonHint(letter: "A", words: topFocus.item.isRunning ? "Resume" : "Open")
                    } else if selectedID == Self.allGamesID {
                        PhoneButtonHint(letter: "A", words: "Open")
                    } else if let focus {
                        PhoneButtonHint(letter: "A", words: focus.isRunning ? "Resume" : "Play")
                        PhoneButtonHint(letter: "Y", words: "Options")
                    }
                }
            }
            .padding(.horizontal, 30)
            .frame(height: 58)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The PC's desktop and Big Picture mode, over the row at the far end: where the Vision
        // Pro app's bar has them.
        .overlay(alignment: .topTrailing) {
            if !top.isEmpty {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        ForEach(top) { entry in
                            PhoneTopButton(entry: entry, chosen: entry.id == selectedID) { play(entry.item) }
                        }
                    }
                }
                .padding(.trailing, 30)
                .padding(.top, 12)
            }
        }
        .overlay(alignment: .topLeading) {
            PhoneDownloadsLine(arriving: arriving)
                // (Never under the two buttons: they have the far end of the strip.)
                .frame(maxWidth: max(size.width - 60 - (top.isEmpty ? 0 : 300), 150), alignment: .leading)
                .padding(.leading, 30)
                .padding(.top, 12)
        }
    }

    /// One game of the row: the first wide, with the PC's banner for it; the others their covers.
    private func rowTile(_ item: LibraryItem, wide: Bool, height: CGFloat, chosen: Bool) -> some View {
        Button { selectedID = item.id; play(item) } label: {
            Group {
                if wide {
                    PhoneWideTile(item: item, art: store.wideArt(for: item), height: height, chosen: chosen,
                                  spacing: Self.rowSpacing)
                } else {
                    PhoneGameTile(title: item.title, cover: item.cover, steamID: nil, running: item.isRunning,
                                  dimmed: false, progress: nil, chosen: chosen, named: false)
                        .frame(width: height * 2 / 3, height: height)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu { menu(for: .installed(item)) }
    }

    // MARK: On its side: the whole library

    /// The Vision Pro app's grid, at a phone's size: the kinds of game in a line that stays put
    /// on a dark band, and under it covers of one width, as many across as fit at about 112
    /// points each. (At first they shared out whatever width there was, five across on the open
    /// Duo, each as large as a cover in the row: two rows of them filled the screen.)
    private func sidewaysGrid(_ entries: [LibraryEntry], filters: [(filter: LibraryFilter, count: Int)],
                              filter: LibraryFilter, size: CGSize, column: PhoneSideColumn?) -> some View {
        let margin: CGFloat = 30
        let spacing: CGFloat = 14
        let room = size.width - 2 * margin
        let count = max(4, Int((room + spacing) / (112 + spacing)))
        let width = (room - spacing * CGFloat(count - 1)) / CGFloat(count)
        let columns = Array(repeating: GridItem(.fixed(width), spacing: spacing, alignment: .top), count: count)
        return ScrollViewReader { proxy in
            ScrollView {
                // On the Duo the kinds are a button in the side column (PhoneSideRail), and
                // which of them is on show is said here, at the head of the grid: it goes up
                // with the grid, and nothing stays put across the top. (There was a strip, which
                // did not line up with the rest.)
                if column != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(filter.label)
                            .font(.title2.weight(.bold))
                        Text("\(filters.first { $0.filter == filter }?.count ?? entries.count)")
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        if controllerConnected {
                            if filters.count > 1 { PhoneShoulderHint(words: "Kinds") }
                            PhoneButtonHint(letter: "B", words: "Back")
                        }
                    }
                    .padding(.horizontal, margin)
                    .padding(.top, 16)
                    .padding(.bottom, 4)
                    .accessibilityElement(children: .combine)
                }
                if entries.isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: "gamecontroller", description: Text(emptyWords))
                        .padding(.top, 30)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        ForEach(entries) { entry in
                            tile(entry, chosen: entry.id == selectedID, named: true)
                                .id(entry.id)
                        }
                    }
                    .padding(.horizontal, margin)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    // Another kind starts at its first game.
                    .id(filter)
                }
            }
            .scrollIndicators(.hidden)
            // Where there is no side column (an iPhone on its side) the kinds stay put over
            // the grid, on a dark band: covers scrolling up go out of sight under it, and not
            // behind the buttons.
            .safeAreaInset(edge: .top, spacing: 0) {
                if column == nil {
                HStack(spacing: 10) {
                    Button { open(grid: false) } label: {
                        Image(systemName: "chevron.backward")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .floatingGlass(in: Circle())
                    .accessibilityLabel("Back to the games played last")
                    if filters.count > 1 {
                        PhoneFilterStrip(filters: filters, current: filter, showsShoulders: controllerConnected) { filterRaw = $0.rawValue }
                    }
                    Spacer(minLength: 8)
                    if controllerConnected {
                        PhoneButtonHint(letter: "B", words: "Back")
                    }
                }
                .padding(.horizontal, margin)
                .padding(.top, 6)
                .padding(.bottom, 8)
                .background {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.92), location: 0.8),
                                           .init(color: .black.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: [.top, .horizontal])
                }
                }
            }
            .onChange(of: selectedID) { _, id in
                guard let id else { return }
                withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .onChange(of: count, initial: true) { across = count }
    }

    // MARK: Upright: the grid

    private func uprightGrid(_ entries: [LibraryEntry], top: [PhoneTopEntry], width: CGFloat) -> some View {
        let count = max(3, Int((width - 32 + 12) / 122))
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
        return ScrollViewReader { proxy in
            ScrollView {
                // The PC's desktop and Big Picture mode, at the top of the page under its name.
                // (Not in the bar: on a phone they fit there, on the Duo's cover screen the bar
                // gave them the name's place and the page lost its name.)
                if !top.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(top) { entry in
                            PhoneTopButton(entry: entry, chosen: entry.id == selectedID, onGlass: false) { play(entry.item) }
                                .id(entry.id)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                }
                // A game on its way to the PC, on a line of its own: its cover may be far down the page.
                let arriving = store.arriving(on: host)
                if !arriving.isEmpty {
                    PhoneDownloadsLine(arriving: arriving, onGlass: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
                if entries.isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: "gamecontroller", description: Text(emptyWords))
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(entries) { entry in
                            tile(entry, chosen: entry.id == selectedID, named: true)
                                .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                }
            }
            // Pulled down, the upright grid asks the PC again. (Only here: on the row the same
            // would let a sideways drag pull the whole row down.)
            .refreshable { await reload() }
            .onChange(of: selectedID) { _, id in
                guard let id else { return }
                withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .onChange(of: count, initial: true) { across = count }
    }

    // MARK: A game

    @ViewBuilder
    private func tile(_ entry: LibraryEntry, chosen: Bool, named: Bool) -> some View {
        switch entry {
        case .installed(let item):
            Button { selectedID = entry.id; activate(entry) } label: {
                PhoneGameTile(title: item.title, cover: item.cover, steamID: nil, running: item.isRunning,
                              dimmed: false, progress: nil, chosen: chosen, named: named)
            }
            .buttonStyle(.plain)
            .contextMenu { menu(for: entry) }
        case .owned(let game):
            Button { selectedID = entry.id; activate(entry) } label: {
                PhoneGameTile(title: game.name, cover: nil, steamID: game.id, running: false,
                              dimmed: true, progress: store.installState(of: game, on: host), chosen: chosen, named: named)
            }
            .buttonStyle(.plain)
            .contextMenu { menu(for: entry) }
        }
    }

    /// A touch-and-hold on a cover: the same things the options panel has.
    @ViewBuilder
    private func menu(for entry: LibraryEntry) -> some View {
        ForEach(options(for: entry)) { option in
            Button(option.label, systemImage: option.symbol, role: option.destructive ? .destructive : nil, action: option.action)
        }
    }

    /// What choosing a game does: one on the PC is played; one that is not installed is asked
    /// about first, in the options panel.
    private func activate(_ entry: LibraryEntry) {
        switch entry {
        case .installed(let item):
            play(item)
        case .owned(let game):
            if store.installState(of: game, on: host) == nil { showOptions(for: entry) }
        }
    }

    private func showOptions(for entry: LibraryEntry) {
        optionIndex = 0
        optionsFor = entry
    }

    /// What can be done with a game, the first being what choosing it does.
    private func options(for entry: LibraryEntry) -> [PhoneOption] {
        switch entry {
        case .installed(let item):
            var list = [PhoneOption(label: item.isRunning ? "Resume" : "Play", symbol: "play.fill") { optionsFor = nil; play(item) }]
            if item.isRunning {
                list.append(PhoneOption(label: "Quit Game", symbol: "xmark.circle", destructive: true) {
                    optionsFor = nil
                    Task { _ = await store.quitRunningApp(on: host); await store.refreshApps(for: host) }
                })
            }
            list.append(PhoneOption(label: "Hide", symbol: "eye.slash") { optionsFor = nil; store.hide(item, on: host) })
            return list
        case .owned(let game):
            var list: [PhoneOption] = []
            if store.installState(of: game, on: host) == nil {
                list.append(PhoneOption(label: "Install on \(host.name)", symbol: "arrow.down.circle") { optionsFor = nil; requestInstall(game) })
            }
            list.append(PhoneOption(label: "Hide", symbol: "eye.slash") { optionsFor = nil; store.hide(game, on: host) })
            return list
        }
    }

    /// Under the options of a game that is not installed: where it would go.
    private func footnote(for entry: LibraryEntry) -> String? {
        guard case .owned(let game) = entry, store.installState(of: game, on: host) == nil else { return nil }
        let way = store.installWay(for: host)
        guard way.quiet else {
            return "Steam will ask on \(host.name)'s own screen where to put it. Nothing downloads until that is answered there."
        }
        // The PC begins the download itself: where it goes, and that Steam restarts for it.
        return "It downloads on \(host.name) in the background"
            + (way.drive.isEmpty ? "." : ", to drive \(way.drive.uppercased()) (\(ByteCountFormatter.string(fromByteCount: way.free, countStyle: .file)) free).")
            + " Steam restarts there to begin."
    }

    /// Under the chosen game's name in the row: how it stands.
    private func stateWords(_ entry: LibraryEntry) -> String {
        switch entry {
        case .installed(let item):
            if item.isRunning { return "Running on \(host.name)" }
            guard let played = item.lastPlayed else { return "On \(host.name)" }
            return "Played " + Self.ago.localizedString(for: played, relativeTo: Date())
        case .owned(let game):
            return store.installState(of: game, on: host)?.words ?? "Not installed"
        }
    }

    private func primaryWords(for entry: LibraryEntry) -> String {
        switch entry {
        case .installed(let item): return item.isRunning ? "Resume" : "Play"
        case .owned: return "Install"
        }
    }

    private static let ago: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    // MARK: The controller

    private func move(with move: LibraryPad.Move) {
        guard padEnabled, note == nil else { return }

        // The options panel has the controller while it is up.
        if let entry = optionsFor {
            let list = options(for: entry)
            switch move {
            case .up: optionIndex = max(optionIndex - 1, 0)
            case .down: optionIndex = min(optionIndex + 1, list.count - 1)
            case .select: if list.indices.contains(optionIndex) { list[optionIndex].action() }
            case .back, .options: optionsFor = nil
            case .left, .right, .previousTab, .nextTab: break
            }
            return
        }

        // On its side, the row: its games, then the tile that leads to all of them.
        if isSideways, !showsAll {
            let recent = recentGames
            let ids = recent.map(\.id) + [Self.allGamesID]
            // The two buttons over the row: along them, the lower face button to open one, and
            // down (or the button beside it) back to the game the controller came up from.
            let top = topButtons
            if let at = top.firstIndex(where: { $0.id == selectedID }) {
                switch move {
                case .left: selectedID = top[max(at - 1, 0)].id
                case .right: selectedID = top[min(at + 1, top.count - 1)].id
                case .down, .back: selectedID = ids.first { $0 == rowFocusID } ?? ids[0]
                case .select: play(top[at].item)
                case .up, .options, .previousTab, .nextTab: break
                }
                return
            }
            guard let index = ids.firstIndex(where: { $0 == selectedID }) else {
                selectedID = ids[0]
                return
            }
            switch move {
            case .left: selectedID = ids[max(index - 1, 0)]
            case .right: selectedID = ids[min(index + 1, ids.count - 1)]
            case .select:
                if ids[index] == Self.allGamesID { open(grid: true) } else { play(recent[index]) }
            case .options: if ids[index] != Self.allGamesID { showOptions(for: .installed(recent[index])) }
            // Up from the row are the buttons over it, when the PC has any to show.
            case .up:
                if let first = top.first {
                    rowFocusID = ids[index]
                    selectedID = first.id
                }
            case .down, .back, .previousTab, .nextTab: break
            }
            return
        }

        // A grid: the whole library on its side, or the library upright.
        let filters = offeredFilters
        let filter = currentFilter(among: filters)
        // The shoulder buttons step through the kinds of game. The grid starts again at its first.
        if move == .previousTab || move == .nextTab {
            let kinds = filters.map(\.filter)
            guard let at = kinds.firstIndex(of: filter) else { return }
            let next = kinds[min(max(at + (move == .nextTab ? 1 : -1), 0), kinds.count - 1)]
            guard next != filter else { return }
            filterRaw = next.rawValue
            selectedID = shown(of: store.library(for: host, filter: next)).first?.id
            return
        }
        // The button beside the lower one: out of where one is, as on the Deck.
        if move == .back {
            if isSideways { open(grid: false) }
            return
        }

        let entries = shown(of: store.library(for: host, filter: filter))
        // Upright, the two buttons over the grid, as over the row: along them, the lower face
        // button to open one, down back to the game the controller came up from.
        let top = isSideways ? [] : topButtons
        if let at = top.firstIndex(where: { $0.id == selectedID }) {
            switch move {
            case .left: selectedID = top[max(at - 1, 0)].id
            case .right: selectedID = top[min(at + 1, top.count - 1)].id
            case .down: selectedID = entries.first { $0.id == rowFocusID }?.id ?? entries.first?.id ?? selectedID
            case .select: play(top[at].item)
            case .up, .options, .back, .previousTab, .nextTab: break
            }
            return
        }
        guard !entries.isEmpty else { return }
        guard let index = entries.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = entries[0].id
            return
        }
        let columns = max(across, 1)
        switch move {
        case .left: selectedID = entries[max(index - 1, 0)].id
        case .right: selectedID = entries[min(index + 1, entries.count - 1)].id
        case .up:
            if index - columns >= 0 {
                selectedID = entries[index - columns].id
            } else if let first = top.first {
                rowFocusID = entries[index].id
                selectedID = first.id
            }
        // Down from above a short last row goes to that row's last game.
        case .down: if index / columns < (entries.count - 1) / columns { selectedID = entries[min(index + columns, entries.count - 1)].id }
        case .select: activate(entries[index])
        case .options: showOptions(for: entries[index])
        case .back, .previousTab, .nextTab: break
        }
    }

    // MARK: What is shown

    /// The kinds the phone offers: not VR (those are the headset's to play) and not Hidden
    /// (hidden games are put back from Settings, PC).
    private var offeredFilters: [(filter: LibraryFilter, count: Int)] {
        store.libraryFilters(for: host).filter { $0.filter != .vr && $0.filter != .hidden }
    }

    /// The kind chosen, or all games where it is no longer offered: its last game removed, say.
    private func currentFilter(among filters: [(filter: LibraryFilter, count: Int)]) -> LibraryFilter {
        LibraryFilter(rawValue: filterRaw).flatMap { wanted in filters.contains { $0.filter == wanted } ? wanted : nil } ?? .all
    }

    /// What of a list is shown: without the games that only run in a headset (those are the
    /// Vision Pro's to play), and cut down to the search.
    private func shown(of entries: [LibraryEntry]) -> [LibraryEntry] {
        let words = search.trimmingCharacters(in: .whitespaces)
        return entries.filter { entry in
            switch entry {
            case .installed(let item): if item.vr == .only { return false }
            case .owned(let game): if store.vrKind(steamID: game.id, on: host) == .only { return false }
            }
            return words.isEmpty || entry.name.localizedCaseInsensitiveContains(words)
        }
    }

    private var emptyTitle: String {
        search.isEmpty ? "No Games Yet" : "No Game Found"
    }

    private var emptyWords: String {
        if !search.isEmpty { return "Nothing in this library has \"\(search)\" in its name." }
        return host.state == .online ? "Games from Steam on \(host.name) show up here." : "\(host.name) is not answering."
    }

    private func reload() async {
        await store.update(host)
        await store.refreshHostPolicy(for: host)
        await store.refreshApps(for: host)
        await store.refreshNotInstalled(for: host)
    }

    private func requestInstall(_ game: HostStore.OwnedGame) {
        Task {
            let asked = await store.requestInstall(game, on: host)
            if !asked {
                note = "\(host.name) did not take the request. It needs Pythia Host running on the PC, with its icon by the clock."
            } else if !store.installWay(for: host).quiet {
                note = "\(host.name) has been asked to install \(game.name). Steam is waiting on the PC's screen for you to confirm it."
            }
            await store.refreshNotInstalled(for: host)
        }
    }

    /// `-pythia.debug.phoneGrid YES` opens the sideways library on its grid, for pictures.
    private static var startsOnGrid: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "pythia.debug.phoneGrid")
        #else
        return false
        #endif
    }

    /// `-pythia.debug.padHints YES` shows the controller's hints with no controller, for pictures.
    private static var showsHints: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "pythia.debug.padHints")
        #else
        return false
        #endif
    }
}

/// One of the PC's entries that is not a game and has a button of its own over the library:
/// its desktop, Steam's Big Picture mode.
struct PhoneTopEntry: Identifiable {
    let id: String
    let item: LibraryItem
    let word: String
    let symbol: String
    /// What it is, in a line: said under the row when a controller is on it, and to VoiceOver.
    let about: String
}

/// The button for one of them, at the height iOS gives a control that is to be touched. Over
/// the row it floats, so it is a piece of glass with white on it, as the system's own; on the
/// upright page it is part of the page, a plain shape in the page's own colours. One that is
/// running carries the green dot a running game's cover does; the one a controller is on is
/// lit, with a bright edge.
private struct PhoneTopButton: View {
    static let height: CGFloat = 44

    let entry: PhoneTopEntry
    let chosen: Bool
    var onGlass = true
    let action: () -> Void

    var body: some View {
        if onGlass {
            button
                .glassEffect(chosen ? .regular.tint(.white.opacity(0.32)).interactive() : .regular.interactive(), in: .capsule)
                .animation(.snappy(duration: 0.2), value: chosen)
        } else {
            button
                .background(chosen ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.fill.tertiary), in: .capsule)
                .animation(.snappy(duration: 0.2), value: chosen)
        }
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: entry.symbol)
                Text(entry.word)
                if entry.item.isRunning {
                    Circle().fill(.green).frame(width: 8, height: 8)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(onGlass ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(height: Self.height)
            // The bright edge is part of what is on the glass: laid over the glass from
            // outside it was not drawn at all.
            .overlay {
                Capsule().strokeBorder(onGlass ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.primary), lineWidth: 2)
                    .opacity(chosen ? 1 : 0)
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.item.isRunning ? "\(entry.word), running" : entry.word)
        .accessibilityHint(entry.about)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// One thing that can be done with a game.
struct PhoneOption: Identifiable {
    let label: String
    let symbol: String
    var destructive = false
    let action: () -> Void

    var id: String { label }
}

/// One game: its cover, upright, and in the grid its name under it. A game not installed is
/// dimmed and carries a cloud; one on its way shows how far it has got. The one a controller
/// is on stands a little larger, with a bright edge.
struct PhoneGameTile: View {
    let title: String
    let cover: UIImage?
    /// Steam's number for a game that is not installed: the PC has no cover for one, and
    /// OwnedCovers fetches and keeps Steam's. Nil for a game the PC has.
    let steamID: Int?
    let running: Bool
    let dimmed: Bool
    let progress: HostStore.InstallState?
    var chosen = false
    /// With its name under it. The row leaves the names to the line under the row.
    var named = true

    /// How much larger the chosen cover stands in the row.
    static let chosenScale: CGFloat = 1.1

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            art
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) { badge }
                .overlay { if let progress { PhoneInstallRing(state: progress) } }
                .overlay {
                    if chosen {
                        // (the label colour: white on the dark look, black on the light one)
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary, lineWidth: 3)
                    }
                }
                .shadow(color: .black.opacity(chosen ? 0.3 : 0), radius: 8, y: 4)
                .scaleEffect(chosen && !named ? Self.chosenScale : 1)
                .animation(.snappy(duration: 0.2), value: chosen)
            if named {
                Text(title)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(dimmed ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(running ? "\(title), running" : progress.map { "\(title). \($0.words)" } ?? (dimmed ? "\(title), not installed" : title))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder
    private var art: some View {
        if let cover {
            Color.clear.overlay { Image(uiImage: cover).resizable().scaledToFill() }
        } else if let steamID {
            PhoneOwnedCover(id: steamID, box: OwnedCovers.shared.box(for: steamID), title: title)
        } else {
            PhoneNameArt(title: title)
        }
    }

    @ViewBuilder
    private var badge: some View {
        if running {
            Image(systemName: "play.fill")
                .font(.caption2.weight(.bold))
                .padding(6)
                .background(.green, in: Circle())
                .foregroundStyle(.white)
                .padding(6)
        } else if dimmed && progress == nil {
            Image(systemName: "icloud.and.arrow.down")
                .font(.caption2.weight(.semibold))
                .padding(6)
                .background(.ultraThinMaterial, in: Circle())
                .padding(6)
        }
    }
}

/// The cover of a game that is not installed, from the covers kept on the phone: dimmed, as a
/// game that is not here yet. Its name until the cover is in hand (it is fetched ahead of
/// time, so that is seldom: a game new to the list, or one with no picture anywhere).
private struct PhoneOwnedCover: View {
    let id: Int
    let box: OwnedCovers.Box
    let title: String

    var body: some View {
        Group {
            if let image = box.image {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill().opacity(0.55) }
            } else {
                PhoneNameArt(title: title)
            }
        }
        // On show with no cover yet: its game goes to the front of the line.
        .task(id: id) { OwnedCovers.shared.want(id) }
    }
}

/// A cover for a game that has none: its name on a quiet ground.
private struct PhoneNameArt: View {
    let title: String

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
    }
}

/// How far a game on its way has got, over its cover.
/// Over the cover of a game on its way to the PC: a ring that fills as it arrives, with the
/// figure in it and under it about how long is left. The PC says how far it has got every two
/// seconds, and the ring goes from one figure to the next over those two seconds, so it moves
/// all the while. With no figure to show (Steam has not begun, or the PC does not reckon a
/// download as it runs) the ring turns: nothing stands at 0% as if it were stuck.
private struct PhoneInstallRing: View {
    let state: HostStore.InstallState
    @State private var turning = false

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 4)
                if let share = state.shownShare, let percent = state.percent {
                    Circle()
                        .trim(from: 0, to: max(0.02, share))
                        .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 2), value: share)
                    Text("\(percent)%")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .contentTransition(.numericText(value: Double(percent)))
                        .animation(.default, value: percent)
                } else {
                    Circle()
                        .trim(from: 0, to: 0.3)
                        .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(turning ? 360 : 0))
                        .animation(.linear(duration: 1.2).repeatForever(autoreverses: false), value: turning)
                        .onAppear { turning = true }
                    Image(systemName: state.stage == .asked ? "desktopcomputer" : "arrow.down")
                        .font(.footnote.weight(.semibold))
                }
            }
            .frame(width: 46, height: 46)
            if let caption {
                Text(caption)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 4)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Over all of the cover, so that the figure reads on any art.
        .background(.black.opacity(0.5))
    }

    /// Under the ring: about how long is left, or what it is waiting for.
    private var caption: String? {
        switch state.stage {
        case .asked: return "Answer on the PC"
        case .starting: return "Starting"
        case .downloading: return state.leftWords ?? (state.percent == nil ? "Downloading" : nil)
        }
    }
}

/// The games on their way to the PC, said in one small line where their covers are not in
/// sight: the name of the one furthest along, how far it is and about how long is left, and
/// how many more there are. The row of the games played last has no cover of a game that is
/// not installed, so without it a download begun in the grid showed nowhere on that page.
struct PhoneDownloadsLine: View {
    let arriving: [(game: HostStore.OwnedGame, state: HostStore.InstallState)]
    var onGlass = true

    var body: some View {
        if let first = arriving.first {
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(.primary.opacity(0.25), lineWidth: 2.5)
                    if let share = first.state.shownShare {
                        Circle()
                            .trim(from: 0, to: max(0.03, share))
                            .stroke(.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 2), value: share)
                    } else {
                        Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
                    }
                }
                .frame(width: 18, height: 18)
                Text(first.game.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .layoutPriority(-1)
                Text(words(for: first.state) + (arriving.count > 1 ? "  +\(arriving.count - 1)" : ""))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 14)
            .frame(height: PhoneTopButton.height)
            .modifier(PhoneDownloadsBack(onGlass: onGlass))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(first.game.name). \(first.state.words)" + (arriving.count > 1 ? ", and \(arriving.count - 1) more on the way" : ""))
            .accessibilityIdentifier("downloads-line")
        }
    }

    /// Short, beside the name: the figure and the time, without the word a ring already says.
    private func words(for state: HostStore.InstallState) -> String {
        switch state.stage {
        case .asked: return "waiting on the PC"
        case .starting: return "starting"
        case .downloading:
            guard let percent = state.percent else { return "downloading" }
            return "\(percent)%" + (state.leftWords.map { " · \($0)" } ?? "")
        }
    }
}

/// Glass over the row's art, as the two buttons beside it; a plain capsule on the upright page.
private struct PhoneDownloadsBack: ViewModifier {
    let onGlass: Bool

    func body(content: Content) -> some View {
        if onGlass {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(.fill.tertiary, in: .capsule)
        }
    }
}

/// The game that leads the row, wide: the PC's banner for it with its name laid over, as the
/// Vision Pro app's row has it. Where the PC has no banner, its cover whole on a soft copy of itself.
private struct PhoneWideTile: View {
    let item: LibraryItem
    let art: HostStore.WideArt?
    let height: CGFloat
    let chosen: Bool
    /// The room between it and the next tile.
    let spacing: CGFloat

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    /// How much it grows in focus: by as many points as a cover does, not by as large a share
    /// of itself. It is more than twice a cover's width, and grown by the same tenth it lay
    /// over the cover beside it and past the screen's edge.
    private var chosenScale: CGFloat {
        let width = height * 616 / 353
        let coverGrows = height * 2 / 3 * (PhoneGameTile.chosenScale - 1)
        return 1 + min(coverGrows, spacing - 4) / width
    }

    var body: some View {
        picture
            .frame(width: height * 616 / 353, height: height)
            .clipShape(shape)
            .overlay(alignment: .topTrailing) {
                if item.isRunning {
                    Text("Running")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.green, in: .capsule)
                        .foregroundStyle(.white)
                        .padding(8)
                }
            }
            .overlay { if chosen { shape.strokeBorder(Color.primary, lineWidth: 3) } }
            .shadow(color: .black.opacity(chosen ? 0.3 : 0), radius: 8, y: 4)
            .scaleEffect(chosen ? chosenScale : 1)
            .animation(.snappy(duration: 0.2), value: chosen)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.isRunning ? "\(item.title), running" : item.title)
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder
    private var picture: some View {
        if let art {
            // Steam's banner, with the game's name laid over it where Steam keeps the two apart.
            Color.clear
                .overlay { Image(uiImage: art.banner).resizable().scaledToFill() }
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    if let logo = art.logo {
                        ZStack(alignment: .bottomLeading) {
                            // Darkens the corner the name sits in, so a pale name reads on a pale banner.
                            RadialGradient(colors: [.black.opacity(0.6), .clear], center: .bottomLeading,
                                           startRadius: 0, endRadius: height * 1.1)
                            Image(uiImage: logo)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: height * 616 / 353 * 0.5, maxHeight: height * 0.42, alignment: .bottomLeading)
                                .padding(14)
                        }
                    }
                }
        } else if let cover = item.cover {
            // The cover whole, on the same cover out of focus.
            Color.black
                .overlay { Image(uiImage: BakedArt.picture(cover, for: .tileFill)).resizable().scaledToFill() }
                .clipped()
                .overlay { Image(uiImage: cover).resizable().scaledToFit() }
        } else {
            Rectangle().fill(.quaternary)
                .overlay { Text(item.title).font(.headline).multilineTextAlignment(.center).padding(12) }
        }
    }
}

/// The last tile of the row: the way to the whole library, with how many games it has.
private struct PhoneAllGamesTile: View {
    let count: Int
    let height: CGFloat
    let chosen: Bool
    /// A controller is connected: say what its button does here.
    let showsButton: Bool
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "square.grid.3x3.fill")
                    .font(.system(size: min(height * 0.2, 40)))
                    .foregroundStyle(.secondary)
                Text("All Games")
                    .font(.headline)
                Text(count == 1 ? "1 game" : "\(count) games")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(width: height * 2 / 3, height: height)
            .background(.white.opacity(0.07), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 1) }
            .overlay { if chosen { shape.strokeBorder(Color.primary, lineWidth: 3) } }
            .scaleEffect(chosen ? PhoneGameTile.chosenScale : 1)
            .animation(.snappy(duration: 0.2), value: chosen)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("All games, \(count)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// What is behind the sideways library, after the Vision Pro app's and the Deck's: near black,
/// with the art of the game in focus shown dim, one fading into the next as the focus moves.
private struct PhoneBackdrop: View {
    /// Already grey, soft and dim (BakedArt): drawn as it is.
    let art: UIImage?
    /// Changes when the game in focus does.
    let key: String

    var body: some View {
        ZStack {
            Color.black
            if let art {
                Color.black
                    .overlay { Image(uiImage: art).resizable().scaledToFill() }
                    .clipped()
                    .id(key)
                    .transition(.opacity)
            }
            // Darker toward the foot, where the names are.
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0),
                                   .init(color: .black.opacity(0.1), location: 0.3),
                                   .init(color: .black.opacity(0.75), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.3), value: key)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// The kinds of game in a line over the grid, as the Vision Pro app has them: each in capitals
/// with how many games it holds, the one in use on a pale capsule. With a controller connected
/// its shoulder buttons are named at the ends, since they step through these. Where the line
/// is too long for its room it slides, and keeps the kind in use in sight.
private struct PhoneFilterStrip: View {
    let filters: [(filter: LibraryFilter, count: Int)]
    let current: LibraryFilter
    let showsShoulders: Bool
    let choose: (LibraryFilter) -> Void

    var body: some View {
        HStack(spacing: 8) {
            if showsShoulders { shoulder("L") }
            ViewThatFits(in: .horizontal) {
                pills
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) { pills }
                        .scrollIndicators(.hidden)
                        .onChange(of: current, initial: true) {
                            withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(current, anchor: .center) }
                        }
                }
            }
            if showsShoulders { shoulder("R") }
        }
    }

    private var pills: some View {
        HStack(spacing: 2) {
            ForEach(filters, id: \.filter) { entry in
                let chosen = entry.filter == current
                Button { choose(entry.filter) } label: {
                    HStack(spacing: 6) {
                        Text(entry.filter.label)
                            .textCase(.uppercase)
                            .tracking(0.7)
                            .foregroundStyle(chosen ? .primary : .secondary)
                        Text("\(entry.count)")
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(.white.opacity(chosen ? 0.16 : 0), in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .id(entry.filter)
                .accessibilityLabel("\(entry.filter.label), \(entry.count) games")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    private func shoulder(_ letter: String) -> some View {
        Text(letter)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary, lineWidth: 1))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

/// The Duo's status column, on its side: which side it is on and how wide. The system keeps
/// its own things in it (the clock and signal at the top, an app's tabs at the foot), and by
/// this app's rule for the Duo its own controls stand there too when the phone is on
/// its side, 44 points each. Found from the safe area: a side inset wide enough for one, with
/// a narrow one opposite. (An iPhone's two side insets are alike, for its camera's island
/// whichever way round it is held: that is no column.)
struct PhoneSideColumn: Equatable {
    let edge: HorizontalEdge
    let inset: CGFloat

    init?(_ insets: EdgeInsets) {
        let wide: CGFloat = 36
        if insets.leading >= wide, insets.trailing < wide {
            edge = .leading
            inset = insets.leading
        } else if insets.trailing >= wide, insets.leading < wide {
            edge = .trailing
            inset = insets.trailing
        } else {
            return nil
        }
    }

    /// How far in from the screen's edge the column's own things are centred. Measured from
    /// pictures of both of the Duo's screens: the clock and the tabs stand 48 points in, in a
    /// column whose inset is 84.
    var centre: CGFloat { min(48, inset * 4 / 7) }
}

/// The sideways grid's controls on the Duo, in its status column: the way back to the row and
/// the kinds of game, each a round piece of glass the size iOS gives a control. The kinds
/// button opens the list of kinds with their counts, and is lit when one other than All Games
/// is on show.
private struct PhoneSideRail: View {
    let column: PhoneSideColumn
    let filters: [(filter: LibraryFilter, count: Int)]
    let filter: LibraryFilter
    let choose: (LibraryFilter) -> Void
    let back: () -> Void

    private static let side: CGFloat = 44
    private static let gap: CGFloat = 10

    var body: some View {
        GeometryReader { screen in
            // Between the system's own things: its clock, signal and a pill take the column's
            // top (to 37% of the screen's height, measured for the Duo's other apps), the tabs
            // its foot (a rail of about 108 points, 26 from the edge). In the middle of what
            // is left, or at its top where that is too short.
            let top = screen.size.height * 0.37
            let foot = screen.size.height - 26 - 108 - 12
            let tall = Self.side * 2 + Self.gap
            let middle = max((top + foot) / 2, top + tall / 2)
            GlassEffectContainer(spacing: Self.gap) {
                VStack(spacing: Self.gap) {
                    Button(action: back) {
                        Image(systemName: "chevron.backward")
                            .font(.body.weight(.semibold))
                            .frame(width: Self.side, height: Self.side)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Back to the games played last")

                    if filters.count > 1 {
                        Menu {
                            Picker("Show", selection: Binding(get: { filter }, set: { choose($0) })) {
                                ForEach(filters, id: \.filter) { entry in
                                    Text("\(entry.filter.label) (\(entry.count))").tag(entry.filter)
                                }
                            }
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease")
                                .font(.body.weight(.semibold))
                                .frame(width: Self.side, height: Self.side)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(filter == .all ? .regular.interactive() : .regular.tint(.white.opacity(0.32)).interactive(), in: .circle)
                        .accessibilityLabel("Kinds of game")
                        .accessibilityValue(filter.label)
                    }
                }
            }
            .foregroundStyle(.white)
            .tint(.white)
            .position(x: column.edge == .leading ? column.centre : screen.size.width - column.centre, y: middle)
        }
        .ignoresSafeArea()
    }
}

/// The two shoulder buttons and what they do here.
private struct PhoneShoulderHint: View {
    let words: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(["L", "R"], id: \.self) { letter in
                Text(letter)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary, lineWidth: 1))
                    .foregroundStyle(.secondary)
            }
            Text(words)
                .font(.footnote.weight(.medium))
                .padding(.leading, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shoulder buttons: \(words)")
    }
}

/// A controller's button and what it does here.
private struct PhoneButtonHint: View {
    let letter: String
    let words: String

    var body: some View {
        HStack(spacing: 6) {
            // (The circle is given its colour outright: as a style it would follow the letter's.)
            Text(letter)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color(uiColor: .systemBackground))
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.9), in: Circle())
            Text(words)
                .font(.footnote.weight(.medium))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(letter): \(words)")
    }
}

/// What can be done with a game, as a small panel over the library. Drawn by Pythia, not as one
/// of iOS's own menus, so that a controller can move through it: up and down, the lower face
/// button to choose, the one beside it to close.
private struct PhoneOptionsPanel: View {
    let title: String
    let footnote: String?
    let options: [PhoneOption]
    let index: Int
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture(perform: close)
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                    .padding(.horizontal, 6)
                VStack(spacing: 4) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { at, option in
                        Button(action: option.action) {
                            Label(option.label, systemImage: option.symbol)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(at == index ? AnyShapeStyle(.tint.opacity(0.9)) : AnyShapeStyle(.clear),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(at == index ? AnyShapeStyle(.white)
                                                 : option.destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let footnote {
                    Text(footnote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
            }
            .padding(14)
            .frame(maxWidth: 340)
            .floatingGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(20)
        }
        .transition(.opacity)
    }
}
