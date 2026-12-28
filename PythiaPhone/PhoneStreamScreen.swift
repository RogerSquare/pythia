//
//  PhoneStreamScreen.swift
//  Pythia for iPhone and the Duo
//
//  A game on the phone's screen: the PC's picture filling it, or fitted into it with black
//  round it. The game is played with a controller, so the screen itself sends the PC nothing:
//  a tap on it brings up the game's controls, and they go again by themselves.
//
//  The controls are the phone's own kind: pieces of Liquid Glass at the sizes iOS gives its
//  floating controls, white words and pictures on them, red only for what ends the game. The
//  Duo's screens decided the sizes: it should look like part of the system there. The performance numbers
//  are a small pill at the foot of the screen, not the Vision Pro app's wide strip.
//
//  What goes on beside the picture (the launch cover, the data rate, the performance readout,
//  the Steam Controller's route) is StreamCompanion's, shared with nothing of this screen's look.
//

import SwiftUI

struct PhoneStreamScreen: View {
    @Environment(HostStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    let session: PhoneSession
    let close: () -> Void

    @State private var companion: StreamCompanion?
    @State private var stream = StreamHandle()
    @AppStorage(StreamSettings.Keys.showStats) private var showStats = false
    @State private var barShown = false
    @State private var barTouched = 0
    @State private var quitting = false
    @State private var left = false

    /// The screen the picture is on, in points: all of it, the round corners' part too.
    @State private var screen: CGSize = .zero
    /// How round that screen's corners are, once the system has said.
    @State private var cornerRadius: CGFloat?
    /// To the screen's edges, or all of the picture inside the round corners: see PhonePictureZoom.
    @State private var zoom: PhonePictureZoom = .fill
    /// How far apart the fingers of a pinch have come, as a share of where they began. One with no pinch.
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var pinch: CGFloat = 1
    /// The word shown for a moment after a pinch, and a count that restarts its moment.
    @State private var zoomNote: PhonePictureZoom?
    @State private var zoomNoted = 0

    private var config: StreamConfiguration { session.config }
    private var aspect: CGFloat { CGFloat(config.width) / CGFloat(max(1, config.height)) }

    /// The height of the controls: what iOS gives a floating control that is to be touched.
    private static let controlHeight: CGFloat = 50

    var body: some View {
        ZStack {
            if let companion {
                overlays(companion)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The picture is behind everything, and takes no part in where the rest is put. Drawn
        // to fill the screen it is a hair larger than the screen, and as a layer of the same
        // stack it made the stack so too: the controls then stood partly off the top edge
        // (seen on an open Duo).
        .background {
            GeometryReader { area in
                ZStack {
                    Color.black
                    PhoneScreenCornerReader { cornerRadius = $0 }
                        .allowsHitTesting(false)
                    if let companion { picture(companion, on: area.size) }
                    // The whole screen takes the tap that brings the controls up, and the
                    // pinch: a clear layer of its own, over the picture and under the
                    // controls. Two things a test's own fingers found out (2026-12-27):
                    // the layer the controls are on stops at the system's insets (the Duo's
                    // status column, the strip along the foot), so a finger that came down
                    // there was no part of a pinch; and a layer with one of UIKit's views in
                    // it (the picture's, the corner reader's) takes a tap but never a pinch.
                    Color.clear
                        .contentShape(Rectangle())
                        // (To VoiceOver the picture is one thing, said further up, with these
                        // two as its own actions.)
                        .accessibilityHidden(true)
                        .onTapGesture { toggleBar() }
                        // Fingers apart, the picture to the screen's edges; together, all of
                        // it inside the round corners. It follows the fingers while they
                        // move and settles when they lift.
                        .simultaneousGesture(
                            MagnifyGesture(minimumScaleDelta: 0.02)
                                .updating($pinch) { value, held, _ in held = value.magnification }
                                .onEnded { value in
                                    NSLog("[Pythia] a pinch ended at %.2f", value.magnification)
                                    settle(value.magnification)
                                }
                        )
                }
                .frame(width: area.size.width, height: area.size.height)
                .onChange(of: area.size, initial: true) { _, size in took(screen: size) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: cornerRadius) { reportPicture() }
        .task(id: zoomNoted) {
            guard zoomNote != nil, (try? await Task.sleep(for: .seconds(Self.zoomNoteSeconds))) != nil else { return }
            withAnimation(.easeOut(duration: 0.25)) { zoomNote = nil }
        }
        .statusBarHidden()
        .persistentSystemOverlays(barShown || companion?.status != .running ? .automatic : .hidden)
        .defersSystemGestures(on: .all)
        .preferredColorScheme(.dark)
        .onAppear {
            guard companion == nil else { return }
            PhoneOrientation.set(.landscape)
            companion = StreamCompanion(config: config, sessionID: session.id, store: store, connects: Self.connects)
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "pythia.debug.streamBar") { barShown = true }
            #endif
        }
        // A phone's app goes to the background at the press of a button or the turn of a lock,
        // and iOS then stops its network and its decoder. The stream is ended cleanly first:
        // the game stays running on the PC, and the library has it to go back to. (A call's
        // banner or the Control Centre only make the app inactive, and the game goes on.)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { leave() }
        }
        .task(id: barTouched) {
            // The controls go by themselves once they have been left alone a while.
            guard barShown, !Self.keepsBar, (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            withAnimation(.snappy) { barShown = false }
        }
    }

    /// The PC's picture. It is laid out whole (all of it on the screen, corners not counted)
    /// and drawn larger or smaller from there: grown to the screen's edges, or shrunk until
    /// its corners are inside the screen's round ones. Only the drawing changes size, which
    /// the stream neither knows of nor pays for. Controllers only: a touch is not passed to
    /// the PC as a pointer.
    @ViewBuilder
    private func picture(_ companion: StreamCompanion, on screen: CGSize) -> some View {
        @Bindable var companion = companion
        let whole = PhonePictureGeometry.whole(aspect: aspect, in: screen)
        if Self.connects {
            StreamControllerView(config: config, handle: stream, status: $companion.status,
                                 connectionPoor: $companion.connectionPoor,
                                 controllerNote: $companion.controllerNote,
                                 rateNote: companion.rateNote, figures: { companion.took($0) },
                                 controllerRoute: companion.controllerRoute)
                .frame(width: whole.width, height: whole.height)
                .scaleEffect(drawnScale(on: screen))
                .allowsHitTesting(false)
        } else if let art = Self.standInPicture ?? companion.game?.art {
            // No connection behind it (a simulator's stand-in): the game's art in the
            // picture's place and shape, so that the glass over it has something to be glass
            // over and the picture's two sizes can be seen.
            Image(uiImage: art).resizable().scaledToFill()
                .frame(width: whole.width, height: whole.height)
                .clipped()
                .scaleEffect(drawnScale(on: screen))
                .allowsHitTesting(false)
        }
    }

    /// `-pythia.debug.picture <path>`: a game's picture for the stand-in stream.
    private static var standInPicture: UIImage? {
        #if DEBUG
        StandInPicture.image
        #else
        nil
        #endif
    }

    // MARK: The picture's two sizes

    /// How long the word after a pinch stays up.
    private static var zoomNoteSeconds: Double {
        #if DEBUG
        // `-pythia.debug.zoomNoteSeconds 5` holds it long enough for a test to find it.
        let asked = UserDefaults.standard.double(forKey: "pythia.debug.zoomNoteSeconds")
        if asked > 0 { return asked }
        #endif
        return 1.1
    }

    /// What the picture is drawn at with nothing chosen: to the edges when it was asked for
    /// in the screen's shape (the Duo, by itself), else whole with its bars.
    private var zoomByItself: PhonePictureZoom {
        PhoneScreenFit.nearlyFills(width: config.width, height: config.height) ? .fill : .fit
    }

    /// The corner's rounding to work with: the system's, or a likely one until it has said.
    private func rounding(of screen: CGSize) -> CGFloat {
        #if DEBUG
        // `-pythia.debug.cornerRadius 70` stands in for a screen the simulator does not have.
        let stood = UserDefaults.standard.double(forKey: "pythia.debug.cornerRadius")
        if stood > 0 { return stood }
        #endif
        if let cornerRadius, cornerRadius > 0 { return cornerRadius }
        return PhoneScreenCornerReader.supposed(for: screen)
    }

    /// The two sizes, as shares of the picture laid out whole.
    private func scales(on screen: CGSize) -> (fit: CGFloat, fill: CGFloat) {
        (PhonePictureGeometry.fitScale(aspect: aspect, in: screen, cornerRadius: rounding(of: screen)),
         PhonePictureGeometry.fillScale(aspect: aspect, in: screen))
    }

    /// The size drawn right now: the chosen one, or during a pinch wherever the fingers have
    /// it, between the two and a little past either (less the further it is pulled, as the
    /// system's own pictures give).
    private func drawnScale(on screen: CGSize) -> CGFloat {
        let (fit, fill) = scales(on: screen)
        let rest = zoom == .fill ? fill : fit
        guard pinch != 1 else { return rest }
        let asked = rest * pinch
        let give = (fill - fit) * 0.3 + 0.015
        if asked > fill { return fill + give * (asked - fill) / (asked - fill + give) }
        if asked < fit { return fit - give * (fit - asked) / (fit - asked + give) }
        return asked
    }

    /// The screen is known, or has changed (the Duo opened or closed): its own choice, if it has one.
    private func took(screen size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        screen = size
        var chosen = PhonePictureZoomMemory.choice(for: size) ?? zoomByItself
        #if DEBUG
        // `-pythia.debug.zoom fit` (or `fill`) for pictures of either, whatever is kept.
        if let asked = UserDefaults.standard.string(forKey: "pythia.debug.zoom").flatMap(PhonePictureZoom.init(rawValue:)) {
            chosen = asked
        }
        #endif
        zoom = chosen
        reportPicture()
    }

    /// The fingers have lifted: apart is the screen's edges, together the whole picture. A
    /// pinch that hardly moved changes nothing, and neither does one on a screen where one
    /// size is both (a picture with bars, whose corners are clear as it is, grown would lose
    /// its sides: that is still a choice, so only a screen with no round corners has none).
    private func settle(_ magnification: CGFloat) {
        let (fit, fill) = scales(on: screen)
        guard fill - fit > 0.005 else { return }
        let chosen: PhonePictureZoom
        if magnification > 1.04 {
            chosen = .fill
        } else if magnification < 0.96 {
            chosen = .fit
        } else {
            return
        }
        withAnimation(.snappy) {
            zoom = chosen
            zoomNote = chosen
        }
        zoomNoted += 1
        PhonePictureZoomMemory.keep(chosen, for: screen)
        reportPicture()
    }

    /// For the test log (and the system's own): what the picture is drawn at and the numbers
    /// it came from.
    private func reportPicture() {
        guard screen.width > 0 else { return }
        let (fit, fill) = scales(on: screen)
        let radius = Int(rounding(of: screen).rounded())
        let corners = (cornerRadius ?? 0) > 0 ? "\(radius) pt (the system's)" : "\(radius) pt (known for this screen or supposed: the system gave none)"
        let words = "the picture is drawn to \(zoom.rawValue) (\(PhonePictureZoomMemory.choice(for: screen) == nil ? "by itself" : "chosen")); "
            + "screen \(PhonePictureZoomMemory.name(of: screen)) pt, corners \(corners); "
            + "of the whole picture, fit is \(String(format: "%.1f", fit * 100))% and fill \(String(format: "%.1f", fill * 100))%"
        NSLog("[Pythia] %@", words)
        if Self.connects { TestLog.send("SCREEN\n" + words, toHostAt: config.host) }
    }

    @ViewBuilder
    private func overlays(_ companion: StreamCompanion) -> some View {
        let status = companion.status

        Color.clear
            .onChange(of: status) { companion.statusChanged() }
            .task { await companion.watchGame() }
            .task { await companion.runDebugSamples() }

        // The picture, to VoiceOver: which of its two sizes it is at, and its own zoom to go
        // between them (two fingers cannot be asked of everybody). A test finds it by name.
        Color.clear
            .accessibilityElement()
            .accessibilityIdentifier("game-picture")
            .accessibilityLabel("Game picture")
            .accessibilityValue(zoom == .fill ? "Fills the screen" : "Whole picture shown")
            .accessibilityHint("Shows the game's controls")
            .accessibilityAction { toggleBar() }
            .accessibilityZoomAction { action in
                settle(action.direction == .zoomIn ? 2 : 0.5)
            }
            .allowsHitTesting(false)

        if companion.cover != .none, status.showsPicture, let game = companion.game {
            PhoneGameCover(game: game, cover: companion.cover) { companion.reveal() }
        }

        switch status {
        case .starting(let stage):
            // The cover has its own progress line.
            if companion.cover == .none {
                VStack(spacing: 14) {
                    ProgressView().tint(.white)
                    Text(session.title).font(.headline)
                    Text(stage).font(.subheadline).foregroundStyle(.secondary)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .allowsHitTesting(false)
            }
        case .failed(let message):
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                Text(message).multilineTextAlignment(.center)
                Button("Back to Library", action: leave)
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
            .foregroundStyle(.white)
            .padding(28)
            .frame(maxWidth: 420)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(24)
        case .running:
            EmptyView()
        case .ended:
            Color.clear.onAppear(perform: leave)
        }

        // The performance numbers, small, at the foot: out of the controls' way and the game's.
        if showStats, let reading = companion.reading {
            PhonePerformancePill(reading: reading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 8)
                .allowsHitTesting(false)
        } else if status == .running, companion.connectionPoor {
            Label("Poor connection", systemImage: "wifi.exclamationmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .glassEffect(.regular, in: .capsule)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 8)
                .allowsHitTesting(false)
        }

        if barShown {
            controls(companion)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
        }

        // Which of its two sizes a pinch left the picture at: said once, then gone. At the top
        // in the middle, where the system's own passing words come (under the controls when
        // they are up): the middle of the screen is the game's, and at times a card's.
        if let zoomNote {
            Label(zoomNote.word, systemImage: zoomNote.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .glassEffect(.regular, in: .capsule)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, barShown ? 10 + Self.controlHeight + 10 : 14)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .allowsHitTesting(false)
                .accessibilityLabel(zoomNote == .fill ? "Picture fills the screen" : "Whole picture shown")
        }
    }

    /// The game's controls: what is playing, the readout's switch, and the two ways out. Each a
    /// piece of glass by itself, in one group, so that they move and meet as iOS's own do.
    private func controls(_ companion: StreamCompanion) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title)
                        .font(.headline)
                        .lineLimit(1)
                    // Why there are bars, when there are and it is the PC's doing; else the controller's line.
                    if !companion.screenNote.isEmpty {
                        Text(companion.screenNote).font(.caption).foregroundStyle(.orange).lineLimit(2)
                    } else if !companion.controllerNote.isEmpty {
                        Text(companion.controllerNote).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 20)
                .frame(minWidth: 140, maxWidth: 300, minHeight: Self.controlHeight, alignment: .leading)
                .glassEffect(.regular, in: .capsule)

                // On or off is told by its glass: lit when the numbers are showing.
                Button {
                    showStats.toggle()
                    barTouched += 1
                } label: {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.title3.weight(.medium))
                        .frame(width: Self.controlHeight, height: Self.controlHeight)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(showStats ? .regular.tint(.white.opacity(0.32)).interactive() : .regular.interactive(), in: .circle)
                .accessibilityLabel(showStats ? "Hide performance" : "Show performance")

                Button(action: leave) {
                    Label("Leave", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.body.weight(.medium))
                        .padding(.horizontal, 20)
                        .frame(height: Self.controlHeight)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityHint("Back to the library. The game keeps running on the PC.")

                Button(action: quit) {
                    Group {
                        if quitting {
                            ProgressView().tint(.white)
                        } else {
                            Label("Quit Game", systemImage: "xmark.circle")
                                .foregroundStyle(.red)
                        }
                    }
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 20)
                    .frame(minWidth: 96, minHeight: Self.controlHeight)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .disabled(quitting)
                .accessibilityHint("Closes the game on the PC")
            }
        }
        .labelStyle(.titleAndIcon)
        // White words and pictures, as on the system's own floating controls.
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
    }

    private func toggleBar() {
        withAnimation(.snappy) { barShown.toggle() }
        barTouched += 1
    }

    /// Back to the library. The game is left running on the PC, to be gone back to.
    private func leave() {
        guard !left else { return }
        left = true
        PhoneOrientation.set(.allButUpsideDown)
        stream.controller?.stop()
        store.endSession(session.id)
        if let host = store.host(forAddress: config.host) {
            Task { await store.update(host); await store.refreshApps(for: host); store.bumpLibrary() }
        }
        close()
    }

    /// Closes the game on the PC, then goes back to the library.
    private func quit() {
        guard !quitting, let host = store.host(forAddress: config.host) else { return leave() }
        quitting = true
        barTouched += 1
        stream.controller?.stop()
        Task {
            _ = await store.quitRunningApp(on: host)
            leave()
        }
    }

    /// False only with `-pythia.debug.fakeStream YES`: the screen comes up with no connection
    /// behind it, to be looked at in a simulator that has no PC.
    static var connects: Bool {
        #if DEBUG
        return !UserDefaults.standard.bool(forKey: "pythia.debug.fakeStream")
        #else
        return true
        #endif
    }

    /// `-pythia.debug.streamBar YES` puts the controls up and keeps them up, for pictures.
    private static var keepsBar: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "pythia.debug.streamBar")
        #else
        return false
        #endif
    }
}

/// The stream's numbers on a phone: one small pill of glass, each number with its name beside
/// it, coloured only when it is one to watch. (The Vision Pro app's strip, made for a window
/// metres wide, was a third of the phone's width and a tenth of its height.)
private struct PhonePerformancePill: View {
    let reading: PerformanceReading

