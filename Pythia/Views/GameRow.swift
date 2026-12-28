//
//  GameRow.swift
//  Pythia
//
//  The library's home, after the Steam Deck's: tabs across the top and one
//  row of game art under them. The newest game leads the Recent row at double
//  width. Looking at a game lifts it and brings up its name.
//

import SwiftUI

/// The library's first page, after the Deck's home: one row of the games played last, the
/// first of them wide, ending in a tile that leads to all of them (LibraryGrid).
struct GameRowLayout: View {
    /// Games in the row before the tile that leads to the rest.
    static let shown = 10
    /// What a controller is on when it is on that tile.
    static let allGamesID = "all-games"

    /// The row's games: the ones played last, no more than `shown`.
    let items: [LibraryItem]
    /// How many games there are in all, for the tile at the row's end.
    let total: Int
    /// Wide art for the game that leads the row, when the PC has some.
    let wideArt: (LibraryItem) -> HostStore.WideArt?
    /// Names each game's hover group, so the backdrop behind the library can follow the row.
    let hover: Namespace.ID
    /// The game a controller has moved to, if one is being used.
    let selectedID: String?
    /// Said under the row when the PC has no games not installed to list and can say why (no
    /// Steam key there yet). Nil: nothing is said.
    var setupHint: SetupHint? = nil
    let showAll: () -> Void
    let play: (LibraryItem) -> Void
    let hide: (LibraryItem) -> Void
    let quit: (LibraryItem) -> Void

