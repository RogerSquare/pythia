//
//  PadState.swift
//  Pythia
//
//  One controller at one instant, in the terms the Controllers screen draws:
//  which buttons are down, where the sticks and trackpads are, and a few facts
//  about the device. Made from what SDL reads (the Steam Controller) or from
//  what visionOS reports (everything else).
//

import GameController
import SwiftUI

enum PadButton: Hashable {
    case a, b, x, y
    case up, down, left, right
    case leftBumper, rightBumper
    case leftStick, rightStick
    case view, menu, home, quickAccess
    case leftPadClick, rightPadClick
    case leftTriggerClick, rightTriggerClick
    /// The four back grips: upper left, lower left, upper right, lower right.
    case l4, l5, r4, r5
}

struct PadState: Identifiable {
    enum Kind { case steam, standard }

    struct Touch {
        var touched: Bool
        /// 0 to 1 across and down the pad.
        var x: CGFloat
        var y: CGFloat
    }

    var id: String
    var name: String
    var kind: Kind
    var connection: String
    /// 0 to 100, nil when the controller does not say.
    var battery: Int?
    var worksInGames = true
    var hasMotion = false
    var hasRumble = false

    var pressed: Set<PadButton> = []
    /// -1 to 1, right and up positive.
    var leftStick = CGPoint.zero
    var rightStick = CGPoint.zero
    /// 0 to 1.
    var leftTrigger: CGFloat = 0
    var rightTrigger: CGFloat = 0
    var leftPad: Touch?
    var rightPad: Touch?
}

extension PadState {
    /// From SDL's reading of a controller it talks to directly.
    init(direct pad: PYProbePad, index: Int) {
        id = "direct-\(index)"
        name = pad.name
        kind = pad.type == "steam" ? .steam : .standard
        connection = "Bluetooth, straight to Pythia"
        battery = pad.batteryPercent >= 0 ? Int(pad.batteryPercent) : nil
        hasMotion = pad.hasMotion
        hasRumble = true

        let names: [String: PadButton] = [
            "a": .a, "b": .b, "x": .x, "y": .y,
            "dpup": .up, "dpdown": .down, "dpleft": .left, "dpright": .right,
            "leftshoulder": .leftBumper, "rightshoulder": .rightBumper,
            "leftstick": .leftStick, "rightstick": .rightStick,
            "back": .view, "start": .menu, "guide": .home, "misc1": .quickAccess,
            // SDL's names for the 2026 Steam Controller's extras.
            "touchpad": .leftPadClick, "misc2": .rightPadClick,
            "misc3": .leftTriggerClick, "misc4": .rightTriggerClick,
            "paddle1": .r4, "paddle2": .l4, "paddle3": .r5, "paddle4": .l5,
        ]
        pressed = Set(pad.pressed.compactMap { names[$0] })

        let axes = pad.axes.map { CGFloat($0.doubleValue) }
        if axes.count >= 6 {
            leftStick = CGPoint(x: axes[0], y: -axes[1])        // SDL's down is positive
            rightStick = CGPoint(x: axes[2], y: -axes[3])
            leftTrigger = max(0, axes[4])
            rightTrigger = max(0, axes[5])
        }
        let touches = pad.touches.map { values -> Touch in
            let v = values.map { CGFloat($0.doubleValue) }
            return Touch(touched: v.count > 0 && v[0] > 0, x: v.count > 1 ? v[1] : 0.5, y: v.count > 2 ? v[2] : 0.5)
        }
        if kind == .steam {
            leftPad = touches.count > 0 ? touches[0] : Touch(touched: false, x: 0.5, y: 0.5)
            rightPad = touches.count > 1 ? touches[1] : Touch(touched: false, x: 0.5, y: 0.5)
        }
    }

    /// From a controller visionOS supports itself.
    init(system controller: GCController, index: Int) {
        id = "system-\(index)"
        name = controller.vendorName ?? "Controller"
        kind = .standard
        connection = "Through \(ThisDevice.system)"
        battery = controller.battery.map { Int(($0.batteryLevel * 100).rounded()) }
        hasMotion = controller.motion != nil
        hasRumble = controller.haptics != nil

        guard let pad = controller.extendedGamepad else { return }
        func mark(_ button: PadButton, _ element: GCControllerButtonInput?) {
            if element?.isPressed == true { pressed.insert(button) }
        }
        mark(.a, pad.buttonA); mark(.b, pad.buttonB); mark(.x, pad.buttonX); mark(.y, pad.buttonY)
        mark(.up, pad.dpad.up); mark(.down, pad.dpad.down); mark(.left, pad.dpad.left); mark(.right, pad.dpad.right)
        mark(.leftBumper, pad.leftShoulder); mark(.rightBumper, pad.rightShoulder)
        mark(.leftStick, pad.leftThumbstickButton); mark(.rightStick, pad.rightThumbstickButton)
        mark(.view, pad.buttonOptions); mark(.menu, pad.buttonMenu); mark(.home, pad.buttonHome)
        leftStick = CGPoint(x: CGFloat(pad.leftThumbstick.xAxis.value), y: CGFloat(pad.leftThumbstick.yAxis.value))
        rightStick = CGPoint(x: CGFloat(pad.rightThumbstick.xAxis.value), y: CGFloat(pad.rightThumbstick.yAxis.value))
        leftTrigger = CGFloat(pad.leftTrigger.value)
        rightTrigger = CGFloat(pad.rightTrigger.value)
    }

    #if DEBUG
    /// A Steam Controller with input that moves by itself, for looking at the screen without one.
    static func sample(at time: TimeInterval) -> PadState {
        var state = PadState(id: "sample", name: "Steam Controller", kind: .steam,
                             connection: "Bluetooth, straight to Pythia", battery: 82)
        state.hasMotion = true
        state.hasRumble = true
        let cycle: [PadButton] = [.a, .rightBumper, .up, .l4, .leftPadClick, .y, .menu, .r5]
        state.pressed = [cycle[Int(time) % cycle.count]]
        state.leftStick = CGPoint(x: cos(time * 1.4) * 0.9, y: sin(time * 1.4) * 0.9)
        state.rightStick = CGPoint(x: 0.35, y: -0.2)
        state.leftTrigger = CGFloat((sin(time) + 1) / 2)
        state.rightTrigger = 0.15
        state.leftPad = Touch(touched: false, x: 0.5, y: 0.5)
        state.rightPad = Touch(touched: true, x: 0.5 + CGFloat(cos(time * 2)) * 0.3, y: 0.5 + CGFloat(sin(time * 2)) * 0.3)
        return state
    }

    /// The same controller with every button held, both triggers pulled and both pads touched.
    static var sampleEverythingHeld: PadState {
        var state = sample(at: 0)
        state.pressed = [.a, .b, .x, .y, .up, .down, .left, .right, .leftBumper, .rightBumper,
                         .leftStick, .rightStick, .view, .menu, .home, .quickAccess,
                         .leftPadClick, .rightPadClick, .leftTriggerClick, .rightTriggerClick,
                         .l4, .l5, .r4, .r5]
        state.leftTrigger = 1
        state.rightTrigger = 0.6
        state.leftStick = CGPoint(x: -1, y: 0)
        state.rightStick = CGPoint(x: 0.7, y: 0.7)
        state.leftPad = Touch(touched: true, x: 0.1, y: 0.1)
        state.rightPad = Touch(touched: true, x: 0.9, y: 0.9)
        return state
    }
    #endif
}
