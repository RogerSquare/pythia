//
//  PlacesGrid.swift
//  Pythia
//
//  Every place there is to sit in, as round bubbles in the manner of the headset's own
//  Environments: the places on the headset, the ones the PC in use has that are not here yet
//  (a download cloud beside the name), "None", and a bubble to add a picture. A place that is
//  not here is fetched at a press, with a ring round its bubble for how much of it has arrived.
//
//  The grid is shown two ways: as the Places tab's page (PlacesPage), with the chosen place's
//  brightness and turn in a bar under the window, and as the small panel behind the mountain
//  button under a game (PlacesPanel).
//
//  The fetching itself is PlacesOnPC.swift; which place is up is PlacePlayer.swift.
//

import PhotosUI
import SwiftUI

/// How the bubbles are laid out.
enum PlacesLayout {
    /// The Places tab: large bubbles, rows that take turns at one fewer, each centred.
    case page
    /// Under a game: small bubbles in plain rows.
    case panel

    var bubble: CGFloat { self == .page ? 148 : 88 }
    /// Bubbles in a full row.
    var across: Int { self == .page ? 5 : 4 }
    var spacing: CGFloat { self == .page ? 38 : 12 }
    var rowSpacing: CGFloat { self == .page ? 30 : 12 }
    var nameFont: Font { self == .page ? .callout : .caption }
    var captionFont: Font { self == .page ? .caption : .caption2 }
}

// MARK: The Places tab

struct PlacesPage: View {
    @Bindable private var player = PlacePlayer.shared

    var body: some View {
        GeometryReader { window in
            ScrollView {
                PlacesGrid(layout: .page)
                    .padding(.horizontal, 40)
                    .padding(.top, 12)
                    // Room for the bar that overlaps the window's lower edge.
                    .padding(.bottom, 72)
                    // A few bubbles sit in the middle of the window; many scroll.
                    .frame(maxWidth: .infinity, minHeight: window.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .navigationTitle("Places")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { PlacesRefreshButton() }
        }
        .ornament(visibility: player.chosen == nil ? .hidden : .visible,
                  attachmentAnchor: .scene(.bottom), contentAlignment: .center) {
            if let place = player.chosen {
                PlaceControls(place: place, layout: .page)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .glassBackgroundEffect()
            }
        }
    }
}

// MARK: The panel under a game

struct PlacesPanel: View {
    private let player = PlacePlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Places")
                    .font(.title3.weight(.semibold))
                Spacer()
                PlacesRefreshButton()
            }
            .frame(height: 32)

            ScrollView {
                PlacesGrid(layout: .panel)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 300)
            .scrollBounceBehavior(.basedOnSize)

            if let place = player.chosen {
                Divider()
                PlaceControls(place: place, layout: .panel)
            }
        }
        .padding(24)
        .frame(width: 496)
    }
}

/// Asks the PC in use for its places again, and turns while it is being asked.
private struct PlacesRefreshButton: View {
    private let onPC = PlacesOnPC.shared

    var body: some View {
        if let host = HostStore.shared.currentHost, host.pairState == .paired {
            if onPC.isAsking {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button {
                    Task { await onPC.refresh(from: host) }
                } label: {
                    Label("Look again", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Ask \(host.name) for its places again")
            }
        }
    }
}

// MARK: The chosen place

/// How bright the chosen place is, which way it is turned, and putting it up or round the wearer.
struct PlaceControls: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Bindable private var player = PlacePlayer.shared
    private let store = PlaceStore.shared
    let place: Place
    let layout: PlacesLayout

    var body: some View {
        switch layout {
        case .page:
            HStack(spacing: 18) {
                Label("Brightness", systemImage: "sun.max")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                brightness
                    .frame(width: 190)
                Divider()
                    .frame(height: 28)
                Label("Turn", systemImage: "arrow.left.and.right")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                turn
                    .frame(width: 190)
                if showsButton {
                    Divider()
                        .frame(height: 28)
                    button
                }
            }
        case .panel:
            VStack(alignment: .leading, spacing: 12) {
                if VRTest.sessionIsActive {
                    Text("A VR game has your surroundings. \(place.name) comes back with the next game on a screen.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Brightness")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        brightness
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Turn")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        turn
                    }
                }
                if showsButton { button }
            }
        }
    }

