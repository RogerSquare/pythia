//
//  SenseDiagram.swift
//  Pythia
//
//  A line drawing of the two PlayStation VR2 Sense controllers that shows their
//  input: what is pressed fills in, the sticks lean, and trigger and grip fill
//  as gauges under each controller (both sit where a view from the front does
//  not show them). Each controller is drawn faintly until it is switched on.
//
//  The outline follows a picture of the real ones (the pair seen from the
//  front, as in the maker's own diagram): a ring around the hand, the face with
//  its stick and buttons, and the grip. The lines are Pythia's own, laid through
//  points measured on that picture, in a box 1050 wide; the right controller is
//  the left one mirrored.
//

import GameController
import SwiftUI

/// What one tracked controller is doing.
struct SenseState: Equatable {
    /// -1 to 1 each way; up is positive.
    var stick = CGPoint.zero
    var stickPressed = false
    /// The upper of the two face buttons: triangle on the left controller, circle on the right.
    var upper = false
    /// The lower one: square on the left, cross on the right.
    var lower = false
    /// Create on the left, Options on the right.
    var menu = false
    var home = false
    var trigger = 0.0
    var grip = 0.0

    /// "trigger, lower button, stick right", or "nothing".
    var pressedWords: String {
        var words: [String] = []
        if trigger > 0.5 { words.append("trigger") }
        if grip > 0.5 { words.append("grip") }
        if lower { words.append("lower button") }
        if upper { words.append("upper button") }
        if menu { words.append("menu") }
        if home { words.append("home") }
        if stickPressed { words.append("stick click") }
        if stick.x > 0.5 { words.append("stick right") } else if stick.x < -0.5 { words.append("stick left") }
        if stick.y > 0.5 { words.append("stick up") } else if stick.y < -0.5 { words.append("stick down") }
        return words.isEmpty ? "nothing" : words.joined(separator: ", ")
    }
}

/// Reads the tracked controllers while something is showing them.
@MainActor
@Observable
final class SenseReader {
    private(set) var left: SenseState?
    private(set) var right: SenseState?

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var said = Set<String>()
    @ObservationIgnored private var lastPressed = ""

