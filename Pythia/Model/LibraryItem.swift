//
//  LibraryItem.swift
//  Pythia
//
//  What the library shows for one game, and the per-device state kept about
//  it: when it was last played here and whether it is hidden.
//

import SwiftUI

struct LibraryItem: Identifiable {
    /// Stable across cover and name changes when the PC sends a UUID (Apollo
    /// does). Falls back to the host's numeric app id, which Sunshine derives
    /// from the name and cover.
    let id: String
    let title: String
    let cover: UIImage?
    let lastPlayed: Date?
    let isRunning: Bool
    /// The PC marks this entry as a game (an Apollo fork does, for the games its tray app
    /// publishes). False for entries made by hand, such as Desktop, and on PCs that mark nothing.
    let isGame: Bool
    /// The host app this item launches. Nil only for sample data.
    let app: TemporaryApp?
    /// A game added to Steam by hand (a Steam shortcut), as the PC's tray app marks it.
    var isNonSteam = false
    /// In the owner's Favorites collection in Steam.
    var isFavorite = false
    /// A VR game, as the PC reports it from Steam. Nil: not one, or the PC does not say.
    var vr: VRKind? = nil
    /// Steam's number for the game (a shortcut's is its 32-bit id), where the PC says. It is
    /// what Steam's own Hidden collection goes by.
    var steamID: Int64? = nil
}

/// The orders the library's rows come in.
enum LibrarySort {
    case recent
    case name
}

extension TemporaryApp {
    /// The key Pythia files this app's local state under.
    var libraryKey: String {
        if let uuid, !uuid.isEmpty { return uuid }
        return id
    }
}

