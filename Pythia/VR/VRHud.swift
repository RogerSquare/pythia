//
//  VRHud.swift
//  Pythia
//
//  The one thing of Pythia's inside a VR game, and nothing of it is on show
//  until it is looked for. It goes with the wearer's head.
//
//  - Look up: a translucent button with the stream's numbers appears at the top
//    of the view, and goes again a moment after the head is level. It is the
//    head that is watched (ARKit says where the headset is); visionOS never
//    tells an app where the eyes are. Under the eyes it brightens, which the
//    system does by itself.
//  - Pinch it: the panel opens, with what the game is played with (hands or the
//    headset's controllers), the hand the game draws, the grip gesture, real
//    hands and stick pads, how the hands hold things, and the way out. It stays
//    until it is put away. While it is open the game gets nothing from the
//    hands or the controllers.
//
//  It took the place of a bar that stood where the wearer happened to look when
//  VR opened, then of a panel that stayed low in the room with a pill always on
//  show, then of numbers at the bottom of the view that only showed under the
//  eyes (they were hard to get back) and a panel that put itself away
//  after eight seconds (too soon), and of a separate window for the
//  hold rings. Now nothing is in the way, and there is one place for all of it.
//
//  The system's VR session gives an app no numbers about the stream, so the ones
//  shown come from the PC, with its answer about the session.
//
//  How it looks. Meant to be the system's Liquid Glass, with the background bent behind it,
//  the numbers as a glyph that opens when it is looked at, and dark enough to read.
//  Looked up twice in this device's SDK (27.2): the iPhone's Liquid
//  Glass, which bends and splits what is behind it, is not offered to apps here.
//  `glassEffect`, `Glass`, `GlassEffectContainer` and the glass button styles are
//  all marked unavailable for visionOS, and nothing in SwiftUI or RealityKit lets
//  an app draw with what is behind its own view (the game's frames are the
//  system's). What Apple provides here is the system's own glass,
//  `glassBackgroundEffect` (plain, plate or feathered), its materials, and hover
//  effects that the system applies under the eyes without telling the app.
//
//  So it is the system's glass and nothing else: one plate with the game, its numbers
//  and the choices, a bar under it with what is done, a little dark under the words
//  so that they read over a bright game, and the system's own buttons, switch and
//  choices on it, lit under the eyes as the system lights them. For a while every
//  piece also had an edge drawn round it, bright above and below and faintly coloured
//  between, to stand for the way thick glass splits light; the pieces floated apart
//  with buttons of our own make. It read as a gradient painted round the border, and the
//  light under the eyes was choppy and did not follow the curve. A drawn edge is not glass, so it is gone.
//
//  The numbers at the top of the view are a glyph at rest and open into the numbers
//  under the eyes: the glyph's circle and the numbers' capsule are each a piece of the
//  system's glass, and hover effects let the one give way to the other (VRHudGlance).
//

import RealityKit
import SwiftUI

// MARK: - What it knows

@MainActor
@Observable
final class VRHud {
    static let shared = VRHud()

    enum Page {
        /// The numbers, the choices and the way out.
        case main
        /// How the hands hold things: the rings.
        case hold
    }

    private(set) var isOpen = false
    private(set) var page = Page.main
    /// The button that opens the panel is on show: the wearer is looking up, or was a moment ago,
    /// or the panel has just been put away.
    private(set) var buttonShown = false
    /// The button can be looked at and pinched: for some seconds longer than it shows by itself,
    /// so that it does not go from under the eyes of someone reading it. (At rest it is then
    /// not seen; under the eyes the system shows it, which the app is not told.)
    private(set) var buttonArmed = false
    /// Where the head is cannot be followed on this device: the button then stays, faintly.
    private(set) var headUnknown = false

    @ObservationIgnored private var lookingUpSince: Date?
    @ObservationIgnored private var lookedUpAt = Date.distantPast
    @ObservationIgnored private var shownUntil = Date.distantPast

