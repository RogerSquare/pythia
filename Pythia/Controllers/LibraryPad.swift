//
//  LibraryPad.swift
//  Pythia
//
//  Lets a controller move through the library: left and right along the row
//  of games, and its bottom face button to start the one chosen.
//
//  visionOS does not hand the Steam Controller to apps, so nothing in the
//  system moves a focus around for it. This reads it the way a stream does,
//  through the reader that is kept running for the life of the app, and
//  reports plain moves. Controllers visionOS does support (Xbox, DualSense)
//  are read through Apple's framework and treated the same.
//
//  Reading it here has a second use. With nobody reading, the controller's
//  Bluetooth link is dropped between games and made again when the next one
//  starts, and for half a minute after a fresh link the headset's Wi-Fi
//  stutters. Read all the while the library is open, the link stays up.
//

import Foundation
import GameController

@MainActor
final class LibraryPad {
    enum Move: Equatable {
        case left, right, up, down, select
        /// The button beside the bottom one: out of where one is, as on the Deck.
        case back
        /// The top face button: the options of the game the controller is on.
        case options
        /// The shoulder buttons step through the tabs, as on the Deck.
        case previousTab, nextTab
    }

    /// Called on the main thread for each move. A direction held down repeats.
    var onMove: ((Move) -> Void)?

    /// Controllers seen at the last look: read directly, and through Apple's framework.
    private(set) var directPads = 0
    private(set) var systemPads = 0
    var isScanning: Bool { askedToScan }

    private var timer: Timer?
    private var held: Move?
    private var nextRepeat = Date.distantFuture
    /// True until the button is seen up once: a press carried over from the game that just
    /// ended, or from the screen before, must not start anything.
    private var selectIsDown = true
    private var backIsDown = true
    private var optionsIsDown = true
    private var shoulderIsDown = true
    private var ticksWithoutPad = 0
    private var askedToScan = false

    private static let interval = 1.0 / 30
    private static let firstRepeat = 0.38
    private static let nextRepeat = 0.14

    func start() {
        guard timer == nil else { return }
        _ = ControllerProbe.shared.start()
        selectIsDown = true
        backIsDown = true
        optionsIsDown = true
        shoulderIsDown = true
        held = nil
        ticksWithoutPad = 0
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        runDebugMoves()
    }

    func stop() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        if askedToScan {
            ControllerProbe.shared.stopScanning()
            askedToScan = false
        }
        // The reader's own handles on the controllers: a stream opens its own.
        ControllerProbe.shared.stop()
    }

    private func tick() {
        var direction: Move?
        var select = false
        var back = false
        var options = false
        var shoulder: Move?

        // Controllers read directly (the Steam Controller). SDL's names for the buttons.
        let pads = ControllerProbe.shared.poll()
        for pad in pads {
            let pressed = Set(pad.pressed)
            let x = pad.axes.first?.doubleValue ?? 0
            let y = pad.axes.count > 1 ? pad.axes[1].doubleValue : 0      // SDL's up is negative
            if pressed.contains("dpup") || y < -0.7 { direction = .up }
            if pressed.contains("dpdown") || y > 0.7 { direction = .down }
            if pressed.contains("dpleft") || x < -0.6 { direction = .left }
            if pressed.contains("dpright") || x > 0.6 { direction = .right }
            if pressed.contains("a") { select = true }
            if pressed.contains("b") { back = true }
            if pressed.contains("y") { options = true }
            if pressed.contains("leftshoulder") { shoulder = .previousTab }
            if pressed.contains("rightshoulder") { shoulder = .nextTab }
        }
        // Controllers visionOS supports itself.
        for pad in GCController.controllers().compactMap(\.extendedGamepad) {
            let x = pad.leftThumbstick.xAxis.value
            let y = pad.leftThumbstick.yAxis.value                        // Apple's up is positive
            if pad.dpad.up.isPressed || y > 0.7 { direction = .up }
            if pad.dpad.down.isPressed || y < -0.7 { direction = .down }
            if pad.dpad.left.isPressed || x < -0.6 { direction = .left }
            if pad.dpad.right.isPressed || x > 0.6 { direction = .right }
            if pad.buttonA.isPressed { select = true }
            if pad.buttonB.isPressed { back = true }
            if pad.buttonY.isPressed { options = true }
            if pad.leftShoulder.isPressed { shoulder = .previousTab }
            if pad.rightShoulder.isPressed { shoulder = .nextTab }
        }

        directPads = pads.count
        systemPads = GCController.controllers().count
        #if os(iOS)
        // On a phone a controller the system reads is controller enough: nothing more is looked
        // for over Bluetooth while one is connected. (A scan every fifteen seconds is no cost
        // to a library, but it was still going when the game started.)
        keepLooking(found: !pads.isEmpty || ControllerFacts.systemPadConnected)
        #else
        keepLooking(found: !pads.isEmpty)
        #endif

        let now = Date()
        if direction != held {
            held = direction
            if let direction {
                onMove?(direction)
                nextRepeat = now.addingTimeInterval(Self.firstRepeat)
            }
        } else if let direction, now >= nextRepeat {
            onMove?(direction)
            nextRepeat = now.addingTimeInterval(Self.nextRepeat)
        }

        if select && !selectIsDown {
            onMove?(.select)
        }
        selectIsDown = select

        if back && !backIsDown {
            onMove?(.back)
        }
        backIsDown = back

        if options && !optionsIsDown {
            onMove?(.options)
        }
        optionsIsDown = options

        if let shoulder, !shoulderIsDown {
            onMove?(shoulder)
        }
        shoulderIsDown = shoulder != nil
    }

    /// The reader only notices a controller switched on later if a scan is running. Here, with
    /// no game on screen, a scan costs nothing: ask for one every so often until one is found.
    private func keepLooking(found: Bool) {
        if found {
            ticksWithoutPad = 0
            if askedToScan {
                ControllerProbe.shared.stopScanning()
                askedToScan = false
            }
            return
        }
        ticksWithoutPad += 1
        let every = Int(15 / Self.interval)
        if ticksWithoutPad == Int(3 / Self.interval) || ticksWithoutPad % every == 0 {
            ControllerProbe.shared.rescan()
            askedToScan = true
        }
    }

    /// `-pythia.debug.padMoves right,right,select` plays those moves a second apart, for
    /// simulator pictures: nothing there can hold a controller.
    private func runDebugMoves() {
        #if DEBUG
        guard let script = UserDefaults.standard.string(forKey: "pythia.debug.padMoves") else { return }
        let moves: [Move] = script.split(separator: ",").compactMap {
            switch $0.trimmingCharacters(in: .whitespaces) {
            case "left": return .left
            case "right": return .right
            case "up": return .up
            case "down": return .down
            case "l1": return .previousTab
            case "r1": return .nextTab
            case "select": return .select
            case "back": return .back
            case "options": return .options
            default: return nil
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            for move in moves {
                guard let self, self.timer != nil else {
                    NSLog("[Pythia debug] the scripted moves stopped: the pad is off")
                    return
                }
                NSLog("[Pythia debug] scripted move %@", String(describing: move))
                self.onMove?(move)
                try? await Task.sleep(for: .seconds(1))
            }
        }
        #endif
    }
}