extension HostStore {
    /// Every visible game on a host, in the chosen order, optionally narrowed
    /// by a search. Entries the PC does not mark as games (Desktop and the like)
    /// are left out, unless a search asks for them by name, `everything` is set,
    /// or the PC marks nothing as a game.
    func library(for host: TemporaryHost, sort: LibrarySort = .recent, search: String = "", everything: Bool = false) -> [LibraryItem] {
        let hiding = hiddenState(on: host)
        var items = allItems(for: host).filter { !hiding.hides($0) }
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            items = items.filter { $0.title.localizedCaseInsensitiveContains(query) }
        } else if !everything, items.contains(where: \.isGame) {
            items = items.filter(\.isGame)
        }
        switch sort {
        case .recent: return items.sorted(by: LibraryItem.recentFirst)
        case .name: return items.sorted(by: LibraryItem.byName)
        }
    }

    /// One of the PC's own entries that is not a game, by any of the names it goes by: the
    /// desktop, or Steam's Big Picture mode. Found whether or not it is hidden from the rows,
    /// since it has a button of its own.
    func entry(named names: [String], on host: TemporaryHost) -> LibraryItem? {
        let entries = allItems(for: host).filter { !$0.isGame }
        for name in names {
            if let match = entries.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
                return match
            }
        }
        return nil
    }

    /// The installed games hidden on this host, here or in Steam, by name.
    func hiddenGames(for host: TemporaryHost) -> [LibraryItem] {
        let hiding = hiddenState(on: host)
        return allItems(for: host).filter { hiding.hides($0) }.sorted(by: LibraryItem.byName)
    }

    private func allItems(for host: TemporaryHost) -> [LibraryItem] {
        _ = artRevision
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "pythia.debug.sampleLibrary") {
            return SampleLibrary.items
        }
        #endif
        let playedOnPC = playedOnPCByHost[host.uuid] ?? [:]
        let favorites = favoritesByHost[host.uuid] ?? []
        return host.appList.elements.map { app in
            // Played from here, or on the PC itself as Steam records it: whichever is later.
            let here = UserDefaults.standard.object(forKey: Self.playedKey(app.libraryKey, host)) as? Date
            let onPC = app.source.flatMap { playedOnPC[$0] }
            return LibraryItem(id: app.libraryKey,
                        title: app.name,
                        cover: coverImage(for: app),
                        lastPlayed: [here, onPC].compactMap { $0 }.max(),
                        isRunning: host.currentGame == app.id,
                        isGame: !(app.source ?? "").isEmpty,
                        app: app,
                        isNonSteam: (app.source ?? "").hasPrefix("steam:shortcut:"),
                        // The marker ends in Steam's number for the game: "steam:620", "steam:shortcut:3340853043".
                        isFavorite: (app.source?.split(separator: ":").last).flatMap { Int64($0) }.map(favorites.contains) ?? false,
                        vr: vrKind(for: app, on: host),
                        steamID: (app.source?.split(separator: ":").last).flatMap { Int64($0) })
        }
    }

    // MARK: Hidden games

    /// What is hidden on a PC: what the wearer hid here, what Steam's own Hidden collection
    /// holds, and which of Steam's the wearer chose to see here all the same.
    struct HiddenState {
        /// Hidden here: an installed game's own id, or "steam:" and Steam's number for it.
        let here: Set<String>
        /// Hidden in Steam, by Steam's number.
        let inSteam: Set<Int64>
        /// Hidden in Steam and shown here all the same: "steam:" and Steam's number.
        let shownHere: Set<String>

        static func key(_ steamID: Int64) -> String { "steam:\(steamID)" }

        func hides(_ item: LibraryItem) -> Bool {
            if here.contains(item.id) { return true }
            guard let id = item.steamID else { return false }
            return hides(steamID: id)
        }

        func hides(_ game: HostStore.OwnedGame) -> Bool { hides(steamID: Int64(game.id)) }

        private func hides(steamID id: Int64) -> Bool {
            let key = Self.key(id)
            return here.contains(key) || (inSteam.contains(id) && !shownHere.contains(key))
        }
    }

    /// Read once for a whole list, not once for each game in it.
    func hiddenState(on host: TemporaryHost) -> HiddenState {
        _ = artRevision
        return HiddenState(here: hiddenKeys(on: host), inSteam: steamHidden(for: host), shownHere: shownKeys(on: host))
    }

    /// Hidden in Steam itself (and so hidden here, unless shown here all the same).
    func isHiddenInSteam(_ entry: LibraryEntry, on host: TemporaryHost) -> Bool {
        let inSteam = steamHidden(for: host)
        switch entry {
        case .installed(let item): return item.steamID.map(inSteam.contains) ?? false
        case .owned(let game): return inSteam.contains(Int64(game.id))
        }
    }

    func hide(_ item: LibraryItem, on host: TemporaryHost) {
        setHidden(true, id: item.id, steamID: item.steamID, on: host)
    }

    func hide(_ game: OwnedGame, on host: TemporaryHost) {
        setHidden(true, id: nil, steamID: Int64(game.id), on: host)
    }

    func unhide(_ item: LibraryItem, on host: TemporaryHost) {
        setHidden(false, id: item.id, steamID: item.steamID, on: host)
    }

    func unhide(_ game: OwnedGame, on host: TemporaryHost) {
        setHidden(false, id: nil, steamID: Int64(game.id), on: host)
    }

    /// Hides a game here, or shows it again. A game that Steam hides is shown by noting that
    /// it is wanted here all the same, and hidden again by dropping that note: Steam's own
    /// list is never changed from here.
    private func setHidden(_ hide: Bool, id: String?, steamID: Int64?, on host: TemporaryHost) {
        var here = hiddenKeys(on: host)
        var shown = shownKeys(on: host)
        let steamKey = steamID.map(HiddenState.key)
        let inSteam = steamID.map(steamHidden(for: host).contains) ?? false
        if hide {
            if let steamKey { shown.remove(steamKey) }
            // Steam hides it already: nothing more to note. Otherwise by its own id, or by
            // Steam's number for a game that is not installed (it has no id of its own yet).
            if !inSteam {
                if let id { here.insert(id) } else if let steamKey { here.insert(steamKey) }
            }
        } else {
            if let id { here.remove(id) }
            if let steamKey {
                here.remove(steamKey)
                if inSteam { shown.insert(steamKey) }
            }
        }
        UserDefaults.standard.set(here.sorted(), forKey: Self.hiddenKey(host))
        UserDefaults.standard.set(shown.sorted(), forKey: Self.shownKey(host))
        // Written out now: the app closed within a few seconds of a hide has been seen to forget it.
        UserDefaults.standard.synchronize()
        bumpLibrary()
    }

    /// Whether this game is hidden on this PC: here, or in Steam.
    func isHidden(_ item: LibraryItem, on host: TemporaryHost) -> Bool {
        hiddenState(on: host).hides(item)
    }

    private func shownKeys(on host: TemporaryHost) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.shownKey(host)) ?? [])
    }

    private static func shownKey(_ host: TemporaryHost) -> String {
        "pythia.shown.\(host.uuid)"
    }

    private func hiddenKeys(on host: TemporaryHost) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.hiddenKey(host)) ?? [])
    }

    private static func hiddenKey(_ host: TemporaryHost) -> String {
        "pythia.hidden.\(host.uuid)"
    }

    // MARK: Recently played

    func markPlayed(_ app: TemporaryApp) {
        guard let host = app.host() else { return }
        UserDefaults.standard.set(Date(), forKey: Self.playedKey(app.libraryKey, host))
        bumpLibrary()
    }

    /// Records a play for the app a running stream belongs to.
    func markPlayed(appID: String, hostAddress: String) {
        guard let host = host(forAddress: hostAddress),
              let app = host.appList.first(where: { $0.id == appID }) else {
            return
        }
        markPlayed(app)
    }

    private static func playedKey(_ key: String, _ host: TemporaryHost) -> String {
        "pythia.played.\(host.uuid).\(key)"
    }
}