    func start() {
        guard timer == nil else { return }
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.read() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func read() {
        var left: SenseState?
        var right: SenseState?
        #if DEBUG
        // `-pythia.debug.senseDemo YES`: made-up input on the made-up controllers of
        // `-pythia.debug.vrControllers`, for looking at the drawing where there are none.
        if UserDefaults.standard.bool(forKey: "pythia.debug.senseDemo") {
            let count = UserDefaults.standard.integer(forKey: "pythia.debug.vrControllers")
            if count > 0 { left = SenseState(stick: CGPoint(x: 0.6, y: 0.7), upper: true, trigger: 0.7) }
            if count > 1 { right = SenseState(stickPressed: true, lower: true, home: true, grip: 1) }
        } else if UserDefaults.standard.integer(forKey: "pythia.debug.vrControllers") > 0 {
            left = SenseState()
            if UserDefaults.standard.integer(forKey: "pythia.debug.vrControllers") > 1 { right = SenseState() }
        }
        #endif
        for controller in VRControllers.tracked() {
            let name = controller.vendorName ?? controller.productCategory
            let state = Self.state(of: controller)
            // By the "(L)" or "(R)" in its name; one that says neither takes the free side.
            if name.hasSuffix("(R)") || (!name.hasSuffix("(L)") && left != nil) { right = state } else { left = state }
            if !said.contains(name) {
                said.insert(name)
                // Which inputs the system gives for it, once, in the test log: the names decide
                // what lights up here, and nobody has read them off a real one yet.
                let profile = controller.physicalInputProfile
                TestLog.send("VR CONTROLLERS\nInputs of \(name): buttons \(profile.buttons.keys.sorted().joined(separator: ", "))"
                             + "; sticks \(profile.dpads.keys.sorted().joined(separator: ", "))"
                             + "; axes \(profile.axes.keys.sorted().joined(separator: ", "))",
                             toHostAt: VRHandAdjust.address, always: true)
            }
        }
        if left != self.left { self.left = left }
        if right != self.right { self.right = right }

        // What is held, in the test log, a line each time it changes: after a test in the
        // headset it says whether the presses reached the app at all.
        let pressed = [left.map { "left " + $0.pressedWords }, right.map { "right " + $0.pressedWords }]
            .compactMap { $0 }.joined(separator: "; ")
        if pressed != lastPressed {
            lastPressed = pressed
            if !pressed.isEmpty {
                TestLog.send("VR CONTROLLERS\nHeld: \(pressed)", toHostAt: VRHandAdjust.address, always: true)
            }
        }
    }

    /// One controller's inputs, found by what the system calls them. A one-handed controller's
    /// are "Thumbstick", "Thumbstick Button", "Trigger", "Grip Button", "Button A" and so on; a
    /// two-handed one says "Left Thumbstick", "Left Trigger", "Left Shoulder". Looked for by the
    /// word in the name, so either way of naming is found (the names actually given are in the
    /// test log, see `read`).
    private static func state(of controller: GCController) -> SenseState {
        var state = profileState(of: controller)
        // And the same read the newer way, which is the one Apple names for these controllers.
        // Whichever of the two has an input held is believed.
        let live = liveState(of: controller)
        if abs(live.stick.x) + abs(live.stick.y) > abs(state.stick.x) + abs(state.stick.y) { state.stick = live.stick }
        state.stickPressed = state.stickPressed || live.stickPressed
        state.upper = state.upper || live.upper
        state.lower = state.lower || live.lower
        state.menu = state.menu || live.menu
        state.home = state.home || live.home
        state.trigger = max(state.trigger, live.trigger)
        state.grip = max(state.grip, live.grip)
        return state
    }

    /// Through `GCController.input`: its buttons and sticks by the same words in their names.
    private static func liveState(of controller: GCController) -> SenseState {
        let input = controller.input
        func button(_ words: String...) -> (any GCButtonElement)? {
            for word in words {
                var found: (name: String, element: any GCButtonElement)?
                for element in input.buttons {
                    for name in element.aliases where name.localizedCaseInsensitiveContains(word) {
                        if found == nil || name.count < (found?.name.count ?? 0) { found = (name, element) }
                    }
                }
                if let found { return found.element }
            }
            return nil
        }
        func named(_ names: String...) -> (any GCButtonElement)? {
            for name in names {
                for element in input.buttons where element.aliases.contains(name) { return element }
            }
            return nil
        }
        var state = SenseState()
        var stick: (name: String, element: any GCDirectionPadElement)?
        for element in input.dpads {
            for name in element.aliases where name.localizedCaseInsensitiveContains("thumbstick") {
                if stick == nil || name.count < (stick?.name.count ?? 0) { stick = (name, element) }
            }
        }
        if let stick = stick?.element {
            state.stick = CGPoint(x: CGFloat(stick.xAxis.value), y: CGFloat(stick.yAxis.value))
        }
        state.stickPressed = button("thumbstick")?.pressedInput.isPressed ?? false
        state.lower = named(GCInputButtonA, "Button X")?.pressedInput.isPressed ?? false
        state.upper = named("Button B", "Button Y")?.pressedInput.isPressed ?? false
        state.menu = button("menu", "options", "share", "create")?.pressedInput.isPressed ?? false
        state.home = button("home")?.pressedInput.isPressed ?? false
        state.trigger = Double(button("trigger")?.pressedInput.value ?? 0)
        state.grip = Double(button("grip", "shoulder", "bumper")?.pressedInput.value ?? 0)
        return state
    }

    /// Through the controller's `physicalInputProfile`.
    private static func profileState(of controller: GCController) -> SenseState {
        let profile = controller.physicalInputProfile
        func button(_ words: String...) -> GCControllerButtonInput? {
            for word in words {
                // The shortest name with the word in it: "Trigger" before "Trigger Touch".
                let found = profile.buttons.filter { $0.key.localizedCaseInsensitiveContains(word) }.min { $0.key.count < $1.key.count }
                if let found { return found.value }
            }
            return nil
        }
        var state = SenseState()
        let sticks = profile.dpads.filter { $0.key.localizedCaseInsensitiveContains("thumbstick") }
        if let stick = (sticks.isEmpty ? profile.dpads : sticks).min(by: { $0.key.count < $1.key.count })?.value {
            state.stick = CGPoint(x: CGFloat(stick.xAxis.value), y: CGFloat(stick.yAxis.value))
        }
        state.stickPressed = button("thumbstick")?.isPressed ?? false
        state.lower = (profile.buttons[GCInputButtonA] ?? profile.buttons["Button X"])?.isPressed ?? false
        state.upper = (profile.buttons["Button B"] ?? profile.buttons["Button Y"])?.isPressed ?? false
        state.menu = button("menu", "options", "share", "create")?.isPressed ?? false
        state.home = button("home")?.isPressed ?? false
        state.trigger = Double(button("trigger")?.value ?? 0)
        state.grip = Double(button("grip", "shoulder", "bumper")?.value ?? 0)
        return state
    }
}

struct SenseDiagram: View {
    /// Nil for a controller that is not switched on: it is drawn faintly.
    let left: SenseState?
    let right: SenseState?