    var body: some View {
        GeometryReader { area in
            // The Deck gives its row a little over a third of the screen's height, and sets the
            // whole of it a little below the top; here the search bar already takes the top.
            let height = min(max(area.size.height * 0.48, 220), 460)
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: min(area.size.height * 0.1, 72))
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 22) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                let leads = index == 0
                                GameTile(item: item, height: height, wide: leads,
                                         wideArt: leads ? wideArt(item) : nil,
                                         // With a controller in use, only the game it is on is named.
                                         namedAtRest: selectedID == nil && index == 0,
                                         selected: item.id == selectedID,
                                         group: HoverEffectGroup(id: item.id, in: hover)) { play(item) }
                                    .contextMenu { GameMenu(item: item, play: play, hide: hide, quit: quit) }
                                    .overlay(alignment: .bottomTrailing) {
                                        TileOptionsButton(group: HoverEffectGroup(id: item.id, in: hover),
                                                          shown: GameTile.debugLifted == item.title) {
                                            GameMenu(item: item, play: play, hide: hide, quit: quit)
                                        }
                                        .padding(12)
                                    }
                            }
                            AllGamesTile(count: total, height: height, selected: selectedID == Self.allGamesID, action: showAll)
                                .id(Self.allGamesID)
                        }
                        .padding(.horizontal, 40)
                        // Room for a tile to grow when looked at, and for its name underneath.
                        .padding(.top, 16)
                        .padding(.bottom, GameTile.captionRoom)
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .frame(height: height + 16 + GameTile.captionRoom)
                    // Keep the game a controller moves to in view.
                    .onChange(of: selectedID) { _, id in
                        guard let id else { return }
                        withAnimation(.snappy) { scroller.scrollTo(id, anchor: .center) }
                    }
                }
                if let setupHint {
                    SetupHintRow(hint: setupHint)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// The whole library, after the Deck's: a line of filters, and under it a grid of the covers
/// the chosen filter lets through. Games not installed are among them, dimmed and marked as
/// downloads.
struct LibraryGrid: View {
    let filters: [(filter: LibraryFilter, count: Int)]
    @Binding var filter: LibraryFilter
    let entries: [LibraryEntry]
    /// The game a controller has moved to, if one is being used.
    let selectedID: String?
    /// Whether a game not installed is a VR game.
    var ownedVR: (HostStore.OwnedGame) -> VRKind? = { _ in nil }
    /// How a game not installed stands on the PC, when it is on its way there.
    var ownedInstall: (HostStore.OwnedGame) -> HostStore.InstallState? = { _ in nil }
    /// Told how many covers stand in a row, for a controller's up and down.
    var acrossChanged: (Int) -> Void = { _ in }
    let play: (LibraryItem) -> Void
    let install: (HostStore.OwnedGame) -> Void
    let hide: (LibraryItem) -> Void
    let quit: (LibraryItem) -> Void
    /// Hides a game that is not installed.
    var hideOwned: (HostStore.OwnedGame) -> Void = { _ in }
    /// Puts a hidden game back in the library.
    var show: (LibraryEntry) -> Void = { _ in }
    /// A line under a hidden game's name: where it is hidden, when that is not here.
    var hiddenNote: (LibraryEntry) -> String? = { _ in nil }

    private static let spacing: CGFloat = 22
    private static let margin: CGFloat = 40
    /// Names each cover's hover group, which its options button shares.
    @Namespace private var hover

    var body: some View {
        GeometryReader { area in
            // As many covers across as fit at about 168 points each, and never fewer than three.
            let room = area.size.width - 2 * Self.margin
            let across = max(3, Int((room + Self.spacing) / (168 + Self.spacing)))
            let width = (room - Self.spacing * CGFloat(across - 1)) / CGFloat(across)
            ScrollViewReader { page in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 24) {
                        if entries.isEmpty {
                            Text("No games here")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 200)
                        } else if filter == .hidden {
                            // The one thing to know here: what choosing a game does.
                            Label("Choose a game to show it in your library again.", systemImage: "eye")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: Self.spacing, alignment: .top), count: across),
                                  alignment: .leading, spacing: 26) {
                            ForEach(entries) { entry in
                                let group = HoverEffectGroup(id: entry.id, in: hover)
                                switch entry {
                                case .installed(let item):
                                    // Among the hidden games, choosing one puts it back; its other options can still play it.
                                    let back: ((LibraryItem) -> Void)? = filter == .hidden ? { show(.installed($0)) } : nil
                                    GridCover(item: item, width: width, selected: item.id == selectedID, hidden: back != nil,
                                              note: back == nil ? nil : hiddenNote(entry), group: group) {
                                        if let back { back(item) } else { play(item) }
                                    }
                                        .contextMenu { GameMenu(item: item, play: play, hide: hide, quit: quit, show: back) }
                                        // At the cover's corner: the name under the cover is part of the tile.
                                        .overlay(alignment: .bottomTrailing) {
                                            TileOptionsButton(group: group, shown: GameTile.debugLifted == item.title) {
                                                GameMenu(item: item, play: play, hide: hide, quit: quit, show: back)
                                            }
                                            .padding(.trailing, 8)
                                            .padding(.bottom, 36)
                                        }
                                        .id(entry.id)
                                case .owned(let game):
                                    let arriving = ownedInstall(game)
                                    let back: ((HostStore.OwnedGame) -> Void)? = filter == .hidden ? { show(.owned($0)) } : nil
                                    // One that is on its way is not asked for again; a hidden one is put back.
                                    OwnedTile(game: game, height: width * 1.5, selected: game.rowID == selectedID, vr: ownedVR(game),
                                              arriving: arriving, hidden: back != nil, note: back == nil ? nil : hiddenNote(entry), group: group) {
                                        if let back { back(game) } else if arriving == nil { install(game) }
                                    }
                                        .contextMenu { if arriving == nil { OwnedGameMenu(game: game, install: install, hide: hideOwned, show: back) } }
                                        .overlay(alignment: .bottomTrailing) {
                                            if arriving == nil {
                                                TileOptionsButton(group: group, shown: GameTile.debugLifted == game.name) {
                                                    OwnedGameMenu(game: game, install: install, hide: hideOwned, show: back)
                                                }
                                                .padding(.trailing, 8)
                                                .padding(.bottom, 36)
                                            }
                                        }
                                        .id(entry.id)
                                }
                            }
                        }
                        // Another filter starts at its first game.
                        .id(filter)
                    }
                    .padding(.horizontal, Self.margin)
                    .padding(.top, 10)
                    .padding(.bottom, 44)
                }
                .scrollIndicators(.hidden)
                // The filters stay put over the grid, on a dark band that reaches up behind the
                // window's bar: covers scrolling up go out of sight under it, and not behind
                // the buttons.
                .safeAreaInset(edge: .top, spacing: 0) {
                    // (No filters over what a search found.)
                    if !filters.isEmpty {
                    FilterPills(filters: filters, selection: $filter)
                        .padding(.horizontal, Self.margin)
                        .padding(.top, 8)
                        .padding(.bottom, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            LinearGradient(stops: [.init(color: .black, location: 0),
                                                   .init(color: .black, location: 0.82),
                                                   .init(color: .black.opacity(0), location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                                .ignoresSafeArea(edges: .top)
                        }
                    }
                }
                // Keep the game a controller moves to in view.
                .onChange(of: selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(.snappy) { page.scrollTo(id, anchor: .center) }
                }
            }
            .onChange(of: across, initial: true) { _, now in acrossChanged(now) }
        }
    }
}