extension LibraryItem {
    static func recentFirst(_ a: LibraryItem, _ b: LibraryItem) -> Bool {
        if a.isRunning != b.isRunning { return a.isRunning }
        switch (a.lastPlayed, b.lastPlayed) {
        case let (x?, y?): return x > y
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return byName(a, b)
        }
    }

    static func byName(_ a: LibraryItem, _ b: LibraryItem) -> Bool {
        a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }
}

#if DEBUG
/// Invented titles with generated covers, for judging layouts with a full
/// shelf. Enabled with `-pythia.debug.sampleLibrary YES`.
enum SampleLibrary {
    /// `-pythia.debug.sampleArt <folder>`: real games' names and art in place of the drawn ones,
    /// for pictures of the app that others will see. The folder has `games.txt`, a game to a
    /// line in the order they were played ("Name", or "Name|vr" for one that needs a headset),
    /// and by the line's number from 0 its cover `0.cover.jpg` and its banner `0.wide.jpg`
    /// (with the name to lay over it, `0.logo.png`).
    /// (The simulator can read the Mac's files. The app carries none of this art.)
    private static let artFolder = UserDefaults.standard.string(forKey: "pythia.debug.sampleArt").map { URL(fileURLWithPath: $0) }
    private static let named: [(title: String, vr: Bool)]? = {
        guard let list = artFolder.flatMap({ try? String(contentsOf: $0.appendingPathComponent("games.txt"), encoding: .utf8) }) else { return nil }
        return list.split(whereSeparator: \.isNewline).map { line in
            let parts = line.split(separator: "|")
            return (String(parts[0]), parts.count > 1 && parts[1] == "vr")
        }
    }()

    /// The game a made-up VR session is of: the first of `sampleArt` that needs a headset.
    static let vrTitle = named?.first(where: \.vr)?.title ?? "Cinder & Crown"

    /// The banner of a game of `sampleArt`, by the item's id; nil for a drawn one. Its name goes
    /// over it (`0.logo.png`) where Steam keeps the two apart.
    static func wideArt(for id: String) -> HostStore.WideArt? { wide[id] }
    private static let wide: [String: HostStore.WideArt] = {
        guard let artFolder, let named else { return [:] }
        return Dictionary(uniqueKeysWithValues: named.indices.compactMap { index in
            UIImage(contentsOfFile: artFolder.appendingPathComponent("\(index).wide.jpg").path)
                .map { ("sample-\(index)", HostStore.WideArt(
                    banner: $0, logo: UIImage(contentsOfFile: artFolder.appendingPathComponent("\(index).logo.png").path))) }
        })
    }()

