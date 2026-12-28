//
//  PCSetup.swift
//  Pythia
//
//  What a gaming PC has said about its own setup, so the headset can say what is
//  still to do there where it would otherwise show nothing. None of it is a
//  setting of this app: it is changed on the PC, in Pythia Host, and the texts
//  here say where. The Steam key in particular never comes near the headset.
//

import Foundation

enum PCSetup: Equatable {
    /// Not asked yet, or the PC did not answer.
    case unknown
    /// The PC answered the library question with something that is not a library: it runs
    /// another streaming program (Sunshine, Apollo as it comes).
    case otherProgram
    /// Pythia Host answered, and its part that knows about Steam (the icon by the clock) has
    /// said nothing since the PC's service started: not running, or from before it reported.
    case notReported
    case reported(Steam)

    struct Steam: Equatable {
        let installed: Bool
        /// Someone has signed in to Steam on the PC.
        let signedIn: Bool
        /// A Steam key is stored on the PC: it is what lists the games not installed.
        let hasKey: Bool
        /// Installed games Steam knows on the PC.
        let games: Int
        /// Games in the account's library. 0 without a key.
        let owned: Int
    }

    /// From the "setup" part of the PC's library answer. An answer without one is a PC that has
    /// not reported.
    init(reported: [String: Any]?) {
        guard let steam = reported?["steam"] as? [String: Any] else {
            self = .notReported
            return
        }
        func flag(_ key: String) -> Bool { (steam[key] as? NSNumber)?.boolValue ?? false }
        func count(_ key: String) -> Int { (steam[key] as? NSNumber)?.intValue ?? 0 }
        self = .reported(Steam(installed: flag("installed"), signedIn: flag("signed_in"), hasKey: flag("key"),
                               games: count("games"), owned: count("owned")))
    }

    /// What is still to do on the PC, the most basic thing first.
    enum ToDo: Equatable {
        case installHost, startCompanion, installSteam, signInToSteam, addSteamKey

        /// One line saying where on the PC it is done.
        func howTo(on pc: String) -> String {
            switch self {
            case .installHost:
                return "Install Pythia Host on \(pc). Games start without it; the Steam library, the desk controls and the Steam Controller need it."
            case .startCompanion:
                return "On \(pc), check that the Pythia Host icon shows by the clock (open Pythia Host from the Start menu if not) and that Pythia Host is up to date."
            case .installSteam:
                return "Install Steam on \(pc) and sign in. Pythia lists the games Steam has there."
            case .signInToSteam:
                return "Sign in to Steam on \(pc)."
            case .addSteamKey:
                return "On \(pc), click the Pythia Host icon by the clock and choose Steam library key…"
            }
        }
    }

    var toDo: ToDo? {
        switch self {
        case .unknown: return nil
        case .otherProgram: return .installHost
        case .notReported: return .startCompanion
        case .reported(let steam):
            if !steam.installed { return .installSteam }
            if !steam.signedIn { return .signInToSteam }
            return steam.hasKey ? nil : .addSteamKey
        }
    }

    #if DEBUG
    /// `-pythia.debug.setup ready|nokey|signedout|nosteam|silent|other`: a PC in that state,
    /// whatever the real one says, to look at each screen without changing a PC.
    static func sample(_ name: String) -> PCSetup? {
        switch name {
        case "ready": return .reported(Steam(installed: true, signedIn: true, hasKey: true, games: 23, owned: 243))
        case "nokey": return .reported(Steam(installed: true, signedIn: true, hasKey: false, games: 23, owned: 0))
        case "signedout": return .reported(Steam(installed: true, signedIn: false, hasKey: false, games: 4, owned: 0))
        case "nosteam": return .reported(Steam(installed: false, signedIn: false, hasKey: false, games: 0, owned: 0))
        case "silent": return .notReported
        case "other": return .otherProgram
        default: return nil
        }
    }
    #endif
}