/// What the library says in place of the games not installed, and how the user puts it away.
struct SetupHint {
    let title: String
    let text: String
    let dismiss: () -> Void
}

/// One quiet line under the installed games: what is missing on the PC and where to add it.
struct SetupHintRow: View {
    let hint: SetupHint

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "key")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(hint.title)
                    .font(.headline)
                Text(hint.text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Not now", action: hint.dismiss)
        }
        .padding(18)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .padding(.horizontal, 40)
        .padding(.top, 8)
    }
}

/// Where Steam keeps a game's header picture, for the games whose pictures are not under the
/// plain names (newer ones are filed under a code that only the store's listing gives). Asked of
/// Steam's public store listing by the game's number, once, and remembered.
actor SteamArt {
    static let shared = SteamArt()
    private var known: [Int: URL?] = [:]

    func headerURL(for id: Int) async -> URL? {
        if let cached = known[id] { return cached }
        let key = "pythia.steamart.header.\(id)"
        if let saved = UserDefaults.standard.string(forKey: key), let url = URL(string: saved) {
            known[id] = .some(url)
            return url
        }
        var found: URL?
        if let ask = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(id)&filters=basic"),
           let (data, _) = try? await URLSession.shared.data(from: ask),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let entry = root[String(id)] as? [String: Any],
           let details = entry["data"] as? [String: Any],
           let text = details["header_image"] as? String {
            found = URL(string: text)
        }
        known[id] = .some(found)
        if let found { UserDefaults.standard.set(found.absoluteString, forKey: key) }
        return found
    }
}

/// Steam's picture for a game that is not installed: the upright cover; or when Steam has none
/// under that name, its wide header set on a blurred copy of itself, looked up in the store's
/// listing if need be; or failing all of that the name.
private struct SteamCover: View {
    let game: HostStore.OwnedGame
    /// Which of the game's pictures is being tried.
    @State private var attempt = 0
    /// The header's address as the store's listing gives it, once asked for.
    @State private var listed: URL?
    @State private var asked = false

    var body: some View {
        let urls = game.coverURLs + (listed.map { [$0] } ?? [])
        if attempt < urls.count {
            AsyncImage(url: urls[attempt]) { phase in
                switch phase {
                case .success(let image):
                    if attempt == 0 {
                        image.resizable().scaledToFill()
                    } else {
                        // The wide picture whole, on a blurred copy of itself that fills the tile.
                        // Each in an overlay of its own: stacked, the larger would size them both.
                        Color.clear
                            .overlay { image.resizable().scaledToFill().blur(radius: 18).overlay(Color.black.opacity(0.3)) }
                            .clipped()
                            .overlay { image.resizable().scaledToFit() }
                    }
                case .failure:
                    Color.clear.onAppear { attempt += 1 }
                default:
                    name
                }
            }
            .id(attempt)
        } else {
            name.task {
                guard !asked else { return }
                asked = true
                listed = await SteamArt.shared.headerURL(for: game.id)
            }
        }
    }

