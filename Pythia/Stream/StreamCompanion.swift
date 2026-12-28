//
//  StreamCompanion.swift
//  Pythia
//
//  What a stream screen keeps beside the picture, in one place: the stream's seconds in numbers
//  for the performance readout, the data rate and its adjusting, how a Steam Controller reaches
//  the PC, and the cover that keeps the desktop out of sight round a game started through a
//  launcher. The iPhone app's stream screen is built on it.
//
//  The Vision Pro app's stream screen (StreamScreen.swift) came first and holds the same things
//  as its own state, with the same rules; it has not been moved over to this yet.
//

import SwiftUI

@MainActor
@Observable
final class StreamCompanion {
    let config: StreamConfiguration
    let sessionID: String
    @ObservationIgnored private let store: HostStore
    /// False where nothing is connected (a simulator's stand-in stream): the PC is not asked anything.
    @ObservationIgnored private let connects: Bool

    var status: StreamStatus = .starting("Connecting")
    var connectionPoor = false
    var controllerNote = ""

    /// The stream's latest second, and the session's running totals, for the performance readout.
    private(set) var latest: StreamFigures?
    private(set) var lostThisSession = 0
    private(set) var shownThisSession = 0
    /// The data rate in words, for the performance readout and the test log.
    private(set) var rateNote = ""
    /// How a Steam Controller reaches this PC. `.some(nil)` means asked, and it goes as a pad.
    private(set) var controllerRoute: HostStore.SteamControllerLink?? = nil
    /// What stands between the player and the PC's picture, for a game the PC reports on.
    private(set) var cover: GameCover = .none
    /// Said when the PC's screen is not the size the picture was asked for in, so the picture
    /// has bars: the PC is showing its own monitor, or something on it set another size.
    private(set) var screenNote = ""

    /// Adjusts the data rate while playing. Nil until the PC says it can, and again if it stops answering.
    private var governor: RateGovernor?
    private var rateChangePending = false
    /// Set when the player asks to see the PC's screen while the game is still starting.
    private var revealRequested = false

    init(config: StreamConfiguration, sessionID: String, store: HostStore, connects: Bool = true) {
        self.config = config
        self.sessionID = sessionID
        self.store = store
        self.connects = connects
    }

    /// The game this session is for, where the PC reports on it.
    var game: HostStore.SessionGame? { store.sessionGames[sessionID] }

    private var host: TemporaryHost? { store.host(forAddress: config.host) }

    /// The screen calls this when the stream's state changes.
    func statusChanged() {
        guard status == .running else { return }
        if let appID = config.appID, let address = config.host {
            store.markPlayed(appID: appID, hostAddress: address)
        }
        Task { await startAdjustingRate() }
        Task { await chooseControllerRoute() }
        Task { await checkScreen() }
    }

    /// Once the picture is up: whether the PC made its screen the size that was asked for. Where
    /// it did not (it is showing its own monitor, which stays the size it is), the picture has
    /// bars, and that is said so that nobody looks for the fault here.
    private func checkScreen() async {
        guard connects, let host, let screen = await store.hostScreen(on: host), screen.width > 0 else { return }
        if screen.width != Int(config.width) || screen.height != Int(config.height) {
            screenNote = "\(host.name)'s screen is \(String(screen.width)) × \(String(screen.height)), not the \(String(config.width)) × \(String(config.height)) asked for, so the picture has bars."
        } else {
            screenNote = ""
        }
        TestLog.send("SCREEN\nasked for \(config.width)x\(config.height); the PC's screen is \(screen.width)x\(screen.height)", toHostAt: config.host)
    }

    /// Show the PC's screen though the game is not up yet.
    func reveal() {
        revealRequested = true
        cover = .none
    }

    // MARK: Performance readout