    private var brightness: some View {
        Slider(value: $player.brightness, in: 0.1...1)
            .accessibilityLabel("Brightness")
            .help("How bright \(place.name) is drawn")
    }

    private var turn: some View {
        Slider(value: Binding(get: { place.turn }, set: { store.turn(place, to: $0, keep: false) }),
               in: -180...180, step: 5) { editing in
            // Written down once the slider is let go.
            if !editing, let now = player.chosen { store.turn(now, to: now.turn) }
        }
        .accessibilityLabel("Turn")
        .help("Which way in \(place.name) is ahead of you")
    }

    /// One button at most: put the place up when it is not (and is not on its way), or put it
    /// round the wearer when it is.
    private var showsButton: Bool {
        player.isOpen ? place.depth != nil : !VRTest.sessionIsActive && player.loading == nil
    }

    @ViewBuilder
    private var button: some View {
        if player.isOpen {
            Button("Centre on me") { player.recentre() }
                .help("Puts the place round where your head is now. Use it after you sit down or move your seat.")
        } else {
            Button("Show now") {
                Task { await player.show(using: openImmersiveSpace) }
            }
            .help("Put \(place.name) up now. It also comes up when a game starts on a screen.")
        }
    }
}

// MARK: The grid

struct PlacesGrid: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    private let player = PlacePlayer.shared
    private let store = PlaceStore.shared
    private let onPC = PlacesOnPC.shared
    let layout: PlacesLayout

    @State private var choosingFile = false
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var adding = false
    @State private var problem: String?
    @State private var toRemove: Place?
    @State private var toRename: Place?
    @State private var newName = ""

    /// The PC in use, if it is paired: the one to ask for places.
    private var host: TemporaryHost? {
        HostStore.shared.currentHost.flatMap { $0.pairState == .paired ? $0 : nil }
    }

    /// One bubble of the grid.
    private enum Tile: Identifiable {
        case none
        /// A place on the headset; `later` is the PC's copy of it, where that has changed since.
        case here(Place, later: PCPlace?)
        /// A place the PC has and the headset does not.
        case there(PCPlace)
        case add

        var id: String {
            switch self {
            case .none: return "none"
            case .here(let place, _): return place.id
            case .there(let place): return "pc " + place.id
            case .add: return "add"
            }
        }
    }

    /// None, the places here in the order they were added, the PC's others, and the way to add one.
    private var tiles: [Tile] {
        let offered = host == nil ? [] : onPC.places
        var tiles: [Tile] = [.none]
        tiles += store.places.map { place in .here(place, later: offered.first { $0.isLaterVersion(of: place) }) }
        tiles += offered
            .filter { there in !store.places.contains { $0.origin == there.origin || there.isLaterVersion(of: $0) } }
            .map { .there($0) }
        tiles.append(.add)
        return tiles
    }

    /// A row of bubbles; `indented` rows stand half a bubble to the right.
    private struct Row {
        let tiles: [Tile]
        let indented: Bool
    }

    /// The bubbles in rows. In the panel, plain rows. On the page, as the headset lays out its
    /// own grid: rows take turns at one bubble fewer, and the shorter rows stand half a bubble
    /// in, so each bubble sits between the two above it. A handful that fits one row is one
    /// row. How wide the rows are is chosen for the number there is: the fewest rows, then the
    /// last row as full as can be, then rows as even as can be (seven are 3 and 4, eight are
    /// 4 and 4 half a bubble apart, thirteen are 4, 5 and 4).
    private func rows(of tiles: [Tile]) -> [Row] {
        guard layout == .page, tiles.count > layout.across else {
            return stride(from: 0, to: tiles.count, by: layout.across).map {
                Row(tiles: Array(tiles[$0..<min($0 + layout.across, tiles.count)]), indented: false)
            }
        }
        var best: (score: (Int, Int, Int, Int), counts: [Int], shortFirst: Bool)?
        for width in 2...layout.across {
            for shortFirst in [true, false] {
                var counts: [Int] = []
                var left = tiles.count
                while left > 0 {
                    let isShort = (counts.count % 2 == 0) == shortFirst
                    let taken = min(isShort ? width - 1 : width, left)
                    counts.append(taken)
                    left -= taken
                }
                let lastIsShort = ((counts.count - 1) % 2 == 0) == shortFirst
                let empty = (lastIsShort ? width - 1 : width) - (counts.last ?? 0)
                let score = (counts.count, empty, (counts.max() ?? 0) - (counts.min() ?? 0), -width)
                if best == nil || score < best!.score { best = (score, counts, shortFirst) }
            }
        }
        var rows: [Row] = []
        var start = 0
        for (number, count) in (best?.counts ?? []).enumerated() {
            rows.append(Row(tiles: Array(tiles[start..<start + count]), indented: (number % 2 == 0) == (best?.shortFirst ?? true)))
            start += count
        }
        return rows
    }

    var body: some View {
        let tiles = tiles
        VStack(alignment: layout == .page ? .center : .leading, spacing: layout.rowSpacing) {
            // The rows keep their left edges together, so half a bubble in is half a bubble in.
            VStack(alignment: .leading, spacing: layout.rowSpacing) {
                ForEach(Array(rows(of: tiles).enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: layout.spacing) {
                        ForEach(row.tiles) { tile in
                            bubble(for: tile)
                        }
                    }
                    .padding(.leading, row.indented ? (PlaceBubble.outer(layout.bubble) + layout.spacing) / 2 : 0)
                }
            }
            ForEach(notes, id: \.self) { words in
                Text(words)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(layout == .page ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
        .animation(.default, value: tiles.map(\.id))
        .task(id: host?.uuid) {
            if let host { await onPC.refresh(from: host) }
            debugAsk()
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url): add(from: url)
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images, photoLibrary: .shared())
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            addPhoto(item)
        }
        .alert("That picture cannot be a place", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
        .alert("The place did not arrive", isPresented: Binding(get: { onPC.problem != nil }, set: { if !$0 { onPC.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(onPC.problem ?? "")
        }
        .alert("Name", isPresented: Binding(get: { toRename != nil }, set: { if !$0 { toRename = nil } }), presenting: toRename) { place in
            TextField("Name", text: $newName)
            Button("Save") { store.rename(place, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Remove \(toRemove?.name ?? "this place")?",
                            isPresented: Binding(get: { toRemove != nil }, set: { if !$0 { toRemove = nil } }),
                            titleVisibility: .visible, presenting: toRemove) { place in
            Button("Remove", role: .destructive) {
                player.removed(place, dismiss: dismissImmersiveSpace)
                store.remove(place)
            }
            Button("Cancel", role: .cancel) {}
        } message: { place in
            Text(place.origin == nil ? "Its picture is deleted from Pythia. The one you added it from is not touched."
                                     : "It is deleted from this headset. The PC keeps its copy, and it can be downloaded again.")
        }
    }

    // MARK: The bubbles

    @ViewBuilder
    private func bubble(for tile: Tile) -> some View {
        switch tile {
        case .none:
            PlaceTile(layout: layout) {
                Button {
                    player.choose(nil, open: openImmersiveSpace, dismiss: dismissImmersiveSpace)
                } label: {
                    PlaceTileLabel(layout: layout, name: "None", mark: .sign("circle.slash"), isChosen: player.chosenID == nil)
                }
                .accessibilityAddTraits(player.chosenID == nil ? .isSelected : [])
                .help("Your own room, with no place round you")
            }

        case .here(let place, let later):
            let share = later.flatMap { onPC.progress[$0.id] }
            // Being made ready to show: the same ring, for the place coming up whole.
            let readying = player.loading?.id == place.id ? player.loading?.share : nil
            let isChosen = place.id == player.chosenID
            let offer: (word: String, action: () -> Void)? = if let later, share == nil {
                (word: "Update", action: { fetch(later) })
            } else {
                nil
            }
            PlaceTile(layout: layout, caption: share.map { "Updating  \(percent($0))" } ?? (readying == nil ? nil : "Loading"), offer: offer) {
                Button {
                    player.choose(place, open: openImmersiveSpace, dismiss: dismissImmersiveSpace)
                } label: {
                    PlaceTileLabel(layout: layout, name: place.name, image: store.card(for: place), isChosen: isChosen,
                                   progress: share ?? readying)
                }
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                .contextMenu {
                    if let later {
                        if share == nil {
                            Button { fetch(later) } label: { Label("Update (\(later.size))", systemImage: "arrow.down.circle") }
                        } else {
                            Button { onPC.stop(later) } label: { Label("Stop updating", systemImage: "stop.circle") }
                        }
                    }
                    Button {
                        newName = place.name
                        toRename = place
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    Button(role: .destructive) { toRemove = place } label: { Label("Remove", systemImage: "trash") }
                }
            }

        case .there(let place):
            let share = onPC.progress[place.id]
            PlaceTile(layout: layout, caption: share.map { "\(percent($0)) of \(place.size)" } ?? place.size) {
                Button {
                    if share == nil { fetch(place) } else { onPC.stop(place) }
                } label: {
                    PlaceTileLabel(layout: layout, name: place.name, image: onPC.cards[place.id],
                                   mark: share == nil ? nil : .badge("stop.fill"),
                                   isWaiting: true, progress: share)
                }
                .help(share == nil ? "Download \(place.name) from \(host?.name ?? "the PC"): \(place.kind.lowercased()), \(place.size)"
                                   : "Stop the download")
                .accessibilityLabel(share == nil ? "Download \(place.name), \(place.size)" : "Stop downloading \(place.name)")
            }

        case .add:
            PlaceTile(layout: layout, caption: adding ? "Adding" : nil) {
                Menu {
                    Section("A 360-degree picture, twice as wide as it is tall") {
                        Button { choosingFile = true } label: { Label("From Files", systemImage: "folder") }
                        Button { choosingPhoto = true } label: { Label("From Photos", systemImage: "photo.on.rectangle") }
                    }
                } label: {
                    PlaceTileLabel(layout: layout, name: "Add", mark: adding ? .busy : .sign("plus"))
                }
                .disabled(adding)
                .help("Add a 360-degree picture of your own. 14,400 across is as sharp as the headset shows; smaller ones work and look softer.")
            }
        }
    }

    private func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    private func fetch(_ place: PCPlace) {
        guard let host else { return }
        Task { await onPC.download(place, from: host) }
    }

    /// What there is to say under the grid: what a place is, to someone with none, and why the
    /// PC's places are not shown, when they are not.
    private var notes: [String] {
        var notes: [String] = []
        let offered = host == nil ? [] : onPC.places
        if store.places.isEmpty, offered.isEmpty {
            notes.append("A place is a 360-degree picture that surrounds you while you play. Add one of your own with the plus.")
        }
        guard let host else { return notes }
        switch onPC.answer {
        case .asking:
            break
        case .unreachable:
            notes.append("\(host.name) did not answer, so its places are not shown.")
        case .notOffered:
            notes.append("\(host.name) does not offer places. That needs a current Pythia Host on the PC.")
        case .offered(let folder, let places):
            if places.isEmpty {
                notes.append(folder.isEmpty ? "\(host.name) has no places yet."
                                            : "\(host.name) has no places yet. Pictures put in \(folder) on the PC show up here.")
            }
        }
        return notes
    }

    // MARK: Adding a picture

    private func add(from url: URL) {
        adding = true
        Task {
            do {
                try await store.add(pictureAt: url)
            } catch {
                problem = error.localizedDescription
            }
            adding = false
        }
    }

    /// Photos hands over the picture's bytes; they go through a file of our own on the way.
    private func addPhoto(_ item: PhotosPickerItem) {
        adding = true
        Task {
            defer { adding = false }
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                problem = "Photos did not hand that picture over."
                return
            }
            let ending = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            let file = FileManager.default.temporaryDirectory.appending(path: "place-\(UUID().uuidString).\(ending)")
            defer { try? FileManager.default.removeItem(at: file) }
            do {
                try data.write(to: file)
                try await store.add(pictureAt: file, named: "Place \(store.places.count + 1)")
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    /// `-pythia.debug.placeAdd files|photos` opens that chooser a moment after the grid, and
    /// `-pythia.debug.placeAsk rename|remove` asks that of the first place, to see in the
    /// simulator that each comes up over the grid.
    private func debugAsk() {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "pythia.debug.placeAdd") {
        case "files": choosingFile = true
        case "photos": choosingPhoto = true
        default: break
        }
        switch UserDefaults.standard.string(forKey: "pythia.debug.placeAsk") {
        case "rename":
            newName = store.places.first?.name ?? ""
            toRename = store.places.first
        case "remove":
            toRemove = store.places.first
        default: break
        }
        #endif
    }
}

/// A bubble with its name, and under them, where there is something to say, one line: how
/// far its fetch has got, how large it is, or the button for its update.
private struct PlaceTile<Content: View>: View {
    let layout: PlacesLayout
    var caption: String?
    /// A small button in the caption's place: its word and what it does.
    var offer: (word: String, action: () -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 3) {
            content
                .buttonStyle(BubbleButtonStyle())
            if let offer {
                Button(offer.word, action: offer.action)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            } else if let caption {
                Text(caption)
                    .font(layout.captionFont)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(width: PlaceBubble.outer(layout.bubble))
    }
}

/// What is pressed: the bubble and the place's name. A place that is not on the headset yet
/// has a download cloud before its name, as the headset's own grid marks one.
///
/// A look anywhere on it, the name too, lifts the whole of it as one flat piece: it grows from
/// its foot and a deeper shadow comes under the bubble. The system's glow is on the round
/// picture alone. Nothing is lit over the bubble and its name together.
///
/// Everything in the bubble is on one plane. (Its glass, ring and sign once stood a few points
/// in front of the picture, in real depth. Seen from the side, as a window mostly is, parts at
/// different depths slide over each other: the ring left its circle, the dark round moved
/// away under its sign, and what was in front covered names. What must stay in register
/// stays on one plane.)
///
/// A tile with something filling or turning in it does not grow when looked at. The growth is
/// the system's, done outside the app to what the app last drew; a ring that fills (a place
/// loading, a download) and a spinner are drawn again by the app many times a second, and what
/// is drawn again does not take the growth with it. The bubble rose and its ring stayed.
/// Such a tile keeps the glow and stays where it is, so its
/// ring is round its bubble however it is looked at; it lifts again once nothing is filling.
private struct PlaceTileLabel: View {
    let layout: PlacesLayout
    let name: String
    var image: UIImage?
    var mark: PlaceBubble.Mark?
    var isChosen = false
    /// Not on the headset yet.
    var isWaiting = false
    var progress: Double?
    @Namespace private var hover

    var body: some View {
        let group = HoverEffectGroup(id: "tile", in: hover)
        let looked = PlaceBubble.debugLooked == name
        // Nothing in it is being drawn again while it is looked at: see above.
        let lifts = progress == nil && mark != .busy
        let size = layout.bubble
        VStack(spacing: layout == .page ? 6 : 3) {
            PlaceBubble(size: size, image: image, mark: mark, isChosen: isChosen, isWaiting: isWaiting, progress: progress, group: group)
            HStack(spacing: 4) {
                if isWaiting {
                    Image(systemName: "icloud.and.arrow.down")
                        .imageScale(.small)
                }
                Text(name)
                    .lineLimit(1)
            }
            .font(layout.nameFont.weight(isChosen ? .semibold : .medium))
            .foregroundStyle(isWaiting ? .secondary : .primary)
            .frame(width: PlaceBubble.outer(size) + 12)
        }
        .frame(width: PlaceBubble.outer(size))
        .contentShape(Rectangle())
        // Looked at, the bubble and its name come forward together, from the foot: nothing
        // under the tile is covered, and nothing in it moves against anything else in it.
        .scaleEffect(looked && lifts ? PlaceBubble.grows : 1, anchor: .bottom)
        .hoverEffect(in: group) { effect, active, _ in
            effect.animation(PlaceBubble.comesForward) { $0.scaleEffect(active && !looked && lifts ? PlaceBubble.grows : 1, anchor: .bottom) }
        }
        // The shadow it throws once it has left the window. On the window, so it stays where
        // it is while the bubble rises.
        .background(alignment: .top) {
            Circle()
                .fill(RadialGradient(colors: [.black.opacity(0.5), .black.opacity(0.28), .clear], center: .center,
                                     startRadius: size * 0.3, endRadius: size * 0.62))
                .frame(width: size * 1.24, height: size * 1.24)
                .offset(y: PlaceBubble.outer(size) / 2 + size * 0.07 - size * 0.62)
                .opacity(looked && lifts ? 1 : 0)
                .hoverEffect(in: group) { effect, active, _ in
                    effect.animation(PlaceBubble.comesForward) { $0.opacity((active || looked) && lifts ? 1 : 0) }
                }
                .allowsHitTesting(false)
        }
        // A tile that stops lifting, or starts to again, is made anew: the wearer is usually
        // looking at it at that moment (it was just pressed), and the growth already given to
        // the old one is not left on it with a ring that has none.
        .id(lifts)
    }
}

/// No highlight of its own. The plain style lights everything a button holds as one rounded
/// shape, here the bubble and its name together; the bubble answers a look by itself. Pressed,
/// the tile gives a little.
private struct BubbleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// A place as a bubble: what is ahead in it, in a round of glass. Round it, a ring: whole for
/// the chosen place, and filling for one that is being fetched.
private struct PlaceBubble: View {
    enum Mark: Equatable {
        /// A sign in the bubble's own place: no place, or a new one.
        case sign(String)
        /// A small disc over the picture: stop this fetch.
        case badge(String)
        case busy
    }

    /// The bubble with room for the ring round it.
    static func outer(_ size: CGFloat) -> CGFloat { size + 2 * gap(size) }
    private static func gap(_ size: CGFloat) -> CGFloat { size > 100 ? 9 : 7 }

    /// How much larger a tile is while it is looked at.
    static let grows: CGFloat = 1.07
    static let comesForward = Animation.spring(duration: 0.35, bounce: 0.3)

    /// `-pythia.debug.bubbleLooked <name>` draws that place's tile as it is while looked at
    /// (the simulator has no eyes; the system's own glow is not part of it).
    static var debugLooked: String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "pythia.debug.bubbleLooked")
        #else
        nil
        #endif
    }

    let size: CGFloat
    let image: UIImage?
    let mark: Mark?
    let isChosen: Bool
    let isWaiting: Bool
    let progress: Double?
    /// What answers a look at the tile.
    let group: HoverEffectGroup

    var body: some View {
        let line: CGFloat = size > 100 ? 3.5 : 3
        ZStack {
            picture
                .frame(width: size, height: size)
                // A round of glass: darker towards its edge, with light from above.
                .overlay {
                    RadialGradient(colors: [.clear, .black.opacity(0.28)], center: .center,
                                   startRadius: size * 0.3, endRadius: size * 0.52)
                }
                .overlay {
                    LinearGradient(colors: [.white.opacity(0.26), .clear], startPoint: .top, endPoint: .center)
                        .blendMode(.plusLighter)
                }
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.08), .white.opacity(0.3)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                }
                .overlay { sign }
                // The eyes: the system's own glow, on the round picture and nowhere else.
                .contentShape(.hoverEffect, Circle())
                .hoverEffect(.highlight, in: group)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 5)

            if let progress {
                Circle()
                    .stroke(.white.opacity(0.22), lineWidth: line)
                    .padding(line / 2)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, progress)))
                    .stroke(.white, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(line / 2)
                    .animation(.linear(duration: 0.2), value: progress)
            } else if isChosen {
                Circle()
                    .stroke(.white, lineWidth: line - 1)
                    .padding(line / 2)
            }
        }
        .frame(width: Self.outer(size), height: Self.outer(size))
    }

    @ViewBuilder
    private var picture: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .saturation(isWaiting ? 0.35 : 1)
                .opacity(isWaiting ? 0.55 : 1)
        } else {
            Rectangle().fill(.black.opacity(isWaiting ? 0.2 : 0.3))
        }
    }

    @ViewBuilder
    private var sign: some View {
        switch mark {
        case .sign(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.26, weight: .light))
                .foregroundStyle(.secondary)
        case .badge(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.1, weight: .semibold))
                .frame(width: size * 0.28, height: size * 0.28)
                .background(.regularMaterial, in: Circle())
        case .busy:
            ProgressView()
        case nil:
            EmptyView()
        }
    }
}