    private var name: some View {
        ZStack {
            Rectangle().fill(.regularMaterial)
            Text(game.name)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(10)
        }
    }
}

/// One game that is not installed: Steam's cover for it, marked as a download, and its name.
private struct OwnedTile: View {
    let game: HostStore.OwnedGame
    let height: CGFloat
    let selected: Bool
    var vr: VRKind? = nil
    /// How the game stands on the PC, when it is on its way there.
    var arriving: HostStore.InstallState? = nil
    /// Among the hidden games: marked as hidden, and choosing it puts it back.
    var hidden = false
    /// A second line under the name, where nothing is arriving.
    var note: String? = nil
    /// What answers a look at this cover: its own glow, and its options button.
    let group: HoverEffectGroup
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    /// Under the name while the game is on its way: how far it has got.
    private var arrivingWords: String? {
        guard let arriving else { return note }
        switch arriving.stage {
        case .starting: return "Starting"
        case .asked: return "Answer Steam on the PC"
        case .downloading:
            // (No figure until something of it is here: a PC that does not reckon a download
            // as it runs says nothing of it until it ends.)
            guard let percent = arriving.percent else {
                return arriving.total > 0 ? "Downloading \(ByteCountFormatter.string(fromByteCount: arriving.total, countStyle: .file))" : "Downloading"
            }
            return "\(percent)% of \(ByteCountFormatter.string(fromByteCount: arriving.total, countStyle: .file))"
                + (arriving.leftWords.map { " · \($0)" } ?? "")
        }
    }

    var body: some View {
        let width = height * 2 / 3
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear
                    .frame(width: width, height: height)
                    .overlay { SteamCover(game: game) }
                    .clipShape(shape)
                    // A little dimmer than a game that is ready to play; more so under a ring.
                    .overlay { shape.fill(.black.opacity(arriving == nil ? 0.22 : 0.5)) }
                    .overlay(alignment: .topTrailing) {
                        if arriving == nil {
                            Image(systemName: hidden ? "eye.slash.circle.fill" : "arrow.down.circle.fill")
                                .font(.title2)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.55))
                                .padding(8)
                        }
                    }
                    // On its way: a ring that fills with the share of it that is on the PC.
                    .overlay {
                        if let arriving {
                            ZStack {
                                Circle().stroke(.white.opacity(0.25), lineWidth: 5)
                                if let share = arriving.shownShare {
                                    // From one figure to the next over the two seconds until
                                    // the PC is asked again: it moves all the while.
                                    Circle()
                                        .trim(from: 0, to: max(0.004, share))
                                        .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                        .animation(.linear(duration: 2), value: share)
                                } else if arriving.stage != .asked {
                                    ProgressView()
                                } else {
                                    Image(systemName: "exclamationmark")
                                        .font(.title3.weight(.bold))
                                }
                            }
                            .frame(width: min(width * 0.42, 64), height: min(width * 0.42, 64))
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if vr != nil { VRBadge().padding(8) }
                    }
                    .contentShape(.hoverEffect, shape)
                    .hoverEffect(.highlight, in: group)
                    .overlay {
                        shape.strokeBorder(.white, lineWidth: 4)
                            .opacity(selected ? 1 : 0)
                    }
                    .scaleEffect(selected ? 1.06 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.name)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(selected || arriving != nil ? .primary : .secondary)
                        .lineLimit(1)
                    if let arrivingWords {
                        Text(arrivingWords)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
            .animation(.snappy(duration: 0.2), value: selected)
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel("\(game.name), \(hidden ? "hidden, " : "")\(arriving == nil ? "not installed" : arrivingWords ?? "")\(vr == nil ? "" : ", VR game")")
        .accessibilityHint(hidden ? "Shows it in your library again" : "")
    }
}