    /// What the readout shows right now. Nil before the first second of the stream has been
    /// counted, and while the game is covered.
    var reading: PerformanceReading? {
        guard let latest, cover == .none, status == .running || !connects else { return nil }
        return PerformanceReading(figures: latest,
                                  width: Int(config.width), height: Int(config.height),
                                  askedFrameRate: Int(config.frameRate),
                                  rateLimit: governor?.rate ?? Int(config.bitRate),
                                  rateCeiling: Int(config.bitRate),
                                  rateNote: rateNote,
                                  lostThisSession: lostThisSession, shownThisSession: shownThisSession,
                                  connectionPoor: connectionPoor,
                                  controllerNote: controllerNote)
    }

    /// One finished second of the stream: keep it for the readout, then see to the data rate.
    func took(_ figures: StreamFigures) {
        latest = figures
        lostThisSession += Int(figures.lostFrames)
        shownThisSession += Int(figures.shownFrames)
        adjustRate(after: figures)
    }

    // MARK: Steam Controller

    /// Once the stream is up: ask the PC whether it can present a virtual Steam Controller.
    /// Until this has an answer the controller is not announced to the PC at all, so that a PC
    /// that can never sees it as an ordinary pad first.
    private func chooseControllerRoute() async {
        guard controllerRoute == nil else { return }
        guard connects, let host else {
            controllerRoute = .some(nil)
            return
        }
        controllerRoute = .some(await store.steamControllerLink(on: host))
    }

    // MARK: Data rate

    /// Once the picture is up: ask the PC whether it can change the data rate while playing,
    /// and start adjusting if it can.
    private func startAdjustingRate() async {
        let set = Int(config.bitRate)
        guard governor == nil, connects, let host else { return }
        let adaptive = UserDefaults.standard.object(forKey: StreamSettings.Keys.adaptiveRate) as? Bool ?? true
        guard adaptive else {
            rateNote = "\(Self.mbps(set)), fixed"
            return
        }
        guard let answer = await store.streamRate(on: host), answer.live else {
            rateNote = "\(Self.mbps(set)), fixed (this PC cannot change it while playing)"
            return
        }
        governor = RateGovernor(ceiling: set)
        rateNote = "\(Self.mbps(set)), adjusting"
    }

    /// Let the governor decide, and ask the PC if it wants a change.
    private func adjustRate(after figures: StreamFigures) {
        guard var current = governor, !rateChangePending else { return }
        let change = current.step(lostFrames: figures.lostFrames, shownFrames: figures.shownFrames)
        governor = current
        guard let change, let host else { return }
        rateChangePending = true
        let ceiling = current.ceiling
        let held = current.holding
        Task {
            let answer = await store.streamRate(on: host, ask: change)
            rateChangePending = false
            if answer?.live == true {
                rateNote = held ? "\(Self.mbps(change)), held: lowering it did not stop the loss"
                         : change == ceiling ? "\(Self.mbps(change)), adjusting"
                                             : "\(Self.mbps(change)) of \(Self.mbps(ceiling)), adjusting"
            } else {
                // The PC stopped answering or cannot do it after all: leave the stream alone.
                governor = nil
                rateNote = "\(Self.mbps(change)), no longer adjusting (the PC did not answer)"
            }
        }
    }

    private static func mbps(_ kbps: Int) -> String {
        kbps % 1000 == 0 ? "\(kbps / 1000) Mbps" : String(format: "%.1f Mbps", Double(kbps) / 1000)
    }

    // MARK: The launch cover

