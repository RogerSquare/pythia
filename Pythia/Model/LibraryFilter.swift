//
//  LibraryFilter.swift
//  Pythia
//
//  What the library holds and how it is narrowed: the kinds of game it can be cut down to,
//  an entry in it (a game on the PC, or one the owner has that is not installed), and the
//  lists each kind lets through. Shared by the Vision Pro app and the iPhone one; how either
//  draws the library is its own (Pythia/Views, PythiaPhone).
//

import Foundation

/// The rows the library can show. Only those with something in them are offered.
/// The kinds of game the whole library can be narrowed to, in the order the Deck has its own.
enum LibraryFilter: String, CaseIterable, Identifiable {
    /// Every game: the ones on the PC, the one played last first, then the ones not installed.
    case all
    case installed
    /// The games in the owner's Favorites collection in Steam.
    case favorites
    /// The VR games, as the PC reports them from Steam.
    case vr
    /// Games the owner has in Steam that are not on this PC.
    case notInstalled
    /// Games added to Steam by hand.
    case nonSteam
    /// Games the wearer has hidden from the library here. They are nowhere else; from here
    /// each goes back with one pinch.
    case hidden

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All Games"
        case .installed: return "Installed"
        case .favorites: return "Favorites"
        case .vr: return "VR"
        case .notInstalled: return "Not Installed"
        case .nonSteam: return "Non-Steam"
        case .hidden: return "Hidden"
        }
    }
}

/// A game in the whole library: one on the PC, or one the owner has that is not installed.
enum LibraryEntry: Identifiable {
    case installed(LibraryItem)
    case owned(HostStore.OwnedGame)

    /// An installed game's own id; "owned-" and Steam's number for one that is not installed.
    var id: String {
        switch self {
        case .installed(let item): return item.id
        case .owned(let game): return game.rowID
        }
    }

    var name: String {
        switch self {
        case .installed(let item): return item.title
        case .owned(let game): return game.name
        }
    }
}

extension HostStore {
    /// What a filter lets through: the games on the PC first, the one played last first, then
    /// the ones not installed.
    func library(for host: TemporaryHost, filter: LibraryFilter) -> [LibraryEntry] {
        let games = library(for: host, sort: .recent)
        // Among the games not installed, the ones on their way come first.
        let all = notInstalled(for: host)
        let owned = all.filter { installState(of: $0, on: host) != nil } + all.filter { installState(of: $0, on: host) == nil }
        let favorites = favoritesByHost[host.uuid] ?? []
        switch filter {
        case .all:
            return games.map { .installed($0) } + owned.map { .owned($0) }
        case .installed:
            return games.map { .installed($0) }
        case .favorites:
            return games.filter(\.isFavorite).map { .installed($0) }
                + owned.filter { favorites.contains(Int64($0.id)) }.map { .owned($0) }
        case .vr:
            return games.filter { $0.vr != nil }.map { .installed($0) }
                + owned.filter { vrKind(steamID: $0.id, on: host) != nil }.map { .owned($0) }
        case .notInstalled:
            return owned.map { .owned($0) }
        case .nonSteam:
            return games.filter(\.isNonSteam).map { .installed($0) }
        case .hidden:
            return hiddenGames(for: host).map { .installed($0) } + hiddenNotInstalled(for: host).map { .owned($0) }
        }
    }

    /// The filters worth showing for a PC, each with how many games it lets through. All
    /// Games always; Installed only where some games are not (otherwise it is the same list);
    /// the others only where they have something in them.
    func libraryFilters(for host: TemporaryHost) -> [(filter: LibraryFilter, count: Int)] {
        // Counted from one building of the lists. (Each kind used to build them for itself,
        // seven times over for a line of numbers; the counts are the ones `library(for:filter:)`
        // would give, kind for kind.)
        let games = library(for: host, sort: .recent)
        let owned = notInstalled(for: host)
        let favorites = favoritesByHost[host.uuid] ?? []
        func counted(_ filter: LibraryFilter) -> Int {
            switch filter {
            case .all: return games.count + owned.count
            case .installed: return games.count
            case .favorites: return games.filter(\.isFavorite).count + owned.filter { favorites.contains(Int64($0.id)) }.count
            case .vr: return games.filter { $0.vr != nil }.count + owned.filter { vrKind(steamID: $0.id, on: host) != nil }.count
            case .notInstalled: return owned.count
            case .nonSteam: return games.filter(\.isNonSteam).count
            case .hidden: return hiddenGames(for: host).count + hiddenNotInstalled(for: host).count
            }
        }
        let all = counted(.all)
        return LibraryFilter.allCases.compactMap { filter in
            let count = filter == .all ? all : counted(filter)
            if filter == .all { return (filter, count) }
            if filter == .installed { return count > 0 && count < all ? (filter, count) : nil }
            return count > 0 ? (filter, count) : nil
        }
    }
}
