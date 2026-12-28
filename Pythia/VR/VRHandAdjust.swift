//
//  VRHandAdjust.swift
//  Pythia
//
//  Where the "controller" sits in a bare hand during a VR session. A game with no
//  bindings for bare hands is told the hand is a controller, and draws its gun or
//  tool where that controller would be; six numbers a hand say how the hand
//  holds it. The PC keeps the numbers (SteamVR's driver reads them), and the
//  headset changes them in the adjust window, one hand at a time.
//
//  Part of the VR test. The line to the PC is the test receiver's, plain text
//  over the home network; the real route goes through Pythia Host.
//

import SwiftUI
import simd

enum VRHand: String, CaseIterable, Identifiable {
    case right, left

    var id: String { rawValue }
    /// 1 for the right hand, -1 for the left: the numbers are the right hand's, mirrored.
    var side: Float { self == .right ? 1 : -1 }
    var title: String { self == .right ? "Right hand" : "Left hand" }
    var other: VRHand { self == .right ? .left : .right }
}

/// The hand a game draws for itself when it is told a bare hand is a controller.
enum VRGlove: String, CaseIterable, Identifiable {
    /// A hand holding the controller, as the game's makers saw it, pulling the trigger with a pinch.
    case grip
    /// The wearer's own fingers.
    case fingers
    /// None in sight.
    case hidden

    var id: String { rawValue }
    var title: String {
        switch self {
        case .grip: return "Holding it"
        case .fingers: return "My fingers"
        case .hidden: return "Hidden"
        }
    }
}

/// What stands in for a controller's grip button. The trigger is always an index-finger pinch.
enum VRGripGesture: String, CaseIterable, Identifiable {
    case middle
    case fist
    case none

    var id: String { rawValue }
    var title: String {
        switch self {
        case .middle: return "Middle pinch"
        case .fist: return "Fist"
        case .none: return "Off"
        }
    }
}

/// One hand's six numbers, in right-hand terms (the left hand is the mirror image).
/// Turns in degrees, shifts in centimetres, in the directions of a pistol held upright:
/// `pitch` tilts the barrel up, `yaw` turns it inward, `roll` leans it inward, `x` is outward
/// (toward the back of the hand), `y` toward the thumb, `z` toward the wrist.
struct VRHandValues: Equatable {
    var pitch = 0.0
    var yaw = 0.0
    var roll = 0.0
    var x = 0.0
    var y = 0.0
    var z = 0.0

    static let names = ["pitch", "yaw", "roll", "x", "y", "z"]
    static let shiftLimit = 15.0

    /// Turns kept to half a degree and within one turn, shifts to a millimetre and within reach.
    mutating func tidy() {
        pitch = min(max((pitch * 2).rounded() / 2, -89), 89)
        yaw = Self.withinHalfTurn((yaw * 2).rounded() / 2)
        roll = Self.withinHalfTurn((roll * 2).rounded() / 2)
        x = min(max((x * 10).rounded() / 10, -Self.shiftLimit), Self.shiftLimit)
        y = min(max((y * 10).rounded() / 10, -Self.shiftLimit), Self.shiftLimit)
        z = min(max((z * 10).rounded() / 10, -Self.shiftLimit), Self.shiftLimit)
    }

    static func withinHalfTurn(_ degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    subscript(name: String) -> Double {
        get {
            switch name {
            case "pitch": return pitch
            case "yaw": return yaw
            case "roll": return roll
            case "x": return x
            case "y": return y
            default: return z
            }
        }
        set {
            switch name {
            case "pitch": pitch = newValue
            case "yaw": yaw = newValue
            case "roll": roll = newValue
            case "x": x = newValue
            case "y": y = newValue
            default: z = newValue
            }
        }
    }

    /// As the PC's receiver reads them: turns in degrees, shifts in metres. `prefix` is "left."
    /// for the left hand's own numbers.
    func wire(prefix: String) -> [String] {
        ["\(prefix)pitch=\(pitch)", "\(prefix)yaw=\(yaw)", "\(prefix)roll=\(roll)",
         "\(prefix)x=\(x / 100)", "\(prefix)y=\(y / 100)", "\(prefix)z=\(z / 100)"]
    }

    init() {}

    /// From the receiver's answer. Nil when the six numbers are not all there.
    init?(wire: String, prefix: String) {
        var seen = Set<String>()
        for line in wire.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].hasPrefix(prefix), let number = Double(parts[1]) else { continue }
            let name = String(parts[0].dropFirst(prefix.count))
            guard Self.names.contains(name) else { continue }
            self[name] = ["x", "y", "z"].contains(name) ? number * 100 : number
            seen.insert(name)
        }
        guard seen.count == Self.names.count else { return nil }
        tidy()
    }
}

/// Both hands' numbers, shared by the adjust window and the rings in the VR space.
@MainActor
@Observable
final class VRHandAdjust {
    static let shared = VRHandAdjust()