    private static let width: CGFloat = 1050
    private static let height: CGFloat = 425
    /// The part of the box that is drawn: the two controllers without the empty margin either side,
    /// so that they come out as large as the place given them allows.
    private static let shownFrom: CGFloat = 72
    private static let shownWidth: CGFloat = 1050 - 2 * 72

    var body: some View {
        Canvas { context, size in
            let scale = size.width / Self.shownWidth
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -Self.shownFrom, y: 0)
            draw(left, isLeft: true, in: context)
            draw(right, isLeft: false, in: context)
        }
        .aspectRatio(Self.shownWidth / Self.height, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("PlayStation VR2 Sense controllers")
        .accessibilityValue(spoken)
    }

    private var spoken: String {
        switch (left != nil, right != nil) {
        case (true, true): return "Both switched on"
        case (true, false): return "Left switched on"
        case (false, true): return "Right switched on"
        case (false, false): return "None switched on"
        }
    }

    // MARK: Drawing

    private static let line = Color.white.opacity(0.6)
    private static let faint = Color.white.opacity(0.28)
    private static let idle = Color.white.opacity(0.07)

    private func draw(_ state: SenseState?, isLeft: Bool, in context: GraphicsContext) {
        var context = context
        context.opacity = state == nil ? 0.35 : 1
        let state = state ?? SenseState()
        // Everything is given for the left controller. The right one is its mirror image, so
        // its shapes are drawn through a mirror; words are placed by hand, or they would be
        // mirror writing.
        let mirror = CGAffineTransform(translationX: Self.width, y: 0).scaledBy(x: -1, y: 1)
        func place(_ point: CGPoint) -> CGPoint { isLeft ? point : CGPoint(x: Self.width - point.x, y: point.y) }

        context.drawLayer { layer in
            if !isLeft { layer.concatenate(mirror) }
            for points in Self.faintLines {
                layer.stroke(Self.curve(points), with: .color(Self.faint), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            for points in Self.solidLines {
                layer.stroke(Self.curve(points), with: .color(Self.line), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
            }

            // The stick: its rim, and a cap that leans the way it is pushed (further than the
            // real one, so that a small push shows).
            layer.stroke(Self.circle(Self.stick, 21), with: .color(Self.line), lineWidth: 2.6)
            let lean: CGFloat = 7
            // The picture is mirrored for the right controller; a push to the right must still go right.
            let pushX = max(-1, min(1, state.stick.x)) * (isLeft ? 1 : -1)
            let cap = Self.circle(CGPoint(x: Self.stick.x + pushX * lean, y: Self.stick.y - max(-1, min(1, state.stick.y)) * lean), 14)
            let push = min(1, hypot(state.stick.x, state.stick.y))
            var eraser = layer
            eraser.blendMode = .destinationOut
            eraser.fill(cap, with: .color(.black))
            layer.fill(cap, with: .color(state.stickPressed ? .white : .white.opacity(0.10 + 0.3 * push)))
            layer.stroke(cap, with: .color(state.stickPressed ? .white : Self.line), lineWidth: 2.6)

            Self.part(&layer, Self.circle(Self.upper, 10.5), active: state.upper)
            Self.part(&layer, Self.circle(Self.lower, 10.5), active: state.lower)
            Self.part(&layer, Path(roundedRect: Self.menu, cornerRadius: 4), active: state.menu)
            Self.part(&layer, Path(roundedRect: CGRect(x: Self.home.x - 14, y: Self.home.y - 11, width: 28, height: 22), cornerRadius: 7),
                      active: state.home)

            // The marks on the two face buttons: triangle over square on the left controller,
            // circle over cross on the right. All four read the same in a mirror.
            let upperMark = state.upper ? Color.black : Self.line
            let lowerMark = state.lower ? Color.black : Self.line
            let marks = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            if isLeft {
                var triangle = Path()
                triangle.move(to: CGPoint(x: Self.upper.x, y: Self.upper.y - 5.5))
                triangle.addLine(to: CGPoint(x: Self.upper.x + 5.2, y: Self.upper.y + 3.6))
                triangle.addLine(to: CGPoint(x: Self.upper.x - 5.2, y: Self.upper.y + 3.6))
                triangle.closeSubpath()
                layer.stroke(triangle, with: .color(upperMark), style: marks)
                layer.stroke(Path(CGRect(x: Self.lower.x - 4.4, y: Self.lower.y - 4.4, width: 8.8, height: 8.8)), with: .color(lowerMark), style: marks)
            } else {
                layer.stroke(Self.circle(Self.upper, 4.8), with: .color(upperMark), style: marks)
                var cross = Path()
                cross.move(to: CGPoint(x: Self.lower.x - 4.2, y: Self.lower.y - 4.2))
                cross.addLine(to: CGPoint(x: Self.lower.x + 4.2, y: Self.lower.y + 4.2))
                cross.move(to: CGPoint(x: Self.lower.x + 4.2, y: Self.lower.y - 4.2))
                cross.addLine(to: CGPoint(x: Self.lower.x - 4.2, y: Self.lower.y + 4.2))
                layer.stroke(cross, with: .color(lowerMark), style: marks)
            }
        }

        // Words, placed by hand.
        Self.label(&context, "PS", at: place(Self.home), size: 11, color: state.home ? .black : Self.line)
        // Trigger and grip are on the far side of the grip: shown as gauges under the controller.
        gauge(&context, center: place(CGPoint(x: 300, y: 372)), value: state.trigger, label: isLeft ? "L2" : "R2", fromLeft: isLeft)
        gauge(&context, center: place(CGPoint(x: 300, y: 402)), value: state.grip, label: isLeft ? "L1" : "R1", fromLeft: isLeft)
    }

    private func gauge(_ context: inout GraphicsContext, center: CGPoint, value: Double, label text: String, fromLeft: Bool) {
        let size = CGSize(width: 150, height: 22)
        let shape = Path(roundedRect: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
                         cornerRadius: size.height / 2)
        let pull = CGFloat(max(0, min(1, value)))
        context.fill(shape, with: .color(Self.idle))
        if pull > 0 {
            let filled = CGRect(x: fromLeft ? center.x - size.width / 2 : center.x + size.width / 2 - size.width * pull,
                                y: center.y - size.height / 2, width: size.width * pull, height: size.height)
            context.drawLayer { layer in
                layer.clip(to: shape)
                layer.fill(Path(filled), with: .color(.white))
            }
        }
        context.stroke(shape, with: .color(pull >= 1 ? .white : Self.line), lineWidth: 2.4)
        Self.label(&context, text, at: center, size: 13, color: pull > 0.5 ? .black : .white.opacity(0.8))
    }

    private static func part(_ context: inout GraphicsContext, _ path: Path, active: Bool) {
        context.fill(path, with: .color(active ? .white : idle))
        context.stroke(path, with: .color(active ? .white : line), style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
    }

    private static func label(_ context: inout GraphicsContext, _ text: String, at point: CGPoint, size: CGFloat, color: Color) {
        context.draw(Text(text).font(.system(size: size, weight: .semibold)).foregroundStyle(color), at: point)
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    /// A smooth line through the points (each stretch a curve that leaves and arrives along the
    /// line between its neighbours).
    private static func curve(_ points: [(CGFloat, CGFloat)]) -> Path {
        var path = Path()
        guard points.count > 1 else { return path }
        let p = [points[0]] + points + [points[points.count - 1]]
        path.move(to: CGPoint(x: points[0].0, y: points[0].1))
        for i in 1..<(p.count - 2) {
            let (a, b, c, d) = (p[i - 1], p[i], p[i + 1], p[i + 2])
            path.addCurve(to: CGPoint(x: c.0, y: c.1),
                          control1: CGPoint(x: b.0 + (c.0 - a.0) / 6, y: b.1 + (c.1 - a.1) / 6),
                          control2: CGPoint(x: c.0 - (d.0 - b.0) / 6, y: c.1 - (d.1 - b.1) / 6))
        }
        return path
    }

    // MARK: The left controller, in the drawing's own box

    private static let stick = CGPoint(x: 310, y: 68)
    private static let upper = CGPoint(x: 362, y: 76)
    private static let lower = CGPoint(x: 349, y: 112)
    private static let home = CGPoint(x: 311, y: 125)
    private static let menu = CGRect(x: 256, y: 45, width: 8, height: 26)

    /// The outline: the ring, the opening the hand goes through, the grip and the band under it.
    private static let solidLines: [[(CGFloat, CGFloat)]] = [
        // ring
        [(252, 20), (215, 29), (181, 45), (151, 67), (126, 95), (106, 127), (93, 162), (87, 197), (88, 227), (94, 257), (103, 280), (111, 290)],
        // hole
        [(205, 205), (180, 201), (160, 192), (147, 174), (142, 150), (146, 123), (158, 102), (177, 88), (200, 82), (225, 84), (246, 94), (260, 111), (268, 133), (271, 160), (272, 213)],
        // handleTop
        [(205, 205), (240, 209), (272, 213), (310, 220), (345, 227), (380, 235), (410, 244), (430, 254), (440, 264), (443, 272), (441, 280), (434, 297), (422, 315), (410, 329), (404, 334)],
        // bottom
        [(404, 334), (385, 337), (355, 337), (320, 335), (280, 331), (240, 325), (200, 317), (165, 308), (135, 298), (116, 290), (110, 285), (109, 280), (113, 277)],
        // bandTop
        [(113, 277), (125, 274), (150, 273), (185, 274), (215, 278), (250, 284), (290, 291), (325, 297), (355, 304), (382, 312), (400, 321), (407, 329)],
    ]

    /// Lighter lines: the ring's far side and inner edge, the face's edge, seams, the strap.
    private static let faintLines: [[(CGFloat, CGFloat)]] = [
        // ringTop
        [(268, 19), (300, 23), (335, 32), (362, 45), (380, 60)],
        // ringInner
        [(255, 28), (220, 36), (188, 53), (162, 73), (145, 99), (135, 127), (133, 155), (139, 175), (152, 192), (170, 202)],
        // edgeOuter
        [(383, 70), (381, 90), (375, 110), (367, 125)],
        // edgeInner
        [(377, 73), (374, 93), (369, 109), (362, 122)],
        // sideA
        [(358, 138), (348, 157), (343, 180), (342, 205), (343, 225)],
        // sideB
        [(361, 140), (353, 157), (350, 183)],
        // sideC
        [(349, 203), (349, 226)],
        // seam
        [(208, 206), (206, 230), (205, 255), (205, 275)],
        // bandSeam
        [(265, 287), (252, 300), (245, 313), (243, 326)],
        // bandEnd
        [(340, 300), (341, 312), (349, 322), (362, 329), (378, 334)],
        // bandTick
        [(377, 311), (376, 323), (377, 335)],
        // strapA
        [(118, 278), (121, 305), (126, 335), (131, 360), (135, 375)],
        // strapB
        [(123, 278), (128, 305), (135, 335), (143, 360), (149, 373)],
        // strapEnd
        [(135, 375), (141, 378), (149, 373)],
    ]
}