    static let titles = named?.map(\.title) ?? [
        "Ashen Tides", "Brightwater Rally", "Cinder & Crown", "Deep Orbit", "Ember Hollow",
        "Fablewind", "Glasshouse Protocol", "Harbor of Echoes", "Ironroot", "Juniper Skies",
        "Kiteline", "Lanternfall", "Midnight Cartographer", "Northbound", "Obsidian Run",
        "Paper Moons", "Quarry", "Riverlight",
    ]

    /// `-pythia.debug.sampleSize 247` makes the stand-in library that many games in all: the
    /// titles above on the PC, and the rest as games owned and not installed, with numbers no
    /// game has and covers that are drawn where a real one's is fetched (OwnedCovers). A
    /// library can hold hundreds of games,
    /// and what the app does with that many nothing shows with fourteen.
    static let standInOwned: [(id: Int, name: String)] = {
        let count = UserDefaults.standard.integer(forKey: "pythia.debug.sampleSize") - titles.count
        guard count > 0 else { return [] }
        let first = ["Amber", "Brass", "Cobalt", "Dusk", "Echo", "Frost", "Gilded", "Hollow", "Iron", "Jade", "Kestrel", "Lumen"]
        let second = ["Harbor", "Citadel: The Long Winter", "Run", "Protocol", "Skies of the Outer Reach", "Drift", "Crown", "Orbit"]
        return (0..<count).map { index in
            (firstStandIn + index, "\(first[index % first.count]) \(second[(index / first.count + index) % second.count]) \(index + 1)")
        }
    }()
    private static let firstStandIn = 9_000_000
    static func isStandIn(_ id: Int) -> Bool { id >= firstStandIn && id < firstStandIn + 100_000 }

    /// The games, then what a PC lists beside them: its desktop, and Steam itself (which the
    /// library offers as Big Picture mode). Neither is marked a game, as on a real PC.
    static let items: [LibraryItem] = games + ["Desktop", "Steam"].map { title in
        LibraryItem(id: "sample-\(title.lowercased())", title: title, cover: nil, lastPlayed: nil,
                    isRunning: false, isGame: false, app: nil)
    }

    private static let games: [LibraryItem] = titles.enumerated().map { index, title in
        LibraryItem(id: "sample-\(index)",
                    title: title,
                    cover: artFolder.flatMap { UIImage(contentsOfFile: $0.appendingPathComponent("\(index).cover.jpg").path) }
                        ?? cover(for: title, index: index),
                    lastPlayed: index < 4 || named != nil ? Date(timeIntervalSinceNow: Double(-3600 * (index + 1) * 7)) : nil,
                    isRunning: false,
                    isGame: true,
                    app: nil,
                    isNonSteam: index % 6 == 5,
                    isFavorite: index % 3 == 1,
                    vr: vr(index),
                    // (Only its VR games have a number: what they are set by, VRGameSettings.)
                    steamID: vr(index) == nil ? nil : Int64(8_000_000 + index))
    }

    private static func vr(_ index: Int) -> VRKind? {
        if let named { return named[index].vr ? .only : nil }
        return index % 7 == 2 ? .only : index % 7 == 4 ? .supported : nil
    }

    private static func cover(for title: String, index: Int) -> UIImage {
        let size = CGSize(width: 400, height: 600)
        let hue = CGFloat((index * 47) % 360) / 360
        let top = UIColor(hue: hue, saturation: 0.62, brightness: 0.78, alpha: 1)
        let bottom = UIColor(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.28, alpha: 1)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor.white.withAlphaComponent(0.12).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: -80 + CGFloat(index * 23 % 200), y: 300, width: 420, height: 420))
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 46, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
            ]
            (title.uppercased() as NSString).draw(in: CGRect(x: 32, y: 40, width: size.width - 64, height: 300), withAttributes: attributes)
        }
    }
}

/// `-pythia.debug.picture <path>` (with `fakeStream`): that picture where a game's would be, on
/// the flat screen, the curved one and the iPhone's.
enum StandInPicture {
    static let image = UserDefaults.standard.string(forKey: "pythia.debug.picture").flatMap { UIImage(contentsOfFile: $0) }
}
#endif
