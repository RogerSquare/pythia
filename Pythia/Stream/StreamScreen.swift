//
//  StreamScreen.swift
//  Pythia
//
//  The window a game plays in. Hosts StreamViewController and closes itself
//  when the session ends, handing the user back to the library.
//

import AVFoundation
import SwiftUI

struct StreamScreen: View {
    @Environment(HostStore.self) private var store
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace

    let config: StreamConfiguration
    let sessionID: String

    @State private var status: StreamStatus = .starting("Connecting")
    @AppStorage(StreamSettings.Keys.showStats) private var showStats = false
    @AppStorage(StreamSettings.Keys.statsDetail) private var statsDetail = false
    /// The stream's latest second, and the session's running totals, for the performance readout.
    @State private var latest: StreamFigures?
    @State private var lostThisSession = 0
    @State private var shownThisSession = 0
    @State private var connectionPoor = false
    @State private var controllerNote = ""
    @AppStorage(StreamSettings.Keys.adaptiveRate) private var adaptiveRate = true
    /// Adjusts the data rate while playing. Nil until the PC says it can, and again if it stops answering.
    @State private var governor: RateGovernor?
    /// The data rate in words, for the performance readout and the test log.
    @State private var rateNote = ""
    @State private var rateChangePending = false
    /// How a Steam Controller reaches this PC. `.some(nil)` means asked, and it goes as a pad.
    @State private var controllerRoute: HostStore.SteamControllerLink?? = nil
    /// What stands between the player and the PC's picture, for a game the PC reports on.
    @State private var cover: GameCover = .none
    /// Counts the connections this window has had. A change of screen shape ends one and starts
    /// the next; the count gives each its own stream view.
    @State private var connection = 0
    @State private var stream = StreamHandle()
    /// The shape being changed to, until the picture is back.
    @State private var changingTo: ScreenShape?
    /// Something to tell the player about a change of shape.
    @State private var shapeNote: String?
    /// Flat, or bent around the player. A matter of how the headset draws the picture: the PC
    /// sends the same one either way.
    @AppStorage(StreamSettings.curveKey) private var curveRaw = ScreenCurve.flat.rawValue
    @State private var surfaces = CurvedSurfaces()

