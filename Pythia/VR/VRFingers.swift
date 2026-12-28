//
//  VRFingers.swift
//  Pythia
//
//  The wearer's fingers, for the hand a VR game draws on a controller.
//
//  A game that draws hands shows each finger as the PC's driver tells it. The
//  driver gets a bare hand's joints from the stream, but none for a hand that
//  holds a controller (found in a session of Half-Life: Alyx:
//  twenty minutes of "the hand is not seen"). So while controllers are in use
//  this tells the PC what the headset knows of those hands, thirty times a
//  second, over the channel the system's VR session has for an app and the
//  program at the other end: the driver opens one under a name both know.
//
//  Two things are told:
//
//  - How far each finger is closed, as the headset's hand tracking sees it.
//    Five numbers a hand, not the hand's shape: the driver shows a hand that
//    stays on the controller with each finger closed that far.
//  - Which fingers the controller itself feels resting on it. A PlayStation VR2
//    Sense controller feels the thumb on its stick and buttons, the index
//    finger on its trigger and the middle finger on its grip without a press.
//
//  The first session with this (2026-12-25, build 202612250623): the channel
//  opened at both ends, and hand tracking gave nothing at all for two and a
//  half minutes with both controllers held ("not seen", nothing sent). What it
//  did give was not counted then; it is now, with what the controllers feel,
//  in the test log every five seconds ("VR FINGERS").
//
//  What the counts showed (2026-12-25, build 202612250651): the headset follows
//  a hand only while it holds no controller, and the app is given none of the
//  controllers' inputs while a game is on. So the PC is also told, with every
//  message, whether the wearer left the choice of hands or controllers on
//  Automatic: then a hand that puts its controller down plays as itself, with
//  all its fingers, until the controller is picked up again.
//

#if canImport(FoveatedStreaming)
import ARKit
import Foundation
import FoveatedStreaming
import GameController
import simd

@available(visionOS 26.4, *)
@MainActor
final class VRFingers {
    static let shared = VRFingers()

    /// The name of the channel, the same sixteen bytes in the PC's driver (PythiaHost.h).
    static let channelName = UUID(uuid: (0x50, 0x50, 0x50, 0x50, 0x59, 0x59, 0x54, 0x54,
                                         0x48, 0x49, 0x41, 0x46, 0x4E, 0x47, 0x52, 0x53))

    /// How far each finger of one hand is closed, thumb first: 0 held straight, 1 closed round a controller.
    private struct Hand {
        var curl: [Float] = [0, 0, 0, 0, 0]
        var seenAt = Date.distantPast
        var isSeen: Bool { Date().timeIntervalSince(seenAt) < 0.25 }
    }

    /// What hand tracking gave for one hand since the last report, whatever it was worth.
    private struct Given {
        var updates = 0
        var tracked = 0
        var withJoints = 0
        var words: String {
            updates == 0 ? "nothing" : "\(updates) updates, \(tracked) tracked, \(withJoints) with joints"
        }
    }

    /// Which fingers one controller feels on it.
    struct Felt: Equatable {
        var thumb = false
        var index = false
        var middle = false
    }

    /// What one controller said since the last report, to tell a controller that is read here from
    /// one that is not (its inputs may not reach an app whose window is closed for the game).
    private struct Heard {
        var trigger: Float = 0
        var grip: Float = 0
        var changes = 0
        var last = Felt()
    }

    private var left = Hand()
    private var right = Hand()
    private var givenLeft = Given()
    private var givenRight = Given()
    private var feltLeft: Felt?
    private var feltRight: Felt?
    private var heardLeft = Heard()
    private var heardRight = Heard()
    /// Inputs that were felt while not pressed at all: the ones a controller senses by touch.
    private var feltUnpressed = Set<String>()
    private var saidInputs = Set<String>()
    private var provider: HandTrackingProvider?
    private var channel: FoveatedStreamingSession.MessageChannel?
    private var sent = 0
    private var channelNote = "not looked for yet"
    private var running = false