    /// How far up the head has to tip for the button: about twelve degrees, as the height of where
    /// it faces for each metre ahead.
    static let lookUp: Float = 0.2
    /// How long the head has to stay up, so that a nod does not flash it.
    static let lookUpFor: TimeInterval = 0.25
    /// How long the button stays on show once the head is level again. (Three seconds at first:
    /// it went while its numbers were being read.)
    static let lingers: TimeInterval = 5
    /// And how long it can still be looked at and pinched.
    static let staysArmed: TimeInterval = 10

    /// Where the two parts sit, in metres from the eyes: x to the right, y up, z toward the wearer.
    /// (The numbers stood at 0.21 up, fifteen degrees over the line of sight: as high as eyes
    /// go, where they are followed least well. Now thirteen.)
    static let glancePlace = SIMD3<Float>(0, 0.18, -0.80)
    static let panelPlace = SIMD3<Float>(0, -0.09, -0.78)
    // The panel stays in the middle on every page. On the hold page it once stood to the other
    // side of the hand being set, so the hand could be seen past it, and that made the page
    // hard to look at. The hand is worked where it
    // is now (the gizmo on it), and can be held to the side.

    #if DEBUG
    static let standsInAPlace = UserDefaults.standard.string(forKey: "pythia.debug.hudPlace") == "space"
        && UserDefaults.standard.string(forKey: "pythia.debug.hud") != nil
    #endif

    private init() {
        #if DEBUG
        // `-pythia.debug.hud glance|open|hold` shows that part in the library window, with made-up
        // numbers, for looking at it where there is no VR. Nothing is sent to the PC.
        switch UserDefaults.standard.string(forKey: "pythia.debug.hud") {
        case "open": isOpen = true
        case "hold": isOpen = true; page = .hold
        default: break
        }
        #endif
    }

    func open() {
        guard !isOpen else { return }
        isOpen = true
        page = .main
        VRHandAdjust.shared.setHudOpen(true)
        say("Opened.")
    }

    /// Which way the head faces now, as often as it is looked at.
    func head(facing: SIMD3<Float>) {
        #if DEBUG
        if Self.standsInAPlace {
            (buttonShown, buttonArmed) = (true, true)
            return
        }
        #endif
        let now = Date()
        let size = length(facing)
        if size > 0.001, facing.y / size > Self.lookUp {
            let since = lookingUpSince ?? now
            lookingUpSince = since
            if now.timeIntervalSince(since) >= Self.lookUpFor { lookedUpAt = now }
        } else {
            lookingUpSince = nil
        }
        let since = now.timeIntervalSince(lookedUpAt)
        let shown = since < Self.lingers || now < shownUntil
        let armed = since < Self.staysArmed || now < shownUntil
        if shown != buttonShown { buttonShown = shown }
        if armed != buttonArmed { buttonArmed = armed }
    }

    /// Shows the button for a while without being looked for: when VR opens and when the panel is
    /// put away, so that where it lives is seen.
    func showButton(for seconds: TimeInterval) {
        shownUntil = Date().addingTimeInterval(seconds)
        buttonShown = true
        buttonArmed = true
    }

    func headCannotBeFollowed() {
        headUnknown = true
    }

    func close(_ why: String) {
        guard isOpen else { return }
        if page == .hold { VRHandAdjust.shared.endAdjusting() }
        isOpen = false
        page = .main
        VRHandAdjust.shared.setHudOpen(false)
        showButton(for: 5)
        say("Put away: \(why).")
    }

    func show(_ next: Page) {
        guard isOpen, next != page else { return }
        page = next
        // The rings start from the PC's numbers for the running game and send theirs as they change.
        if next == .hold { VRHandAdjust.shared.beginAdjusting() } else { VRHandAdjust.shared.endAdjusting() }
        say(next == .hold ? "Hold page." : "Back to the main page.")
    }

    func say(_ words: String) {
        TestLog.send("VR PANEL\n" + words, toHostAt: VRHandAdjust.address, always: true)
    }