    private(set) var right = VRHandValues()
    private(set) var left = VRHandValues()
    /// The hand being adjusted: one at a time.
    var hand = VRHand.right
    /// The hand the game draws. The PC keeps it; this is what it last said or was last told.
    private(set) var glove = VRGlove.grip
    private(set) var grip = VRGripGesture.middle
    /// Pythia's panel in VR is open. The game gets no trigger, grip or menu from the hands meanwhile.
    private(set) var hudOpen = false
    /// The adjust window is open. The game then gets no trigger, grip or menu from the hands, so the
    /// pinches that work the window are not also shots.
    private(set) var isAdjusting = false
    /// Draw the rings on the hand being adjusted, in the VR space, while the window is open.
    var showsRingsOnHand = true
    /// What went wrong with the last change, when the PC did not take it.
    private(set) var note: String?
    /// Why the rings cannot be drawn on the hand, when they cannot.
    var ringsNote: String?
    /// What the other hand's fingers are on at the gizmo, for the words beside it: "Turn", "Turn 12.5°".
    var gizmoWords: String?

    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var unsent = false
    @ObservationIgnored private var keepingPause: Task<Void, Never>?
    @ObservationIgnored private var keepingHudPause: Task<Void, Never>?

    private static func key(_ hand: VRHand, _ name: String) -> String {
        hand == .right ? "pythia.vr.hand." + name : "pythia.vr.hand.left." + name
    }

    private init() {
        let defaults = UserDefaults.standard
        for name in VRHandValues.names {
            right[name] = defaults.double(forKey: Self.key(.right, name))
            // Until the left hand is set by itself, it is the right hand's mirror image.
            left[name] = defaults.object(forKey: Self.key(.left, name)) as? Double ?? right[name]
        }
        right.tidy()
        left.tidy()
    }

    func values(for hand: VRHand) -> VRHandValues {
        hand == .right ? right : left
    }

    /// The numbers of the hand being adjusted.
    var values: VRHandValues { values(for: hand) }

    /// Changes the numbers of the hand being adjusted and tells the PC.
    func change(_ edit: (inout VRHandValues) -> Void) {
        var next = values
        edit(&next)
        next.tidy()
        guard next != values else { return }
        if hand == .right { right = next } else { left = next }
        keep()
        send()
    }

    func reset() {
        change { $0 = VRHandValues() }
    }

    /// A choice goes to the PC by itself, without the numbers: it can be made from the panel in
    /// VR, where the numbers here need not be the running game's.
    func choose(_ glove: VRGlove) {
        guard glove != self.glove else { return }
        self.glove = glove
        tell("glove=\(glove.rawValue)")
    }

    func choose(_ grip: VRGripGesture) {
        guard grip != self.grip else { return }
        self.grip = grip
        tell("grip=\(grip.rawValue)")
    }

    private func tell(_ line: String) {
        Task {
            let answer = await VRHands.ask(sending: line)
            note = answer == nil ? "The PC did not answer. The change was not taken." : nil
        }
    }

    /// The panel in VR opened or was put away. Open, the game's hand inputs are held back, and as
    /// the PC lets a pause run out after a few seconds it is repeated for as long as it is open.
    func setHudOpen(_ open: Bool) {
        guard open != hudOpen else { return }
        hudOpen = open
        keepingHudPause?.cancel()
        keepingHudPause = nil
        if open {
            keepingHudPause = Task {
                // What the PC has for the running game: the panel shows it.
                await takeFromPC()
                while !Task.isCancelled {
                    _ = await VRHands.ask(sending: "pause=1")
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        } else {
            // Not at once: the pinch that put the panel away is still in the fingers, and the game
            // must not take it for its own. The PC also waits for the fingers to part.
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                if !hudOpen && !isAdjusting { _ = await VRHands.ask(sending: "pause=0") }
            }
        }
    }

    /// The other hand gets the same hold, mirrored.
    func copyToOtherHand() {
        let mine = values
        if hand == .right { left = mine } else { right = mine }
        keep()
        send()
    }

    /// Takes the PC's own numbers: it is the one that keeps them.
    func load() {
        Task { await takeFromPC() }
    }

    private func takeFromPC() async {
        guard let answer = await VRHands.ask(sending: nil) else { return }
        if let theirs = VRHandValues(wire: answer, prefix: "") { right = theirs }
        if let theirs = VRHandValues(wire: answer, prefix: "left.") { left = theirs }
        for line in answer.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("glove="), let theirs = VRGlove(rawValue: String(line.dropFirst(6))) { glove = theirs }
            if line.hasPrefix("grip="), let theirs = VRGripGesture(rawValue: String(line.dropFirst(5))) { grip = theirs }
        }
        keep()
    }

