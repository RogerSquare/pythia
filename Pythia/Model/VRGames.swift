//
//  VRGames.swift
//  Pythia
//
//  Which of a PC's Steam games are VR games. The PC works it out (SteamVR's own
//  list and Steam's store listing) and sends two lists of Steam's numbers with
//  the library; nothing is looked up from here.
//

import SwiftUI

/// How a game relates to VR, as the PC reports it.
enum VRKind: Equatable {
    /// Only runs in a headset: there is nothing of it to show on a screen.
    case only
    /// Plays in a headset and on a screen.
    case supported

    /// Reads the "vr" part of a PC's library answer.
    static func games(reported: [String: Any]?) -> [Int: VRKind] {
        var games: [Int: VRKind] = [:]
        for id in (reported?["supported"] as? [NSNumber]) ?? [] { games[id.intValue] = .supported }
        for id in (reported?["only"] as? [NSNumber]) ?? [] { games[id.intValue] = .only }
        return games
    }
}

extension HostStore {
    /// Whether a Steam game is a VR game, by Steam's number for it. Nil when it is not, and when
    /// the PC does not say: an older Pythia Host, or another streaming program.
    func vrKind(steamID: Int, on host: TemporaryHost) -> VRKind? {
        #if DEBUG
        if let sample = Self.debugVR { return sample[steamID] }
        #endif
        return vrByHost[host.uuid]?[steamID]
    }

    /// Steam's number for SteamVR itself. Asked for in a game's place, it is SteamVR by itself:
    /// nothing is started into it, and the wearer is in SteamVR's own Home.
    static let steamVRItself = 250820

    /// Whether a PC can open SteamVR by itself. It says so with its library; a PC that says
    /// nothing (an older Pythia Host, another streaming program) cannot.
    func opensSteamVR(on host: TemporaryHost) -> Bool {
        #if DEBUG
        // `-pythia.debug.vrHome YES`: as against a PC that can, for pictures.
        if UserDefaults.standard.bool(forKey: "pythia.debug.vrHome") { return true }
        #endif
        return vrHomeByHost[host.uuid] ?? false
    }

    /// Steam's number for an entry in the PC's app list, when it is one of Steam's own games.
    func steamID(of app: TemporaryApp) -> Int? {
        let prefix = "steam:"
        guard let source = app.source, source.hasPrefix(prefix), !source.hasPrefix("steam:shortcut:") else { return nil }
        return Int(source.dropFirst(prefix.count))
    }

    /// Whether an entry in the PC's app list is a VR game. Only Steam's own games can be: a
    /// program added to Steam by hand has no listing to say so.
    func vrKind(for app: TemporaryApp, on host: TemporaryHost) -> VRKind? {
        guard let id = steamID(of: app) else { return nil }
        return vrKind(steamID: id, on: host)
    }

    #if DEBUG
    /// `-pythia.debug.vr "620980,418650|438100"` marks those Steam games as VR games, the ones
    /// before the bar as headset-only: for simulator pictures against a PC that reports none.
    /// `-pythia.debug.vr none` is a PC with no VR games.
    private static let debugVR: [Int: VRKind]? = {
        guard let text = UserDefaults.standard.string(forKey: "pythia.debug.vr") else { return nil }
        let halves = text.split(separator: "|", omittingEmptySubsequences: false)
        func numbers(_ at: Int) -> [Int] {
            halves.indices.contains(at) ? halves[at].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) } : []
        }
        var games: [Int: VRKind] = [:]
        for id in numbers(1) { games[id] = .supported }
        for id in numbers(0) { games[id] = .only }
        return games
    }()
    #endif
}

/// Marks a VR game on its art.
struct VRBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "visionpro")
            Text("VR")
        }
        .font(.caption.weight(.bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.black.opacity(0.55), in: .capsule)
        .accessibilityHidden(true)
    }
}