    /// A placement in front of the eyes: there, and turned to face them.
    static func facingEyes(at place: SIMD3<Float>) -> Transform {
        let tilt = -atan2(-place.y, -place.z)       // tipped back by as much as it sits below the line of sight
        let turn = atan2(-place.x, -place.z)        // and turned in when it stands aside
        return Transform(rotation: simd_quatf(angle: turn, axis: [0, 1, 0]) * simd_quatf(angle: tilt, axis: [1, 0, 0]),
                         translation: place)
    }
}

/// One number about the stream, as the PC reports it.
struct VRStat: Identifiable, Equatable {
    let id: String
    let value: String
    let label: String

    /// The PC's numbers that are shown, in the order they are worth reading, each with its name
    /// in words and how it is written.
    private static let known: [(name: String, label: String, text: (Double) -> String)] = [
        ("fps", "Game", { "\(Int($0.rounded())) fps" }),
        ("frame_ms", "Frame", { String(format: "%.1f ms", $0) }),
        ("gpu", "Graphics card", { "\(Int($0.rounded()))%" }),
        ("encoder", "Encoder", { "\(Int($0.rounded()))%" }),
        ("ping_ms", "To headset", { $0 < 10 ? String(format: "%.1f ms", $0) : "\(Int($0.rounded())) ms" }),
        ("mbps", "Data rate", { String(format: "%.0f Mbps", $0) }),
    ]

    /// Which of the PC's numbers there are to show, by name, in that order. Names it does not
    /// send are left out; names this version does not know are not shown.
    static func names(in numbers: [String: Double]) -> [String] {
        known.filter { numbers[$0.name]?.isFinite == true }.map(\.name)
    }

    /// One of them in words. Nil when the PC has not sent it.
    static func one(_ name: String, from numbers: [String: Double]) -> VRStat? {
        guard let number = numbers[name], number.isFinite, let kind = known.first(where: { $0.name == name }) else { return nil }
        return VRStat(id: name, value: kind.text(number), label: kind.label)
    }

    static func label(for name: String) -> String {
        known.first { $0.name == name }?.label ?? name
    }

    static func list(from numbers: [String: Double]) -> [VRStat] {
        names(in: numbers).compactMap { one($0, from: numbers) }
    }
}

// MARK: - How it looks

/// The panel's glass is the system's own (`glassBackgroundEffect`): what Apple gives an app on
/// this device. One thing of ours lies under the words, a little dark, so that white words
/// read over a bright game. Nothing is drawn on the glass or round it: its edge, and the light
/// on it under the eyes, are the system's.
enum VRHudLook {
    static let tint = Color.black.opacity(0.36)
}

extension View {
    /// A piece of the panel: the system's glass in this shape, a little dark.
    func hudGlass<S: InsettableShape>(in shape: S) -> some View {
        background { shape.fill(VRHudLook.tint) }
            .glassBackgroundEffect(in: shape)
    }

    /// One of the numbers' hover effects, in their group. `forced` holds it open where there
    /// are no eyes to do it (pictures from the simulator); nil leaves it to the eyes.
    fileprivate func hudHover<C: HoverEffectContent>(
        _ group: HoverEffectGroup, forced: HoverEffectPhaseOverride?,
        body: @escaping (EmptyHoverEffectContent, Bool, GeometryProxy) -> C
    ) -> some View {
        hoverEffect(ContentHoverEffect<C>.hoverEffect(in: group, body: body).hoverEffectPhaseOverride(forced))
    }
}

// MARK: - The numbers