    var body: some View {
        ZStack {
            // Everything flat, cut to a window's shape: the window has no glass of its own.
            ZStack {
                if StreamScreen.connects {
                    StreamControllerView(config: config, handle: stream, status: $status, connectionPoor: $connectionPoor,
                                         controllerNote: $controllerNote,
                                         rateNote: rateNote, figures: { took($0) },
                                         controllerRoute: controllerRoute,
                                         surface: surface?.renderer,
                                         surfaceRefused: { curveRefused($0) })
                        .id(connection)
                        .ignoresSafeArea()
                }
                // The stream's own view draws nothing while the picture goes to a curved
                // screen, so black stands in until that screen has a picture to show.
                if !showsCurved, !StreamScreen.connects || curve != .flat {
                    Color.black.ignoresSafeArea()
                    #if DEBUG
                    if let still = StandInPicture.image {
                        Color.clear.overlay { Image(uiImage: still).resizable().scaledToFill() }.clipped()
                    }
                    #endif
                }

                if cover != .none, status.showsPicture, let game = store.sessionGames[sessionID] {
                    GameCoverView(game: game, cover: cover) { revealRequested = true; cover = .none }
                }
            }
            .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: Self.corner, style: .continuous),
                                   displayMode: showsCurved ? .never : .always)
            .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))

            if showsCurved, let surface {
                CurvedScreen(surface: surface, aspect: aspect, curve: curve)
                    .allowsHitTesting(false)
            }

            switch status {
            case .starting(let stage):
                // The cover has its own progress line.
                if cover == .none {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(changingTo.map { "Changing the screen to \($0.name.lowercased()), \($0.ratio)" } ?? stage)
                            .foregroundStyle(.secondary)
                    }
                }
            case .failed(let message):
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                    Text(message)
                        .multilineTextAlignment(.center)
                    Button("Back to library", action: close)
                }
                .padding(40)
                .glassBackgroundEffect()
            case .running:
                EmptyView()
            case .ended:
                Color.clear.onAppear(perform: close)
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .background(WindowShape(aspect: aspect))
        // Hangs fully below the picture so it never covers the game.
        .ornament(attachmentAnchor: .scene(.bottom), contentAlignment: .top) {
            StreamBar(config: config, shape: shape, curve: $curveRaw,
                      canChangeShape: changingTo == nil && (status == .running || !StreamScreen.connects),
                      changeShape: { change(to: $0) }, close: close)
                .padding(.top, 12)
        }
        .alert("Screen shape", isPresented: Binding(get: { shapeNote != nil }, set: { if !$0 { shapeNote = nil } })) {
            Button("OK") { shapeNote = nil }
        } message: {
            Text(shapeNote ?? "")
        }
        // The performance readout, above the picture for the same reason.
        .ornament(visibility: reading == nil ? .hidden : .visible,
                  attachmentAnchor: .scene(.top), contentAlignment: .bottom) {
            if let reading {
                PerformanceStrip(reading: reading, detailed: $statsDetail)
                    .padding(.bottom, 12)
            }
        }
        .persistentSystemOverlays(status == .running && cover == .none ? .hidden : .automatic)
        .onAppear {
            // One window at a time. Done here, not at launch: the system will
            // not close the library while it is the app's only window.
            dismissWindow(id: SceneID.library)
            // (a place needs no way back to the library while a game's window is there)
            PlacePlayer.shared.gameShowing = true
            checkCurveTrial()
            // The place the wearer has chosen to sit in, if any and if it is not up already.
            Task { await PlacePlayer.shared.show(using: openImmersiveSpace) }
        }
        .onChange(of: "\(curveRaw) \(connection)") {
            UserDefaults.standard.set(curve != .flat, forKey: Self.curveOnTrialKey)
        }
        .task(id: showsCurved) { await proveCurve() }
        .onDisappear {
            UserDefaults.standard.set(false, forKey: Self.curveOnTrialKey)
            PlacePlayer.shared.gameShowing = false
            store.endSession(sessionID)
            // Also covers the window's own close button.
            store.showLibrary(using: openWindow)
        }
        .onChange(of: status) { _, newStatus in
            if newStatus == .running, let appID = config.appID, let address = config.host {
                store.markPlayed(appID: appID, hostAddress: address)
            }
            if newStatus == .running {
                Task { await startAdjustingRate() }
                Task { await chooseControllerRoute() }
                let changed = changingTo
                changingTo = nil
                Task { await checkScreen(after: changed) }
            } else if !newStatus.showsPicture {
                changingTo = nil
            }
        }
        .task { await runDebugAutoStop() }
        .task { await runDebugLiveToggle() }
        .task { await runDebugRateSteps() }
        .task { await runDebugSampleFigures() }
        .task { await runDebugShape() }
        .task { await watchGame() }
        .task(id: "\(curve != .flat) \(connection)") { await runDebugPattern() }
        .task { await runDebugCurveSteps() }
    }

    // MARK: Curved screen

    /// The flat picture's corner. A system window's is 46 points, which at the window's first
    /// size rounds away the outer 55 pixels of each corner of a 1080p picture: into the Start
    /// button, the clock, a game's corner readouts. This takes the point off and little else:
    /// the rounding starts 14 pixels from the corner and nothing 5 pixels in from both edges
    /// is lost.
    private static let corner: CGFloat = 12

    private var curve: ScreenCurve { ScreenCurve(rawValue: curveRaw) ?? .flat }

    /// What the curved screen is drawn with for the connection in hand, nil while the screen
    /// is flat. It exists, material and all, before the decoder is given its renderer.
    private var surface: CurvedSurface? {
        curve == .flat ? nil : surfaces.surface(for: connection)
    }

    /// The decoder's frames were refused by the curved screen's renderer and the picture has
    /// gone back to the flat one. Go flat here too, and say so.
    private func curveRefused(_ reason: String) {
        TestLog.send("SCREEN\nthe curved screen's renderer refused a frame: \(reason)", toHostAt: config.host)
        curveRaw = ScreenCurve.flat.rawValue
        shapeNote = "The curved screen could not show the picture, so the screen is flat again."
    }

    /// Set while a stream is up with the curve on and has not yet shown its curved picture for
    /// a few seconds. If the app dies in that time the mark is still there at the next stream,
    /// which then starts flat: a curve that crashes at the start would otherwise crash every
    /// stream, and the only place to turn it off is inside one.
    private static let curveOnTrialKey = "pythia.stream.curveOnTrial"

    private func checkCurveTrial() {
        let defaults = UserDefaults.standard
        var on = curve != .flat
        if defaults.bool(forKey: Self.curveOnTrialKey), on {
            curveRaw = ScreenCurve.flat.rawValue
            on = false
            shapeNote = "The curved screen is off: Pythia closed unexpectedly the last time it was on. You can turn it on again from the screen menu."
        }
        defaults.set(on, forKey: Self.curveOnTrialKey)
    }

    private func proveCurve() async {
        guard showsCurved else { return }
        guard (try? await Task.sleep(for: .seconds(8))) != nil else { return }
        UserDefaults.standard.set(false, forKey: Self.curveOnTrialKey)
    }

    /// Whether the curved screen is what the player sees just now: chosen, and with a picture
    /// to show. Until then the window looks as a flat one does.
    private var showsCurved: Bool {
        curve != .flat && cover == .none && (status == .running || (!StreamScreen.connects && !debugLateCurve))
    }

    /// `-pythia.debug.lateCurve YES` (with `fakeStream`): the made-up picture runs for three
    /// seconds before the curved screen appears, as a real stream's first frames arrive before
    /// the picture is reported up. The headset crashed in that order on 2026-12-19.
    @State private var debugLateCurve = UserDefaults.standard.bool(forKey: "pythia.debug.lateCurve")

    /// `-pythia.debug.curveSteps deep,flat` sets the curve to each in turn, ten seconds apart,
    /// starting six seconds after the picture is up: for seeing the picture move between the
    /// flat layer and the curved screen while a stream runs.
    private func runDebugCurveSteps() async {
        #if DEBUG
        guard let list = UserDefaults.standard.string(forKey: "pythia.debug.curveSteps") else { return }
        while StreamScreen.connects, status != .running || cover != .none {
            guard status.showsPicture, (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
        }
        guard (try? await Task.sleep(for: .seconds(6))) != nil else { return }
        for name in list.split(separator: ",") {
            guard let wanted = ScreenCurve(rawValue: String(name)) else { continue }
            NSLog("[Pythia debug] curve to %@", wanted.rawValue)
            curveRaw = wanted.rawValue
            guard (try? await Task.sleep(for: .seconds(10))) != nil else { return }
        }
        #endif
    }

    /// With `fakeStream` there is no picture, so a made-up one is fed to the curved screen.
    private func runDebugPattern() async {
        #if DEBUG
        guard !StreamScreen.connects, let surface else { return }
        let pattern = CurvedTestPattern()
        pattern.start(on: surface.renderer, aspect: aspect)
        if debugLateCurve {
            NSLog("[Pythia debug] frames are going to the surface renderer; the curved screen appears in 3 s")
            if (try? await Task.sleep(for: .seconds(3))) != nil {
                debugLateCurve = false
                NSLog("[Pythia debug] showing the curved screen now")
            }
        }
        while (try? await Task.sleep(for: .seconds(1))) != nil {}
        pattern.stop()
        #endif
    }

    // MARK: Screen shape

    /// The shape of the picture being asked for.
    private var shape: ScreenShape {
        // The size lives in the session's settings, which SwiftUI does not watch. Every change
        // to it comes with a new connection, which it does.
        _ = connection
        return ScreenShape.closest(toWidth: Int(config.width), height: Int(config.height))
    }

    /// The picture's width over its height.
    private var aspect: CGFloat {
        _ = connection
        return CGFloat(config.width) / CGFloat(config.height)
    }

    /// Changes the PC's screen, and this window, to another shape without closing the game:
    /// leaves the game, and rejoins it asking for the new size. A PC with Pythia's Apollo gives
    /// the game a screen of that size when rejoined. Any other keeps the screen the game was
    /// started on, so there the shape is only noted for the next game.
    private func change(to newShape: ScreenShape) {
        guard changingTo == nil, newShape != shape else { return }
        let size = newShape.size(forHeight: StreamSettings.current.height)
        guard StreamScreen.connects else {
            // No PC in this test mode: only the window and the bar change.
            config.width = Int32(size.width)
            config.height = Int32(size.height)
            connection += 1
            return
        }
        guard status == .running, let host = store.host(forAddress: config.host) else { return }
        changingTo = newShape
        Task {
            let screen = await store.hostScreen(on: host)
            StreamSettings.setShape(newShape, forHost: host.uuid)
            guard let screen, screen.reshapes, screen.width > 0 else {
                changingTo = nil
                shapeNote = screen == nil || screen?.reshapes == false
                    ? "\(host.name) sets the screen's shape when a game starts. \(newShape.name) (\(newShape.ratio)) will be used for the next game you start."
                    : "\(host.name) is showing its own monitor, which keeps its shape. \(newShape.name) (\(newShape.ratio)) will be used for the next game that gets a screen of its own."
                return
            }
            TestLog.send("SCREEN\nchanging from \(config.width)x\(config.height) to \(size.width)x\(size.height) (\(newShape.name)); the PC's screen is \(screen.width)x\(screen.height)",
                         toHostAt: config.host)
            status = .starting("Changing the screen")
            await stream.controller?.stopForRestart()
            // The PC changes its screen only once it has seen this device leave.
            try? await Task.sleep(for: .milliseconds(700))
            config.width = Int32(size.width)
            config.height = Int32(size.height)
            // What belongs to one connection starts over with the next.
            governor = nil
            rateNote = ""
            rateChangePending = false
            controllerRoute = nil
            controllerNote = ""
            latest = nil
            connectionPoor = false
            connection += 1
        }
    }

    /// Once the picture is up: see that the PC's screen is the size asked for. Always written to
    /// the test log; the player is told only after a change of shape they have just made
    /// (`changed`), since a game that always plays at a resolution of its own would otherwise
    /// bring the note up at every start.
    private func checkScreen(after changed: ScreenShape?) async {
        let mine = connection
        guard let host = store.host(forAddress: config.host), let screen = await store.hostScreen(on: host) else { return }
        let asked = "\(config.width)x\(config.height)"
        let shape = changed.map { " (\($0.name))" } ?? ""
        func said(_ screen: HostStore.HostScreen) -> String {
            let now = screen.nowWidth.flatMap { width in screen.nowHeight.map { "\(width)x\($0)" } } ?? "not said"
            return "made for \(screen.width)x\(screen.height), at \(now) now"
        }
        TestLog.send("SCREEN\nasked for \(asked)\(shape); the PC's screen is \(said(screen))", toHostAt: config.host)
        guard screen.width > 0 else { return }

        if screen.width != Int(config.width) || screen.height != Int(config.height) {
            // The PC did not make a screen of the size asked for.
            if changed != nil {
                shapeNote = "\(host.name) kept its screen at \(String(screen.width)) × \(String(screen.height)), so the picture has bars. That happens while another device is watching the same game. Choose \(ScreenShape.closest(toWidth: screen.width, height: screen.height).name) to fill the window again."
            }
            return
        }

        // The screen is the right one. A game can take a few seconds to go back to full screen,
        // and some then put the screen at the resolution in their own settings.
        guard (try? await Task.sleep(for: .seconds(6))) != nil, mine == connection, status == .running,
              let later = await store.hostScreen(on: host), let nowWidth = later.nowWidth, let nowHeight = later.nowHeight,
              nowWidth > 0, nowHeight > 0, mine == connection else { return }
        guard nowWidth != Int(config.width) || nowHeight != Int(config.height) else {
            if later != screen {
                TestLog.send("SCREEN\nsix seconds on, asked for \(asked); the PC's screen is \(said(later))", toHostAt: config.host)
            }
            return
        }
        TestLog.send("SCREEN\nsix seconds on, asked for \(asked); the PC's screen is \(said(later)): something on the PC has set it", toHostAt: config.host)
        if changed != nil, shapeNote == nil {
            shapeNote = "\(host.name)'s screen is at \(String(nowWidth)) × \(String(nowHeight)), not the \(String(config.width)) × \(String(config.height)) asked for, so the picture has bars. A game in full screen sets that itself: choose \(String(config.width)) × \(String(config.height)) in the game's video settings, or close the game and start it again."
        }
    }

    /// `-pythia.debug.shape <classic|tall|standard|ultrawide|superUltrawide>` changes the screen
    /// to that shape six seconds into a session, as the menu in the bar would.
    private func runDebugShape() async {
        #if DEBUG
        guard let name = UserDefaults.standard.string(forKey: "pythia.debug.shape"), let wanted = ScreenShape(rawValue: name) else { return }
        // Six seconds after the picture is up and any launch cover has lifted (the game is on
        // screen); at once where there is no PC to wait for.
        while StreamScreen.connects, status != .running || cover != .none {
            guard status.showsPicture, (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
        }
        guard (try? await Task.sleep(for: .seconds(6))) != nil else { return }
        NSLog("[Pythia debug] changing the screen to %@, status %@", wanted.rawValue, String(describing: status))
        change(to: wanted)
        #endif
    }

    // MARK: Performance readout

    /// What the readout shows right now. Nil while it is switched off, before the first second
    /// of the stream has been counted, and while the game is covered.
    private var reading: PerformanceReading? {
        guard showStats, let latest, cover == .none, status == .running || StreamScreen.sampleFigures != nil else {
            return nil
        }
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

    /// Set when the player asks to see the PC's screen while the game is still starting.
    @State private var revealRequested = false

    // MARK: Steam Controller

    /// Once the stream is up: ask the PC whether it can present a virtual Steam Controller.
    /// Until this has an answer the controller is not announced to the PC at all, so that a PC
    /// that can never sees it as an ordinary pad first.
    private func chooseControllerRoute() async {
        guard controllerRoute == nil else { return }
        guard StreamScreen.connects, let host = store.host(forAddress: config.host) else {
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
        guard governor == nil, StreamScreen.connects, let host = store.host(forAddress: config.host) else { return }
        guard adaptiveRate else {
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

    /// One finished second of the stream: keep it for the readout, then see to the data rate.
    private func took(_ figures: StreamFigures) {
        latest = figures
        lostThisSession += Int(figures.lostFrames)
        shownThisSession += Int(figures.shownFrames)
        adjustRate(after: figures)
    }

    /// Let the governor decide, and ask the PC if it wants a change.
    private func adjustRate(after figures: StreamFigures) {
        guard var current = governor, !rateChangePending else { return }
        let change = current.step(lostFrames: figures.lostFrames, shownFrames: figures.shownFrames)
        governor = current
        guard let change, let host = store.host(forAddress: config.host) else { return }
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

    /// Keeps the desktop out of sight around a game the PC starts through a
    /// launcher: covered until the PC says the game is up, and again once it
    /// has gone. Does nothing for other apps or PCs that do not report this.
    private func watchGame() async {
        guard let game = store.sessionGames[sessionID] else { return }
        #if DEBUG
        if StandInPicture.image != nil { status = .running; return }
        #endif
        if game.freshLaunch { cover = .starting }
        guard StreamScreen.connects, let host = store.host(forAddress: config.host) else { return }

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

    /// `-pythia.debug.liveDeskMonitor on|off` flips the desk monitor 12 seconds
    /// into a session, to check that a change applies while streaming.
    /// `-pythia.debug.rateSteps YES` walks the data rate down and back up during a session,
    /// whatever the network is doing, to see that the PC follows.
    private func runDebugRateSteps() async {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "pythia.debug.rateSteps"),
              let host = store.host(forAddress: config.host) else { return }
        let set = Int(config.bitRate)
        for kbps in [set / 2, set / 4, set] {
            guard (try? await Task.sleep(for: .seconds(10))) != nil else { return }
            let answer = await store.streamRate(on: host, ask: kbps)
            NSLog("[Pythia debug] asked for %d kbps -> live %@, encoder %d kbps", kbps,
                  answer.map { $0.live ? "yes" : "no" } ?? "no answer", answer?.encoderKbps ?? -1)
            rateNote = "\(Self.mbps(kbps)), stepped for a test"
        }
        #endif
    }

    /// `-pythia.debug.sampleFigures YES|BAD` feeds the performance readout made-up seconds, a good
    /// connection or a struggling one, so it can be looked at without a PC (use with `fakeStream`).
    static var sampleFigures: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "pythia.debug.sampleFigures")
        #else
        return nil
        #endif
    }

    private func runDebugSampleFigures() async {
        #if DEBUG
        guard let kind = StreamScreen.sampleFigures else { return }
        let bad = kind == "BAD"
        var second = 0.0
        while (try? await Task.sleep(for: .seconds(1))) != nil {
            second += 1
            let lost = bad ? Double(Int(second) % 4) : 0
            var figures = StreamFigures(windowEnd: second, shownFrames: (bad ? 47 : 60) - lost, lostFrames: lost)
            // Picture data runs at about three quarters of the limit; the rest is error correction and sound.
            let limit = Double(governor?.rate ?? Int(config.bitRate))
            figures.videoKbps = limit * (0.66 + second.truncatingRemainder(dividingBy: 5) * 0.02)
            figures.networkMs = bad ? 34 : 3
            figures.networkVarianceMs = bad ? 12 : 1
            figures.pc = .init(least: 2.0, most: bad ? 21.5 : 3.4, average: bad ? 6.8 : 2.5)
            figures.codec = "HEVC"
            figures.playingFor = 754 + second
            if bad {
                if governor == nil {
                    // Two bad seconds: the adjuster steps the rate down, as it would for real.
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

    private func runDebugLiveToggle() async {
        #if DEBUG
        guard let value = UserDefaults.standard.string(forKey: "pythia.debug.liveDeskMonitor"),
              let host = store.host(forAddress: config.host),
              (try? await Task.sleep(for: .seconds(12))) != nil else { return }
        await store.setHostPolicy(for: host, deskMonitorOn: value == "on")
        NSLog("[Pythia debug] live desk monitor %@ -> %@", value, String(describing: store.hostPolicies[host.uuid]))
        #endif
    }

    /// False only with `-pythia.debug.fakeStream YES`: the stream window opens
    /// and closes as usual but never contacts the PC. For testing window flow.
    static var connects: Bool {
        #if DEBUG
        return !UserDefaults.standard.bool(forKey: "pythia.debug.fakeStream")
        #else
        return true
        #endif
    }

    /// `-pythia.debug.streamSeconds <n>` ends the session after n seconds and
    /// quits the game on the PC, so an unattended test never leaves the PC in
    /// streaming mode.
    private func runDebugAutoStop() async {
        #if DEBUG
        let seconds = UserDefaults.standard.integer(forKey: "pythia.debug.streamSeconds")
        guard seconds > 0 else { return }
        // If the window closed first (the session ended by itself) the task is
        // cancelled: do nothing, and in particular do not quit the game.
        guard (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
        NSLog("[Pythia debug] auto-stopping stream, status %@", String(describing: status))
        let host = store.host(forAddress: config.host)
        close()
        if let host, StreamScreen.connects {
            try? await Task.sleep(for: .seconds(2))
            let ok = await store.quitRunningApp(on: host)
            NSLog("[Pythia debug] quit running app: %@", ok ? "ok" : "failed")
        }
        #endif
    }

    private func close() {
        store.endSession(sessionID)
        if let host = store.host(forAddress: config.host) {
            Task { await store.update(host); store.bumpLibrary() }
        }
        if store.libraryVisible {
            dismissWindow(id: SceneID.stream, value: sessionID)
        } else {
            // The library closes this window as soon as it appears.
            store.sessionToClose = sessionID
            store.showLibrary(using: openWindow)
        }
    }
}

/// The bar under the stream: desk monitor, desk speakers (where the PC has something that acts
/// on that setting), the screen's shape, the performance readout, and leaving the game.
private struct StreamBar: View {
    @Environment(HostStore.self) private var store
    @AppStorage(StreamSettings.Keys.showStats) private var showStats = false
    let config: StreamConfiguration
    let shape: ScreenShape
    @Binding var curve: String
    let canChangeShape: Bool
    let changeShape: (ScreenShape) -> Void
    let close: () -> Void

    var body: some View {
        let host = store.host(forAddress: config.host)
        HStack(spacing: 14) {
            if let host, let policy = store.hostPolicies[host.uuid] {
                Toggle(isOn: Binding(get: { policy.deskMonitorOn },
                                     set: { on in Task { await store.setHostPolicy(for: host, deskMonitorOn: on) } })) {
                    Label("Desk monitor", systemImage: policy.deskMonitorOn ? "display" : "display.trianglebadge.exclamationmark")
                }
                .help(policy.deskMonitorOn ? "The desk monitor stays on" : "The desk monitor is off while you play")
                if store.offersDeskSound(for: host) {
                    Toggle(isOn: Binding(get: { policy.deskAudioOn },
                                         set: { on in Task { await store.setHostPolicy(for: host, deskAudioOn: on) } })) {
                        Label("Desk speakers", systemImage: policy.deskAudioOn ? "speaker.wave.2" : "speaker.slash")
                    }
                    .help(policy.deskAudioOn ? "The desk speakers stay on" : "The desk speakers are muted while you play")
                }
            }
            Menu {
                Picker("Shape", selection: Binding(get: { shape }, set: { changeShape($0) })) {
                    ForEach(ScreenShape.allCases) { choice in
                        let size = choice.size(forHeight: StreamSettings.current.height)
                        // Digits as they are: a number put straight into the text gains a thousands separator.
                        Text("\(choice.name)  \(choice.ratio)  ·  \(String(size.width)) × \(String(size.height))").tag(choice)
                    }
                }
                .pickerStyle(.inline)
                .disabled(!canChangeShape)
                Picker("Curve", selection: $curve) {
                    ForEach(ScreenCurve.allCases) { choice in
                        Text(choice.name).tag(choice.rawValue)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Screen", systemImage: "aspectratio")
            }
            .help("The screen's shape (standard, ultrawide and more) and whether it is flat or curved. The game keeps running.")
            PlaceButton()
            Toggle(isOn: $showStats) {
                Label("Performance", systemImage: "speedometer")
            }
            .help(showStats ? "Hide the performance readout"
                            : "Show frames per second, data rate, delay and lost frames above the game")
            Divider().frame(height: 28)
            Button {
                close()
            } label: {
                Label("Leave", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .help("Back to the library. The game keeps running on the PC.")
            if let host {
                Button(role: .destructive) {
                    close()
                    Task { await store.quitRunningApp(on: host) }
                } label: {
                    Label("Quit game", systemImage: "xmark.circle")
                }
                .help("Close the game on the PC")
            }
        }
        .toggleStyle(.button)
        .labelStyle(.iconOnly)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassBackgroundEffect()
    }
}

/// Shown if the system brings back a stream window we have no session for.
/// It sends the user to the library and closes itself.
struct StaleStreamWindow: View {
    @Environment(HostStore.self) private var store
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    let sessionID: String?

    var body: some View {
        Color.clear
            .onAppear {
                store.showLibrary(using: openWindow)
                if let sessionID {
                    dismissWindow(id: SceneID.stream, value: sessionID)
                } else {
                    dismissWindow(id: SceneID.stream)
                }
            }
    }
}

/// The game's art and one line of what is happening, over the whole stream window.
private struct GameCoverView: View {
    let game: HostStore.SessionGame
    let cover: GameCover
    let reveal: () -> Void

    var body: some View {
        ZStack {
            Color.black
            if let art = game.art {
                // Far out of focus and dim, made so once (BakedArt): asked for as a blur here,
                // it was worked out again for every frame of the spinner over it.
                Image(uiImage: BakedArt.picture(art, for: .launch))
                    .resizable()
                    .scaledToFill()
            }
            VStack(spacing: 22) {
                if let art = game.art {
                    Image(uiImage: art)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 320)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                }
                Text(title)
                    .font(.title)
                if cover != .closed {
                    ProgressView()
                }
                if cover == .starting {
                    Button("Show the PC screen", action: reveal)
                        .padding(.top, 6)
                }
            }
            .padding(40)
        }
        .clipped()
        .ignoresSafeArea()
        // Opaque to the pointer too: nothing reaches the desktop through the cover.
        .contentShape(Rectangle())
    }

    private var title: String {
        switch cover {
        case .closed: return "\(game.name) closed"
        case .waiting: return "One moment"
        default: return "Starting \(game.name)"
        }
    }
}