    /// Keeps the desktop out of sight around a game the PC starts through a launcher: covered
    /// until the PC says the game is up, and again once it has gone. Does nothing for other apps
    /// or PCs that do not report this. Runs for as long as the screen is up.
    func watchGame() async {
        guard let game else { return }
        #if DEBUG
        if StandInPicture.image != nil { status = .running; return }
        #endif
        if game.freshLaunch { cover = .starting }
        guard connects, let host else { return }

        var hasRun = !game.freshLaunch
        var unanswered = 0
        var pictureSince: ContinuousClock.Instant?
        var nothingReportedSince: ContinuousClock.Instant?
        let clock = ContinuousClock()

        while !Task.isCancelled {
            // Often while covered, so the game shows as soon as it is up.
            guard (try? await Task.sleep(for: .milliseconds(cover == .none ? 1500 : 500))) != nil else { return }
            guard status.showsPicture else { continue }
            if status == .running, pictureSince == nil { pictureSince = clock.now }

            guard let state = await store.gameState(on: host) else {
                // The PC cannot say right now. Give up after a while and show the picture.
                unanswered += 1
                if unanswered >= 8, cover == .starting { cover = .none }
                continue
            }
            unanswered = 0
            nothingReportedSince = state == "none" ? (nothingReportedSince ?? clock.now) : nil

            switch state {
            case "running":
                hasRun = true
                revealRequested = false
                cover = .none
            case "ended":
                cover = .closed
            default:
                // "starting", or "none" before the PC's tray app has spoken.
                cover = revealRequested ? .none : (hasRun ? .waiting : .starting)
            }

            // Never hold the cover up for good: a game that needs a click in a launcher, or a
            // PC whose tray app is not running, would otherwise leave nothing to look at.
            if cover == .starting, let pictureSince {
                let silent = nothingReportedSince.map { clock.now - $0 > GameCover.silenceLimit } ?? false
                if silent || clock.now - pictureSince > GameCover.startLimit {
                    NSLog("[Pythia] lifting the launch cover: %@", silent ? "the PC reported nothing" : "time limit")
                    revealRequested = true
                    cover = .none
                }
            }
        }
    }

    // MARK: For pictures

    /// `-pythia.debug.sampleFigures YES|BAD` feeds the performance readout made-up seconds, a good
    /// connection or a struggling one, so it can be looked at without a PC (use with `fakeStream`).
    /// `-pythia.debug.coverState none|starting|waiting|closed` puts that cover up, or none.
    func runDebugSamples() async {
        #if DEBUG
        if let word = UserDefaults.standard.string(forKey: "pythia.debug.coverState") {
            // (after the watch has put its own up)
            try? await Task.sleep(for: .milliseconds(300))
            cover = word == "none" ? .none : word == "waiting" ? .waiting : word == "closed" ? .closed : .starting
        }
        guard let kind = UserDefaults.standard.string(forKey: "pythia.debug.sampleFigures") else { return }
        let bad = kind == "BAD"
        var second = 0.0
        while (try? await Task.sleep(for: .seconds(1))) != nil {
            second += 1
            let lost = bad ? Double(Int(second) % 4) : 0
            var figures = StreamFigures(windowEnd: second, shownFrames: (bad ? 47 : 60) - lost, lostFrames: lost)
            let limit = Double(governor?.rate ?? Int(config.bitRate))
            figures.videoKbps = limit * (0.66 + second.truncatingRemainder(dividingBy: 5) * 0.02)
            figures.networkMs = bad ? 34 : 3
            figures.networkVarianceMs = bad ? 12 : 1
            figures.pc = .init(least: 2.0, most: bad ? 21.5 : 3.4, average: bad ? 6.8 : 2.5)
            figures.codec = "HEVC"
            figures.playingFor = 754 + second
            if bad {
                if governor == nil {
                    var held = RateGovernor(ceiling: Int(config.bitRate))
                    _ = held.step(lostFrames: 3, shownFrames: 57)
                    _ = held.step(lostFrames: 3, shownFrames: 57)
                    governor = held
                }
                rateNote = "\(Self.mbps(governor?.rate ?? 0)) of \(Self.mbps(Int(config.bitRate))), adjusting"
                connectionPoor = true
                controllerNote = "As an Xbox-style pad"
            } else {
                rateNote = "\(Self.mbps(Int(config.bitRate))), adjusting"
                controllerNote = StreamControllerView.controllerLine("as itself (sample), 250 reports a second")
            }
            latest = figures
            lostThisSession += Int(lost)
            shownThisSession += Int(figures.shownFrames)
        }
        #endif
    }
}