    var body: some View {
        HStack(spacing: 14) {
            figure(reading.framesText, "FPS", .fine)
            figure(reading.rateText, "Mbps", reading.rateLevel)
            figure(reading.networkText, "ms", reading.networkLevel)
            figure(reading.pcText, "ms PC", reading.pcLevel)
            figure(reading.lostText, "lost", reading.lostLevel)
        }
        .padding(.horizontal, 16)
        .frame(height: 30)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
    }

    private func figure(_ value: String, _ name: String, _ level: PerformanceReading.Level) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(level == .fine ? Color.white : level.colour)
            Text(name)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
        }
    }
}

/// What stands over the PC's picture while a game started through a launcher is not up: its
/// cover and name, so that the desktop and the launcher are not what is looked at.
private struct PhoneGameCover: View {
    let game: HostStore.SessionGame
    let cover: GameCover
    let reveal: () -> Void

    var body: some View {
        // Side by side where the screen is wide and low (a phone on its side), one above the
        // other where it is not.
        GeometryReader { area in
            let wide = area.size.width > area.size.height * 1.2
            let layout = wide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 20))
            layout {
                picture(height: area.size.height * (wide ? 0.72 : 0.45))
                words.frame(maxWidth: 300)
            }
            .padding(24)
            .frame(width: area.size.width, height: area.size.height)
        }
        // The backdrop is drawn behind and takes no part in the sizes: filling the screen, it
        // is larger than the screen, and as a layer of the same stack it made the stack so too.
        .background {
            Color.black.overlay {
                if let art = game.art {
                    // Far out of focus and dim, made so once (BakedArt).
                    Image(uiImage: BakedArt.picture(art, for: .launch))
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .ignoresSafeArea()
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func picture(height: CGFloat) -> some View {
        if let art = game.art {
            Image(uiImage: art)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: height)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var words: some View {
        VStack(spacing: 14) {
            Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            if cover != .closed {
                ProgressView().tint(.white)
            }
            if cover == .starting {
                Button("Show the PC Screen", action: reveal)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
    }

    private var title: String {
        switch cover {
        case .closed: return "\(game.name) closed"
        case .waiting: return "One moment"
        default: return "Starting \(game.name)"
        }
    }
}