// The filters, drawn as the Deck draws its tabs: capitals, the chosen one in a capsule, and
// after each how many games it lets through.
private struct FilterPills: View {
    let filters: [(filter: LibraryFilter, count: Int)]
    @Binding var selection: LibraryFilter

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(filters, id: \.filter) { entry in
                    let chosen = entry.filter == selection
                    Button {
                        withAnimation(.snappy) { selection = entry.filter }
                    } label: {
                        HStack(spacing: 8) {
                            Text(entry.filter.label)
                                .textCase(.uppercase)
                                .tracking(0.9)
                                .foregroundStyle(chosen ? .primary : .secondary)
                            Text("\(entry.count)")
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                        }
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(.white.opacity(chosen ? 0.16 : 0), in: .capsule)
                        .contentShape(.hoverEffect, .capsule)
                        .hoverEffect(.highlight)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(entry.filter.label), \(entry.count) games")
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

/// The last tile of the home row: the way to the whole library, with how many games it has.
private struct AllGamesTile: View {
    let count: Int
    let height: CGFloat
    let selected: Bool
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                Image(systemName: "square.grid.3x3.fill")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(.secondary)
                Text("All Games")
                    .font(.title3.weight(.bold))
                Text(count == 1 ? "1 game" : "\(count) games")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if selected {
                    // Only where the controller is: what its button does.
                    Label("Open", systemImage: "a.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.16), in: .capsule)
                }
            }
            .frame(width: height * 2 / 3, height: height)
            .background(.white.opacity(0.07), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 1) }
            .contentShape(.hoverEffect, shape)
            .hoverEffect(.highlight)
            // The controller: the Deck's focus ring.
            .overlay {
                shape.strokeBorder(.white, lineWidth: 4)
                    .opacity(selected ? 1 : 0)
            }
            .contentShape(shape)
            .scaleEffect(selected ? 1.07 : 1)
            .animation(.snappy(duration: 0.2), value: selected)
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel("All games, \(count)")
    }
}

/// One installed game in the whole library's grid: its cover, and its name under it.
private struct GridCover: View {
    let item: LibraryItem
    let width: CGFloat
    let selected: Bool
    /// Among the hidden games: dimmed and marked, and choosing it puts it back.
    var hidden = false
    /// A second line under the name.
    var note: String? = nil
    /// What answers a look at this cover: its own glow, and its options button.
    let group: HoverEffectGroup
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear
                    .frame(width: width, height: width * 1.5)
                    .overlay {
                        if let cover = item.cover {
                            Image(uiImage: cover)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ZStack {
                                Color.white.opacity(0.1)
                                Text(item.title)
                                    .font(.headline)
                                    .multilineTextAlignment(.center)
                                    .padding(12)
                            }
                        }
                    }
                    .clipShape(shape)
                    .overlay { if hidden { shape.fill(.black.opacity(0.4)) } }
                    .overlay(alignment: .topLeading) {
                        if item.vr != nil { VRBadge().padding(8) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if hidden {
                            Image(systemName: "eye.slash.circle.fill")
                                .font(.title2)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.55))
                                .padding(8)
                        } else if item.isRunning {
                            Text("Running")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.green, in: .capsule)
                                .padding(8)
                        }
                    }
                    .contentShape(.hoverEffect, shape)
                    .hoverEffect(.highlight, in: group)
                    .overlay {
                        shape.strokeBorder(.white, lineWidth: 4)
                            .opacity(selected ? 1 : 0)
                    }
                    .scaleEffect(selected ? 1.06 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .lineLimit(1)
                    if let note {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
            .animation(.snappy(duration: 0.2), value: selected)
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel("\(item.title)\(hidden ? ", hidden" : item.isRunning ? ", running" : "")\(item.vr == nil ? "" : ", VR game")")
        .accessibilityHint(hidden ? "Shows it in your library again" : "")
    }
}

