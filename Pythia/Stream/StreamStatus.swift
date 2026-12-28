//
//  StreamStatus.swift
//  Pythia
//
//  Where a stream stands, and what covers the PC's picture round a game started through a
//  launcher. Shared by the Vision Pro app's stream screen and the iPhone one.
//

import Foundation

enum StreamStatus: Equatable {
    case starting(String)
    case running
    case failed(String)
    case ended

    /// Connecting or connected: the states in which the PC's picture is, or is about to be, on screen.
    var showsPicture: Bool {
        switch self {
        case .starting, .running: return true
        case .failed, .ended: return false
        }
    }
}

/// What is shown in place of the PC's picture around a game started through a launcher.
enum GameCover: Equatable {
    case none
    /// Launched, not up yet.
    case starting
    /// Was up and has dropped out: restarting itself, or closing.
    case waiting
    /// The PC says the game has gone. The session is about to end.
    case closed

    /// How long the picture may stay covered after the stream is up.
    static let startLimit: Duration = .seconds(90)
    /// How long to wait for the PC to report anything at all.
    static let silenceLimit: Duration = .seconds(12)
}