/// The stream's numbers at the top of the view. At rest a small round glyph; under the eyes it
/// grows to both sides into the numbers, two either side of the glyph, and folds again when
/// the eyes leave. There when the wearer looks up; not there, and not to be hit by a stray
/// pinch, when they do not. Pinched, it opens the panel.
///
/// The growing is the system's doing (hover effects): the app is never told where the eyes are.
/// It is one pill, the numbers and the glyph on one piece of the system's material, cut down
/// to the glyph in its middle by an effect and let out to its whole width under the eyes: how
/// Apple's own example of a pill that opens under the eyes is made. The light under the eyes
/// is the system's highlight, put on inside the cut, so that it has the pill's shape at every
/// moment of the growing and is never larger than what is seen.
///
/// Why the material and not the panel's glass: an effect cannot cut the system's glass, and
/// drawn out by an effect instead (made wider from the glyph's width) its round ends are
/// squeezed flat for as long as it moves, with the glyph's own circle of glass fading on top
/// of it. Both were looked at picture by picture in the simulator
/// (`-pythia.debug.hudLooked turns -pythia.debug.hudSlow 12`).
///
/// How it came to this:
///  - First it was such a pill with an edge of ours drawn round it and a plain button's light
///    over the whole row: it looked painted on, the light was choppy and did not follow the
///    curve, and it was hard to pinch open.
///  - Then two pieces of the system's glass, the glyph's circle and the numbers' capsule, one
///    fading into the other, over a button as large as both and a margin. (The system's glass
///    is not cut by an effect, so it could not grow.) That one opened readily: five times in
///    its first hundred seconds on the headset. But "the animation that expands from the glyph
///    to the bar with the info isn't there it just shows up", the margin's button lit up as a
///    plate ("the focus/highlight should also not be that much larger than the ui"), and the
///    numbers, as a system button's label, were drawn underlined.
/// So the pill grows again, on the system's material with nothing of ours on it; its light is cut
/// with it; nothing but the pill is lit or looked for; and what made it easy to pinch is kept:
/// a margin of `reach` round the open pill that counts as it (and a button under all of it,
/// never lit, for a pinch the pill does not take), half a second before it folds once the
/// eyes have left, ten seconds in which it can still be pinched after it stops showing, and a
/// place a little lower in the view.
struct VRHudGlance: View {
    /// Shown whatever the head does: for pictures where there is no head.
    var shown = false
    /// Drawn open, as under the eyes: for pictures where there are no eyes.
    var looked = VRHudGlance.debugLooked

    /// Keep it faintly on show all the time (VR settings).
    @AppStorage(VRTest.hudMarkKey) private var keepsMark = false
    @Namespace private var hover
    #if DEBUG
    /// `-pythia.debug.hudLooked turns`: opened and folded by turns, to see it move where there
    /// are no eyes.
    @State private var turnedOpen = false
    #endif
    private let hud = VRHud.shared
    private let play = VRPlay.shared

    static let height: CGFloat = 64
    /// Room for two numbers either side of the glyph.
    static let sideWidth: CGFloat = 214
    /// How far round the open pill a pinch still counts as a pinch on it.
    static let reach: CGFloat = 36