/// One game in the row: its art, and under it its name and when it was last played.
struct GameTile: View {
    let item: LibraryItem
    let height: CGFloat
    /// Double width: the game that leads the Recent row.
    let wide: Bool
    /// Its wide art, when the PC has sent some.
    var wideArt: HostStore.WideArt? = nil
    /// Named without being looked at: the first game of a row, as the Deck starts on it.
    let namedAtRest: Bool
    /// A controller is on this game. Drawn the Deck's way: a white ring, a clear lift, and what
    /// its button will do. Being looked at is drawn the system's way instead, a soft glow and a
    /// slight lift, so the two can be told apart when both are on screen.
    var selected = false
    /// Everything that answers a look at this game: its lift and name here, and its art in the
    /// backdrop behind the library.
    let group: HoverEffectGroup
    let action: () -> Void

    /// Height kept free under the row for a game's name and status.
    static let captionRoom: CGFloat = 132

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }

    var body: some View {
        let chosen = selected
        let looked = GameTile.debugLifted == item.title     // a test's stand-in for the eyes
        let named = namedAtRest
        Button(action: action) {
            art
                .frame(width: wide ? height * 616 / 353 : height * 2 / 3, height: height)
                .clipShape(shape)
                .overlay(alignment: .topTrailing) {
                    if item.isRunning {
                        Text("Running")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.green, in: .capsule)
                            .padding(12)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if item.vr != nil { VRBadge().padding(12) }
                }
                // The eyes: the system's own glow, as on anything else in visionOS.
                .overlay { if looked { shape.fill(.white.opacity(0.14)) } }
                .contentShape(.hoverEffect, shape)
                .hoverEffect(.highlight)
                // The controller: the Deck's focus ring.
                .overlay {
                    shape.strokeBorder(.white, lineWidth: 4)
                        .opacity(chosen ? 1 : 0)
                }
                .contentShape(shape)
                // The shadow of a plain shape behind the tile, not of the tile's own picture:
                // that one is worked out afresh from the picture each frame the tile moves.
                .background { shape.fill(.black).shadow(color: .black.opacity(0.35), radius: 14, y: 8) }
                .scaleEffect(chosen ? 1.07 : 1)
                .hoverEffect(in: group) { effect, active, _ in
                    effect.scaleEffect((active || looked) && !chosen ? 1.03 : 1)
                }
                .overlay(alignment: .topLeading) {
                    // Hangs below the art without taking part in the row's layout, so a long
                    // name can run on past its own tile.
                    caption(chosen: chosen)
                        .fixedSize()
                        .offset(y: height + 26)
                        .hoverEffect(in: group) { effect, active, _ in
                            effect.opacity(active || looked || named || chosen ? 1 : 0)
                        }
                        .allowsHitTesting(false)
                }
                .hoverEffectGroup(group)
                .animation(.snappy(duration: 0.2), value: chosen)
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel("\(item.title), \(status)\(item.vr == nil ? "" : ", VR game")")
    }

    @ViewBuilder
    private var art: some View {
        if wide, let wideArt {
            // Steam's banner, with the game's name laid over it where Steam keeps the two apart.
            Color.clear
                .overlay {
                    Image(uiImage: wideArt.banner)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    if let logo = wideArt.logo {
                        ZStack(alignment: .bottomLeading) {
                            // Darkens the corner the name sits in, so a pale name reads on a pale banner.
                            RadialGradient(colors: [.black.opacity(0.6), .clear], center: .bottomLeading,
                                           startRadius: 0, endRadius: height * 1.1)
                            Image(uiImage: logo)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: height * 616 / 353 * 0.5, maxHeight: height * 0.42,
                                       alignment: .bottomLeading)
                                .padding(22)
                        }
                    }
                }
        } else if let cover = item.cover {
            if wide {
                // No wide art from this PC: the cover, whole, on a blurred copy of itself.
                Color.clear
                    .overlay {
                        // Out of focus and a little dark, made so once (BakedArt).
                        Image(uiImage: BakedArt.picture(cover, for: .tileFill))
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                    .overlay {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFit()
                            .clipShape(.rect(cornerRadius: 10))
                            .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
                            .padding(.vertical, 18)
                    }
            } else {
                Color.clear.overlay {
                    Image(uiImage: cover)
                        .resizable()
                        .scaledToFill()
                }
            }
        } else {
            ZStack {
                Rectangle().fill(.regularMaterial)
                Text(item.title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(14)
            }
        }
    }

    private func caption(chosen: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title)
                .font(.title2.weight(.bold))
                .lineLimit(1)
            HStack(spacing: 8) {
                Image(systemName: "play.fill")
                    .foregroundStyle(.green)
                Text(status)
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            }
            .font(.footnote.weight(.semibold))
            if chosen {
                // Only where the controller is: what its buttons do.
                HStack(spacing: 8) {
                    Label(item.isRunning ? "Resume" : "Play", systemImage: "a.circle.fill")
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.16), in: .capsule)
                    Label("Options", systemImage: "y.circle.fill")
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.16), in: .capsule)
                }
                .font(.footnote.weight(.semibold))
                .padding(.top, 3)
            }
        }
    }

    private var status: String {
        if item.isRunning { return "Running now" }
        guard let played = item.lastPlayed else { return "Not played yet" }
        let calendar = Calendar.current
        if calendar.isDateInToday(played) { return "Last played today" }
        if calendar.isDateInYesterday(played) { return "Last played yesterday" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Last played " + formatter.localizedString(for: played, relativeTo: .now)
    }

    /// `-pythia.debug.liftGame <name>` draws that game as if it were being looked at, for
    /// simulator pictures: nothing there can look at a tile.
    static var debugLifted: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "pythia.debug.liftGame")
        #else
        return nil
        #endif
    }
}

