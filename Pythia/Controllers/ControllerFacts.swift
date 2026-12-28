//
//  ControllerFacts.swift
//  Pythia
//
//  What the system says about the controllers it has handed the app, in plain text for the test
//  log: each one's name and kind, and every control it has by the system's own name for it.
//  It is how a controller that is not at hand (a Joy-Con pair, say) is known well
//  enough to be read in full: which of its buttons the system passes on, and under what names.
//  Names of controls only: nothing that says whose controller it is.
//

import GameController

enum ControllerFacts {
    /// Whether a controller the system reads is connected: a pad with sticks and buttons.
    static var systemPadConnected: Bool {
        GCController.controllers().contains { $0.extendedGamepad != nil }
    }

    /// One block per controller, for the test log.
    static func describe() -> String {
        let pads = GCController.controllers()
        guard !pads.isEmpty else { return "no controller through \(ThisDevice.system)" }
        return pads.map { pad in
            let profile = pad.physicalInputProfile
            var lines = ["\(pad.vendorName ?? "controller") (\(pad.productCategory))"
                + (pad.extendedGamepad != nil ? ", extended" : pad.microGamepad != nil ? ", micro" : ", no gamepad profile")
                + (pad.motion != nil ? ", motion" : "") + (pad.haptics != nil ? ", haptics" : "")
                + (pad.battery.map { ", battery \(Int(($0.batteryLevel * 100).rounded()))%" } ?? "")]
            lines.append("  buttons: " + profile.buttons.keys.sorted().joined(separator: ", "))
            lines.append("  pads and sticks: " + profile.dpads.keys.sorted().joined(separator: ", "))
            lines.append("  axes: " + profile.axes.keys.sorted().joined(separator: ", "))
            return lines.joined(separator: "\n")
        }.joined(separator: "\n")
    }
}