    var body: some View {
        // (Which numbers there are, not what they say: that is each number's own to read.)
        let names = play.statNames
        // Until the game is up there is nothing else to see in here: say what is being waited for.
        let waiting = play.phase == .playing ? play.note : ""
        let lookedFor = shown || hud.buttonShown
        let present = lookedFor || !waiting.isEmpty || keepsMark || hud.headUnknown
        // It can be looked at and pinched for a while after it has stopped showing by itself.
        let armed = present || hud.buttonArmed
        let resting: Double = shown || !waiting.isEmpty ? 1 : lookedFor ? 0.85 : (keepsMark || hud.headUnknown) ? 0.3 : 0
        let group = HoverEffectGroup(id: "numbers", in: hover)
        let forced = forcedPhase
        ZStack {
            if waiting.isEmpty {
                // Under all of it, as large as the open pill and its margin: a button that
                // draws nothing, is never lit and is not looked for. Such a button took the
                // pinch beside the numbers in the make before this one; here it takes any the
                // pill does not.
                Button {
                    hud.open()
                } label: {
                    Color.clear
                        .frame(width: (names.isEmpty ? Self.height : Self.sideWidth * 2 + Self.height) + Self.reach * 2,
                               height: Self.height + Self.reach * 2)
                }
                .buttonStyle(VRHudUnder())
                .contentShape(.capsule)
                .hoverEffectDisabled()
            }
            pill(names: names, waiting: waiting, resting: resting, group: group, forced: forced)
        }
        .opacity(armed ? 1 : 0)
        .allowsHitTesting(armed)
        .animation(.easeOut(duration: 0.25), value: armed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stream numbers. Open Pythia's panel")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { hud.open() }
        .accessibilityHidden(!armed)
        .accessibilityIdentifier("vr-glance")
        #if DEBUG
        .task {
            guard Self.debugTurns else { return }
            try? await Task.sleep(for: .seconds(6))
            while !Task.isCancelled {
                turnedOpen.toggle()
                try? await Task.sleep(for: .seconds(4 + 1.5 * Self.debugSlow))
            }
        }
        #endif
    }

    /// What is seen: the glyph with two numbers either side of it, or the words while
    /// something is waited for, on one piece of material in the shape of a pill.
    private func pill(names: [String], waiting: String, resting: Double,
                      group: HoverEffectGroup, forced: HoverEffectPhaseOverride?) -> some View {
        // Words are not folded away: they are what there is to know just now.
        let folds = waiting.isEmpty && !names.isEmpty
        return HStack(spacing: 0) {
            if !waiting.isEmpty {
                HStack(spacing: 14) {
                    ProgressView()
                    Text(waiting).lineLimit(1)
                }
                .padding(.horizontal, 26)
            } else {
                if folds {
                    VRHudNumbers(names: Array(names.prefix(2)))
                        .hudHover(group, forced: forced) { effect, isActive, _ in
                            effect.animation(Self.numbersPace(isActive)) { $0.opacity(isActive ? 1 : 0) }
                        }
                }
                // What is always there: a gauge, for the numbers behind it.
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.title2.weight(.medium))
                    .frame(width: Self.height, height: Self.height)
                if folds {
                    VRHudNumbers(names: Array(names.dropFirst(2).prefix(2)))
                        .hudHover(group, forced: forced) { effect, isActive, _ in
                            effect.animation(Self.numbersPace(isActive)) { $0.opacity(isActive ? 1 : 0) }
                        }
                }
            }
        }
        .frame(height: Self.height)
        // The system's material and nothing with it. (A tint of ours behind it, as the panel's
        // glass has, changes how it is drawn while it is cut: lighter while the pill grows,
        // darker once it has. Seen picture by picture in the simulator, 2026-12-27.)
        .background(.regularMaterial)
        // The system's light under the eyes, inside the cut that follows: it is cut with the
        // pill, so it is the pill's shape while that grows and never more than it.
        .hoverEffect(HighlightHoverEffect.highlight.hoverEffectPhaseOverride(forced), in: group)
        .clipShape(.capsule)
        // Cut down to the glyph in its middle, and let out to its whole width under the eyes.
        .hudHover(group, forced: forced) { effect, isActive, proxy in
            effect.animation(Self.pace(isActive)) {
                $0.clipShape(.capsule.size(width: isActive || !folds ? proxy.size.width : proxy.size.height,
                                           height: proxy.size.height, anchor: .center))
            }
        }
        // Faint until the eyes are on it: the system does that by itself, the app is not told.
        // (Never quite gone: SwiftUI gives no pinch to what has no opacity at all, and whether
        // that goes for an effect's value at rest was not found out.)
        .hudHover(group, forced: forced) { effect, isActive, _ in
            effect.animation(Self.pace(isActive)) { $0.opacity(isActive ? 1 : max(resting, 0.02)) }
        }
        // What the eyes are looked for on is the pill where it is when open, and nothing round it.
        .contentShape(.hoverEffect, .capsule)
        // A pinch counts a little way round it too. Not a button of the system's: that draws
        // its label as a button's (the numbers came out underlined on a headset) and
        // brings a light of its own, over all of it and not cut with the pill.
        .padding(Self.reach)
        .contentShape(.interaction, Capsule())
        .onTapGesture { hud.open() }
    }