/// What is behind the library, after the Deck's home: near black, with the art of the game being
/// looked at shown dim. An app is not told where the eyes are, so every game's art is there at
/// once, one over the other and all but one invisible, and each follows its own tile's hover
/// group. With nothing looked at, the art of the row's first game shows.
struct LibraryBackdrop: View {
    struct Layer: Identifiable {
        let id: String
        let title: String
        let art: UIImage
    }

    /// Art for the games in the row that have some, in the row's order.
    let layers: [Layer]
    /// The game whose art shows with nothing looked at: the one a controller is on, else the
    /// row's first.
    let restID: String?
    /// Shown, far out of focus, when the game at rest has no wide art: its cover.
    let restCover: UIImage?
    /// Whether looking at a game brings its art up. Not while a controller is on one: then the
    /// art belongs to the controller's game, and the eyes only light the tile they are on.
    var followsEyes = true
    let hover: Namespace.ID

    var body: some View {
        ZStack {
            Color.black.opacity(0.9)
            if let restCover, !layers.contains(where: { $0.id == restID }) {
                filling(BakedArt.picture(restCover, for: .farBackdrop))
            }
            ForEach(layers) { layer in
                let shown = layer.id == restID
                let eyes = followsEyes
                let lifted = eyes && GameTile.debugLifted == layer.title
                filling(layer.art)
                    // Above the game at rest, so the game looked at covers it.
                    .zIndex(shown ? 0 : 1)
                    .hoverEffect(in: HoverEffectGroup(id: layer.id, in: hover, behavior: .followsGroup)) { effect, active, _ in
                        effect.animation(.easeInOut(duration: 0.3)) {
                            $0.opacity((active && eyes) || shown || lifted ? 1 : 0)
                        }
                    }
            }
            // Darker toward the bottom, where the names are, and a little at the top for the search bar.
            LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0),
                                   .init(color: .black.opacity(0.1), location: 0.3),
                                   .init(color: .black.opacity(0.75), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .zIndex(2)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /// A picture made grey, soft and dim beforehand (BakedArt), filling the window. Nothing is
    /// left to work out as the window is drawn: with a blur and a greying on each of these,
    /// every frame of a tile answering a look worked them out again across the whole window.
    private func filling(_ image: UIImage) -> some View {
        Color.black
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
    }
}

/// No highlight of its own: the tile's art answers a look by itself.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