    /// The adjust window opened: start from the PC's numbers and hold the game's inputs back. The PC
    /// lets the pause run out after a few seconds, so it is repeated for as long as the window is open.
    func beginAdjusting() {
        guard !isAdjusting else { return }
        isAdjusting = true
        keepingPause = Task {
            // The PC's numbers first: nothing of ours is sent over them.
            await takeFromPC()
            while !Task.isCancelled {
                send()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func endAdjusting() {
        guard isAdjusting else { return }
        isAdjusting = false
        keepingPause?.cancel()
        keepingPause = nil
        // The numbers as they now are; the pause stays for as long as the panel is open, and is
        // let go by the panel when it closes.
        send(keepingPause: true)
    }

    private func keep() {
        let defaults = UserDefaults.standard
        for name in VRHandValues.names {
            defaults.set(right[name], forKey: Self.key(.right, name))
            defaults.set(left[name], forKey: Self.key(.left, name))
        }
    }

    private var wire: String {
        (right.wire(prefix: "") + left.wire(prefix: "left.")
            + ["glove=\(glove.rawValue)"] + (isAdjusting || hudOpen || holdsPause ? ["pause=1"] : []))
            .joined(separator: "\n")
    }

    /// The last numbers after adjusting go without a word about the pause: it is not theirs to end.
    @ObservationIgnored private var holdsPause = false

    /// One request at a time, always ending with the newest numbers: a drag changes them many
    /// times a second, and only where it ends matters.
    private func send(keepingPause: Bool = false) {
        holdsPause = keepingPause
        unsent = true
        guard sending == nil else { return }
        sending = Task {
            while unsent {
                unsent = false
                let answer = await VRHands.ask(sending: wire)
                note = answer == nil ? "The PC did not answer. The numbers were not taken." : nil
                try? await Task.sleep(for: .milliseconds(40))
            }
            sending = nil
        }
    }

    /// The address of the PC the hands belong to, for the test log.
    static var address: String {
        guard let host = VRPlay.shared.handsHost else { return "" }
        return host.activeAddress ?? host.address ?? ""
    }
}

/// The hand adjustment's line to the PC: the paired connection to Pythia Host, which keeps the
/// numbers (each game its own) and hands them to SteamVR while a game runs.
@MainActor
enum VRHands {
    /// Sends the numbers ("name=value" lines), or with nothing to send asks for the PC's own.
    /// Answers with the numbers the PC now has, or nil when it did not take them.
    static func ask(sending body: String?) async -> String? {
        #if DEBUG
        // The panel shown with made-up numbers must not hold back the hands of someone who is
        // really playing on the PC.
        if UserDefaults.standard.string(forKey: "pythia.debug.hud") != nil { return nil }
        #endif
        guard let host = VRPlay.shared.handsHost else { return nil }
        let lines = (body ?? "").split(whereSeparator: \.isNewline).map(String.init)
        let answer = await HostStore.shared.vrHands(on: host, sending: lines)
        // Every answer also says what the game is played with: hands, or the headset's controllers.
        if let answer { VRControllers.shared.took(answer: answer) }
        return answer
    }
}

/// The geometry the rings are drawn with: the fist's own frame, with the axes of a pistol held
/// upright (x outward for the right hand, y toward the thumb, z toward the wrist). Right-handed,
/// metres, column vectors.
enum VRHandFrame {
    /// A placement: turned (roll first, then pitch, then yaw) and then shifted. Given for the
    /// right hand (`side` 1) and mirrored for the left (`side` -1). Turns in radians.
    static func place(side: Float, pitch: Float = 0, yaw: Float = 0, roll: Float = 0,
                      x: Float = 0, y: Float = 0, z: Float = 0) -> simd_float4x4 {
        let turn = simd_quatf(angle: yaw * side, axis: [0, 1, 0])
            * simd_quatf(angle: pitch, axis: [1, 0, 0])
            * simd_quatf(angle: roll * side, axis: [0, 0, 1])
        var matrix = simd_float4x4(turn)
        matrix.columns.3 = [x * side, y, z, 1]
        return matrix
    }

    /// The middle of the fist seen from the wrist.
    static func fist(side: Float) -> simd_float4x4 {
        place(side: side, roll: .pi / 2, y: -0.025, z: -0.07)
    }

    /// The wrist (x across the hand, y out of its back, z away from the fingers), built from where
    /// four joints are, so that no joint's own axes are relied on.
    static func wrist(at wrist: SIMD3<Float>, middleKnuckle: SIMD3<Float>, indexKnuckle: SIMD3<Float>,
                      littleKnuckle: SIMD3<Float>, isLeft: Bool) -> simd_float4x4? {
        let forward = middleKnuckle - wrist
        let towardThumb = indexKnuckle - littleKnuckle
        var back = cross(forward, towardThumb)
        if isLeft { back = -back }
        guard length(forward) > 0.01, length(back) > 1e-6 else { return nil }
        let z = -normalize(forward)
        let y = normalize(back)
        let x = cross(y, z)
        return simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(wrist, 1)))
    }
}