    /// Open, folded, or left to the eyes.
    private var forcedPhase: HoverEffectPhaseOverride? {
        #if DEBUG
        if Self.debugTurns { return turnedOpen ? .active : .inactive }
        #endif
        return looked ? .active : nil
    }

    /// It grows at once, with a little spring. It folds half a second after the eyes have
    /// left: a look that leaves for a moment and comes back changes nothing that can be seen.
    private static func pace(_ isActive: Bool) -> Animation {
        (isActive ? Animation.spring(duration: 0.42, bounce: 0.24) : .smooth(duration: 0.32).delay(0.5))
            .speed(1 / debugSlow)
    }

    /// The numbers come as the pill reaches them, and go as it begins to fold.
    private static func numbersPace(_ isActive: Bool) -> Animation {
        (isActive ? Animation.easeOut(duration: 0.24).delay(0.1) : .easeIn(duration: 0.14).delay(0.5))
            .speed(1 / debugSlow)
    }

    /// `-pythia.debug.hudLooked YES` draws it open, as under the eyes (the simulator has none).
    static var debugLooked: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "pythia.debug.hudLooked")
        #else
        false
        #endif
    }

    /// `-pythia.debug.hudLooked turns` opens and folds it by turns.
    private static var debugTurns: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "pythia.debug.hudLooked") == "turns"
        #else
        false
        #endif
    }

    /// `-pythia.debug.hudSlow 6`: its moving that many times slower, to look at it.
    private static var debugSlow: Double {
        #if DEBUG
        let slow = UserDefaults.standard.double(forKey: "pythia.debug.hudSlow")
        return slow > 0 ? slow : 1
        #else
        return 1
        #endif
    }
}

/// The button under the numbers: a button's hold on a pinch and nothing of a button's look.
private struct VRHudUnder: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// A few of the stream's numbers side by side.
private struct VRHudNumbers: View {
    let names: [String]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(names, id: \.self) { VRHudNumber(name: $0) }
        }
        .padding(.horizontal, 12)
        .frame(width: VRHudGlance.sideWidth, height: VRHudGlance.height)
    }
}

/// One of the stream's numbers over its name. It reads its own number: a new figure from the PC
/// draws this again and nothing round it.
private struct VRHudNumber: View {
    let name: String
    /// In the panel, where there is room.
    var large = false
    private let play = VRPlay.shared