    /// Reads the hands and the controllers and tells the PC until the task is cancelled. One at a time.
    func run() async {
        guard !running else { return }
        running = true
        sent = 0
        defer {
            running = false
            channel = nil
            provider = nil
        }

        // Telling and saying go on their own clock, whether or not hand tracking gives anything.
        let telling = Task { @MainActor [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self else { return }
                self.feel()
                self.send()
                ticks += 1
                if ticks % 150 == 0 { self.report() }      // every five seconds
            }
        }
        defer { telling.cancel() }

        guard HandTrackingProvider.isSupported else {
            say("Hand tracking is not there on this device. The controllers are still read.")
            return await untilCancelled()
        }
        let session = ARKitSession()
        let provider = HandTrackingProvider()
        do {
            try await session.run([provider])
        } catch {
            say("Pythia may not follow your hands (\(error.localizedDescription)). Allow it in Settings, Apps, Pythia. The controllers are still read.")
            return await untilCancelled()
        }
        self.provider = provider
        say("Reading the fingers and the controllers for the PC.")

        for await update in provider.anchorUpdates {
            let anchor = update.anchor
            let isLeft = anchor.chirality == .left
            var given = isLeft ? givenLeft : givenRight
            given.updates += 1
            if anchor.isTracked { given.tracked += 1 }
            if anchor.handSkeleton != nil { given.withJoints += 1 }
            if isLeft { givenLeft = given } else { givenRight = given }

            guard anchor.isTracked, let skeleton = anchor.handSkeleton else { continue }
            func position(_ name: HandSkeleton.JointName) -> SIMD3<Float> {
                let joint = anchor.originFromAnchorTransform * skeleton.joint(name).anchorFromJointTransform
                return [joint.columns.3.x, joint.columns.3.y, joint.columns.3.z]
            }
            // Each finger from its knuckle out to its tip, along the three bones between.
            func finger(_ knuckle: HandSkeleton.JointName, _ middle: HandSkeleton.JointName,
                        _ last: HandSkeleton.JointName, _ tip: HandSkeleton.JointName) -> Float {
                let (a, b, c, d) = (position(knuckle), position(middle), position(last), position(tip))
                return Self.fingerCurl(tipToKnuckle: distance(d, a), length: distance(a, b) + distance(b, c) + distance(c, d))
            }
            var hand = Hand()
            hand.curl = [
                Self.thumbCurl(tipToIndexKnuckle: distance(position(.thumbTip), position(.indexFingerKnuckle)),
                               palmWidth: distance(position(.indexFingerKnuckle), position(.littleFingerKnuckle))),
                finger(.indexFingerKnuckle, .indexFingerIntermediateBase, .indexFingerIntermediateTip, .indexFingerTip),
                finger(.middleFingerKnuckle, .middleFingerIntermediateBase, .middleFingerIntermediateTip, .middleFingerTip),
                finger(.ringFingerKnuckle, .ringFingerIntermediateBase, .ringFingerIntermediateTip, .ringFingerTip),
                finger(.littleFingerKnuckle, .littleFingerIntermediateBase, .littleFingerIntermediateTip, .littleFingerTip),
            ]
            hand.seenAt = Date()
            if isLeft { left = hand } else { right = hand }
        }
    }

    /// Hand tracking is not to be had: the controllers go on being read until the game is over.
    private func untilCancelled() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
        }
    }

    // MARK: The measures, the same as the PC's driver uses for a bare hand (PythiaHost.h)

    /// Straight, a fingertip is as far from its knuckle as the finger is long; round a controller's
    /// grip about three quarters of that. Closed round a controller counts as fully closed.
    static func fingerCurl(tipToKnuckle: Float, length: Float) -> Float {
        guard length > 0 else { return 0 }
        return min(max((0.97 - tipToKnuckle / length) / 0.24, 0), 1)
    }

    /// The thumb hardly bends: by how near its tip is to the index finger's knuckle, against the
    /// width of the palm.
    static func thumbCurl(tipToIndexKnuckle: Float, palmWidth: Float) -> Float {
        guard palmWidth > 0 else { return 0 }
        return min(max((1.05 - tipToIndexKnuckle / palmWidth) / 0.5, 0), 1)
    }

    /// 'P' 'F', a version, which hands are seen (bit 0 the left, bit 1 the right), then five bytes a
    /// hand, left first, 0 held straight to 255 closed; then a byte a controller, left first, for
    /// what it feels: bit 7 that it is read at all, bit 0 the thumb, bit 1 the index finger on the
    /// trigger, bit 2 the middle finger on the grip. Then a byte of what the wearer chose: bit 0
    /// that a hand which is seen plays as itself (the choice of hands or controllers is on
    /// Automatic), so that a hand that puts its controller down goes on playing.
    static func message(left: [Float]?, right: [Float]?, leftFelt: Felt? = nil, rightFelt: Felt? = nil,
                        freeHandsPlay: Bool = false) -> Data {
        var bytes: [UInt8] = [0x50, 0x46, 1, (left == nil ? 0 : 1) | (right == nil ? 0 : 2)]
        for hand in [left, right] {
            for index in 0..<5 {
                let curl = hand.map { $0.indices.contains(index) ? $0[index] : 0 } ?? 0
                bytes.append(UInt8((min(max(curl, 0), 1) * 255).rounded()))
            }
        }
        for felt in [leftFelt, rightFelt] {
            guard let felt else {
                bytes.append(0)
                continue
            }
            bytes.append(0x80 | (felt.thumb ? 1 : 0) | (felt.index ? 2 : 0) | (felt.middle ? 4 : 0))
        }
        bytes.append(freeHandsPlay ? 1 : 0)
        return Data(bytes)
    }

    // MARK: What the controllers feel

    /// Reads each tracked controller: a finger is on a part when the part says it is touched, or
    /// is pressed at all. The trigger is the index finger's, the grip the middle finger's, and the
    /// stick and every other button the thumb's.
    private func feel() {
        var left: Felt?
        var right: Felt?
        for controller in VRControllers.tracked() {
            let name = controller.vendorName ?? controller.productCategory
            let profile = controller.physicalInputProfile
            var felt = Felt()
            var trigger: Float = 0
            var grip: Float = 0
            for (key, button) in profile.buttons {
                let on = button.isTouched || button.isPressed || button.value > 0.02
                if button.isTouched && !button.isPressed && button.value < 0.02 { feltUnpressed.insert(key) }
                let word = key.lowercased()
                if word.contains("trigger") {
                    felt.index = felt.index || on
                    trigger = max(trigger, button.value)
                } else if word.contains("grip") || word.contains("shoulder") {
                    felt.middle = felt.middle || on
                    grip = max(grip, button.value)
                } else if on {
                    felt.thumb = true
                }
            }
            for stick in profile.dpads.values where abs(stick.xAxis.value) > 0.15 || abs(stick.yAxis.value) > 0.15 {
                felt.thumb = true
            }
            // By the "(L)" or "(R)" in its name; one that says neither takes the free side.
            let isLeft = name.hasSuffix("(L)") || (!name.hasSuffix("(R)") && left == nil)
            var heard = isLeft ? heardLeft : heardRight
            heard.trigger = max(heard.trigger, trigger)
            heard.grip = max(heard.grip, grip)
            if felt != heard.last {
                heard.changes += 1
                heard.last = felt
            }
            if isLeft {
                left = felt
                heardLeft = heard
            } else {
                right = felt
                heardRight = heard
            }
            if !saidInputs.contains(name) {
                saidInputs.insert(name)
                say("Inputs of \(name): buttons \(profile.buttons.keys.sorted().joined(separator: ", "))"
                    + "; sticks \(profile.dpads.keys.sorted().joined(separator: ", "))"
                    + "; axes \(profile.axes.keys.sorted().joined(separator: ", "))")
            }
        }
        feltLeft = left
        feltRight = right
    }

    // MARK: Sending

    private func send() {
        let session = VRSessionHolder.shared.session
        guard session.status == .connected else {
            channel = nil
            channelNote = "no VR session"
            return
        }
        if channel == nil || channel?.channelStatus == .closed {
            // By its name; and if the PC offers exactly one channel under another, that one (the
            // driver opens no other, and a name can come out written the other way round).
            let offered = session.availableMessageChannels
            let name = FoveatedStreamingSession.MessageChannel.ID(Self.channelName)
            let pick = offered.contains(name) ? name : (offered.count == 1 ? offered.first : nil)
            channel = pick.flatMap { session.messageChannel(for: $0) }
            channelNote = channel != nil ? (pick == name ? "open" : "open (under another name)")
                : offered.isEmpty ? "the PC offers none: its VR driver is from before it had one"
                : "the PC offers \(offered.count), none of them this one"
        }
        guard let channel, channel.channelStatus == .ready else { return }
        guard left.isSeen || right.isSeen || feltLeft != nil || feltRight != nil else { return }
        do {
            try channel.sendMessage(Self.message(left: left.isSeen ? left.curl : nil, right: right.isSeen ? right.curl : nil,
                                                 leftFelt: feltLeft, rightFelt: feltRight,
                                                 freeHandsPlay: VRControllers.shared.input == .auto))
            sent += 1
        } catch {
            channelNote = "sending failed: \(error.localizedDescription)"
            self.channel = nil
        }
    }

    private func report() {
        func fingers(_ hand: Hand) -> String {
            hand.isSeen ? hand.curl.map { String(format: "%.1f", $0) }.joined(separator: " ") : "not seen"
        }
        func controller(_ felt: Felt?, _ heard: Heard) -> String {
            guard let felt else { return "not read by Pythia" }
            return "thumb \(felt.thumb ? "on" : "off"), index \(felt.index ? "on" : "off"), middle \(felt.middle ? "on" : "off")"
                + String(format: "; since the last report: %d changes, trigger up to %.2f, grip up to %.2f", heard.changes, heard.trigger, heard.grip)
        }
        var latest = "not asked"
        if let anchors = provider?.latestAnchors {
            func words(_ anchor: HandAnchor?) -> String {
                guard let anchor else { return "none" }
                return (anchor.isTracked ? "tracked" : "not tracked") + (anchor.handSkeleton == nil ? ", no joints" : ", joints")
            }
            latest = "left \(words(anchors.leftHand)), right \(words(anchors.rightHand))"
        }
        say("""
            Channel to the PC: \(channelNote). Sent so far: \(sent).
            Left fingers (thumb to little finger, 0 straight to 1 closed): \(fingers(left))
            Right fingers: \(fingers(right))
            Hand tracking gave since the last report: left \(givenLeft.words); right \(givenRight.words). Latest: \(latest).
            Left controller: \(controller(feltLeft, heardLeft))
            Right controller: \(controller(feltRight, heardRight))
            Felt without a press so far: \(feltUnpressed.isEmpty ? "nothing" : feltUnpressed.sorted().joined(separator: ", "))
            A hand that lets go of its controller: \(VRControllers.shared.input == .auto ? "plays as itself" : "is left to the controller")
            """)
        givenLeft = Given()
        givenRight = Given()
        heardLeft = Heard(last: heardLeft.last)
        heardRight = Heard(last: heardRight.last)
    }

    private func say(_ words: String) {
        TestLog.send("VR FINGERS\n" + words, toHostAt: VRHandAdjust.address, always: true)
    }
}
#endif