    var body: some View {
        let stat = VRStat.one(name, from: play.stats)
        VStack(spacing: large ? 3 : 2) {
            Text(stat?.value ?? "–")
                .font(large ? .title2.weight(.medium) : .title3.weight(.medium))
                .monospacedDigit()
            Text(stat?.label ?? VRStat.label(for: name))
                .font(large ? .callout : .caption)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - The panel

/// What the panel is made of is the system's: one plate of its glass with the game, its numbers
/// and the choices, and under it a bar of its glass with what is done and not set, as a window
/// has its ornament. The buttons, the switch and the choices are the system's own controls,
/// with the light it gives them under the eyes, in their own shapes.
struct VRHudPanel: View {
    /// Ends the VR session. Nil where there is none to end.
    let leave: (() -> Void)?

    @AppStorage(VRTest.showHandsKey) private var showHands = true
    @AppStorage(VRTest.showPadsKey) private var showsPads = true
    private let hud = VRHud.shared
    private let play = VRPlay.shared
    private let hands = VRHandAdjust.shared
    private let controllers = VRControllers.shared

    var body: some View {
        VStack(spacing: Self.gap) {
            switch hud.page {
            case .main: main
            case .hold: hold
            }
            if let note = hands.note {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .hudGlass(in: .capsule)
            }
        }
        .frame(width: 700)
    }

    /// Between the plate and its bar.
    private static let gap: CGFloat = 16
    private static var plate: RoundedRectangle { RoundedRectangle(cornerRadius: 46, style: .continuous) }

    // MARK: Main page

    @ViewBuilder
    private var main: some View {
        // With the headset's controllers in use, what belongs to bare hands makes way for what
        // belongs to them.
        let handsPlay = !controllers.inUse
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(play.title.isEmpty ? "VR" : play.title)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                    VRHudSubtitle()
                }
                Spacer(minLength: 12)
                Button {
                    hud.close("closed")
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonBorderShape(.circle)
                .accessibilityLabel("Put away")
            }
            if !play.statNames.isEmpty {
                HStack(spacing: 0) {
                    ForEach(play.statNames, id: \.self) { VRHudNumber(name: $0, large: true) }
                }
                .padding(.top, 18)
            }
            Divider().padding(.vertical, 20)
            // A choice the PC's SteamVR only takes when it starts: said here, with the way to
            // have it now.
            if play.isPlayingOnPC, let waits = controllers.waitsForRestart {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.title)
                        .symbolRenderingMode(.hierarchical)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(play.alone ? "Restart SteamVR to use this" : "Restart the game to use this")
                            .font(.headline)
                        Text("\(waits) is read when SteamVR starts. The game closes and opens again: about half a minute.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Button("Restart Now") {
                        hud.say("Restart asked for: \(waits).")
                        hud.close("restarting")
                        play.restart()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("vr-restart")
                }
                Divider().padding(.vertical, 20)
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 16) {
                GridRow {
                    Text("Play with")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("What the game is played with", selection: Binding(get: { controllers.input }, set: { choice in
                            controllers.choose(choice)
                            hud.say("Play with: \(choice.rawValue).")
                        })) {
                            ForEach(VRInput.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .disabled(controllers.hostTooOld)
                        Text(controllers.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                GridRow {
                    // The wearer's own hands and what they hold, cut out of the game by the system.
                    // It has the one switch for both: there is none for controllers alone.
                    Text("Over the game")
                        .foregroundStyle(.secondary)
                    Picker("What is shown over the game", selection: Binding(get: { showHands }, set: { on in
                        showHands = on
                        hud.say("Over the game: \(on ? "my hands and what they hold" : "nothing, VR only").")
                    })) {
                        Text(handsPlay ? "My hands" : "My hands and controllers").tag(true)
                        Text("Nothing: VR only").tag(false)
                    }
                    .pickerStyle(.segmented)
                }
                if handsPlay {
                    GridRow {
                        Text("Game's hand")
                            .foregroundStyle(.secondary)
                        Picker("The hand the game draws", selection: Binding(get: { hands.glove }, set: { choice in
                            hands.choose(choice)
                            hud.say("Game's hand: \(choice.rawValue).")
                        })) {
                            ForEach(VRGlove.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    GridRow {
                        Text("Grip")
                            .foregroundStyle(.secondary)
                        Picker("Grip gesture", selection: Binding(get: { hands.grip }, set: { choice in
                            hands.choose(choice)
                            hud.say("Grip: \(choice.rawValue).")
                        })) {
                            ForEach(VRGripGesture.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    // (a game told a bare hand is a controller draws one in it just the same)
                    if let model = controllers.model {
                        controllerModelRow(model)
                    }
                } else {
                    if let like = controllers.like {
                        GridRow {
                            Text("Games see")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 6) {
                                Picker("What games are told the controllers are", selection: Binding(get: { like }, set: { choice in
                                    controllers.choose(choice)
                                    hud.say("Games see the controllers as: \(choice.rawValue).")
                                })) {
                                    ForEach(VRControllerLike.allCases) { Text($0.title).tag($0) }
                                }
                                .pickerStyle(.segmented)
                                Text("Takes a restart of the game. Try Oculus Touch when a game's buttons do nothing.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    if let model = controllers.model {
                        controllerModelRow(model)
                    }
                    if !controllers.units.isEmpty {
                        GridRow {
                            Text("Batteries")
                                .foregroundStyle(.secondary)
                            HStack(spacing: 18) {
                                ForEach(controllers.units) { unit in
                                    Label("\(unit.side) \(unit.batteryWords ?? "not said")", systemImage: Self.batteryImage(unit.battery))
                                        .foregroundStyle((unit.battery ?? 1) < 0.15 ? .red : .primary)
                                }
                            }
                            .font(.callout)
                            .monospacedDigit()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hudGlass(in: Self.plate)

        // The bar under the plate: what is done, not set.
        HStack(spacing: 12) {
            if handsPlay {
                Toggle(isOn: Binding(get: { showsPads }, set: { on in
                    showsPads = on
                    hud.say("Stick pads: \(on ? "on" : "off").")
                })) {
                    Label("Stick pads", systemImage: "circle.circle")
                }
                .toggleStyle(.button)
                Button {
                    hud.show(.hold)
                } label: {
                    Label("Hold", systemImage: "rotate.3d")
                }
                .accessibilityLabel("Set how my hands hold things")
            }
            Spacer(minLength: 12)
            if let leave {
                Button(role: .destructive) {
                    hud.close("leaving VR")
                    leave()
                } label: {
                    Label("Leave VR", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
        .labelStyle(.titleAndIcon)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .lineLimit(1)
        .padding(12)
        .hudGlass(in: .capsule)
    }

    /// Whether games are given a controller to draw in the wearer's hand: with controllers held, and
    /// with bare hands, which a game is told are controllers too.
    private func controllerModelRow(_ model: VRControllerModel) -> some View {
        GridRow {
            Text("In games")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Picker("Whether games draw a controller in your hand", selection: Binding(get: { model }, set: { choice in
                    controllers.choose(choice)
                    hud.say("Controllers drawn in games: \(choice.rawValue).")
                })) {
                    Text("Controller shown").tag(VRControllerModel.shown)
                    Text("Controller hidden").tag(VRControllerModel.hidden)
                }
                .pickerStyle(.segmented)
                Text("Takes a restart of the game. Hide it when a game draws it over its own gun.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// The system's battery picture nearest to how full one is.
    private static func batteryImage(_ level: Double?) -> String {
        guard let level else { return "battery.0percent" }
        switch level {
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    // MARK: Hold page

    @ViewBuilder
    private var hold: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Button {
                    hud.show(.main)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonBorderShape(.circle)
                .accessibilityLabel("Back")
                Text("How my hands hold things")
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 12)
                Button("Done") { hud.close("hold set") }
                    .buttonStyle(.borderedProminent)
            }
            VRHoldRings()
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hudGlass(in: Self.plate)
    }
}

/// Under the game's name in the panel: the PC, and how long it has been played. The minutes are
/// its own to count: the panel round it is not laid out again for them.
private struct VRHudSubtitle: View {
    private let play = VRPlay.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { time in
            Text(words(at: time.date))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func words(at now: Date) -> String {
        var parts: [String] = []
        if let pc = play.host?.name { parts.append(pc) }
        if let started = play.startedAt {
            let minutes = Int(now.timeIntervalSince(started) / 60)
            parts.append(minutes < 1 ? "just started" : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min")
        }
        if play.statNames.isEmpty && play.phase == .playing && play.note.isEmpty { parts.append("no numbers from the PC") }
        return parts.joined(separator: " · ")
    }
}

#if DEBUG
/// `-pythia.debug.hud glance|open|hold` with `-pythia.debug.hudPlace alone`: the numbers or the
/// panel in the middle of a window with nothing else in it. For a test's pinch: in the library
/// window it reaches some places and not others, whatever stands there (see `HudTests`).
struct VRHudBench: View {
    var body: some View {
        ZStack {
            Color.clear
            if VRHud.shared.isOpen {
                VRHudPanel(leave: {})
            } else {
                VRHudGlance(shown: true)
            }
        }
    }
}
#endif
