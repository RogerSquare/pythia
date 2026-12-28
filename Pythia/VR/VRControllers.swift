//
//  VRControllers.swift
//  Pythia
//
//  The headset's own tracked controllers in VR games: PlayStation VR2 Sense, the
//  pair visionOS follows in the room. The system's VR session sends where they
//  are and what is pressed to the PC by itself, once it has been asked for
//  "accessory tracking" (VRPlay asks). What is left to do here:
//
//  - say to the PC how many are switched on. A bare hand reaches the PC as a
//    controller too, so the PC cannot see which of the two the wearer means to
//    play with; the headset knows. On "Automatic" the PC gives games the
//    controllers while any are on, and the hands when none are.
//  - keep the wearer's own choice (Automatic, Hands, Controllers). The PC stores
//    it, with the other VR settings; this is what it last said or was told.
//

import Foundation
import GameController
import Observation

/// What a VR game is played with.
enum VRInput: String, CaseIterable, Identifiable {
    /// The controllers while any are switched on, bare hands when none are.
    case auto
    case hands
    case controllers

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Automatic"
        case .hands: return "Hands"
        case .controllers: return "Controllers"
        }
    }
}

/// What games on the PC are told the headset's controllers are.
enum VRControllerLike: String, CaseIterable, Identifiable {
    case sense
    case touch

    var id: String { rawValue }
    var title: String { self == .sense ? "PlayStation" : "Oculus Touch" }
}

/// Whether games on the PC are given a controller to draw in the wearer's hand. Some draw it
/// over their own gun or tool (Duck Season does); hidden, they are given nothing to draw.
enum VRControllerModel: String, CaseIterable, Identifiable {
    case shown
    case hidden

    var id: String { rawValue }
    var title: String { self == .shown ? "Shown" : "Hidden" }
}

/// One tracked controller that is switched on.
struct VRControllerUnit: Equatable, Identifiable {
    let name: String
    /// How full its battery is, 0 to 1, when it says.
    var battery: Double?

    var id: String { name }
    /// Which hand it is for, by the "(L)" or "(R)" the system puts in its name. Nil when it has neither.
    var isLeft: Bool? { name.hasSuffix("(L)") ? true : name.hasSuffix("(R)") ? false : nil }
    var side: String { isLeft == true ? "Left" : isLeft == false ? "Right" : name }
    var batteryWords: String? { battery.map { "\(Int(($0 * 100).rounded()))%" } }
}

@MainActor
@Observable
final class VRControllers {
    static let shared = VRControllers()

    /// The tracked controllers connected to the headset now.
    private(set) var units: [VRControllerUnit] = []
    /// The same by the names they give.
    var names: [String] { units.map(\.name) }
    /// What games are told they are, as the PC keeps it. Nil until the PC has said, and with a
    /// Pythia Host that cannot be asked.
    private(set) var like: VRControllerLike?
    /// Whether games are given a controller to draw, as the PC keeps it. Nil until the PC has
    /// said, and with a Pythia Host from before it could be asked.
    private(set) var model: VRControllerModel?
    /// What the SteamVR that is running started with: the PC's driver reads these two when
    /// SteamVR starts and not again, so a choice made in a game waits for the game's next start.
    private(set) var startedLike: VRControllerLike?
    private(set) var startedModel: VRControllerModel?
    /// A VR game has just begun and the PC has not yet said what it keeps.
    @ObservationIgnored private var awaitsStart = false
    /// The wearer's choice, as the PC keeps it.
    private(set) var input = VRInput.auto
    /// Games are getting the controllers and not the hands, as far as the PC has said.
    private(set) var inUse = false
    /// The PC's Pythia Host answered without a word about controllers: it is from before it knew them.
    private(set) var hostTooOld = false

    @ObservationIgnored private var watching: [NSObjectProtocol] = []

    var count: Int { names.count }

    private init() {
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            watching.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.look() }
            })
        }
        #if DEBUG
        // `-pythia.debug.vrInput hands|controllers` and `-pythia.debug.vrOldHost YES`: the panel as it
        // is with that choice made, or with a PC that knows nothing of controllers, for looking at it
        // where nothing answers.
        if let word = UserDefaults.standard.string(forKey: "pythia.debug.vrInput"), let choice = VRInput(rawValue: word) {
            input = choice
        }
        hostTooOld = UserDefaults.standard.bool(forKey: "pythia.debug.vrOldHost")
        // Where nothing answers (the panel shown in the library), as a PC that can be asked.
        if UserDefaults.standard.string(forKey: "pythia.debug.hud") != nil, !hostTooOld {
            like = .sense
            model = .shown
            startedLike = .sense
            startedModel = .shown
            // `-pythia.debug.vrRestart YES`: as with a choice made that waits for the game's next start.
            if UserDefaults.standard.bool(forKey: "pythia.debug.vrRestart") { startedLike = .touch }
        }
        #endif
        look()
        guessUse()
    }

    /// Which controllers are on now. Asked when one connects or goes, and every few seconds while
    /// a VR game is played (VRPlay), because the tracked ones have a list of their own on newer
    /// systems whose comings and goings are not told the same way.
    func look() {
        var found: [VRControllerUnit] = []
        #if DEBUG
        // `-pythia.debug.vrControllers 2`: that many made-up ones, for looking at the panel where
        // there are none (the simulator has no Bluetooth).
        let pretend = UserDefaults.standard.integer(forKey: "pythia.debug.vrControllers")
        if pretend > 0 {
            found = (0..<min(pretend, 4)).map {
                VRControllerUnit(name: "PlayStation VR2 Sense Controller (\($0 % 2 == 0 ? "L" : "R"))",
                                 battery: $0 % 2 == 0 ? 0.82 : 0.64)
            }
        }
        #endif
        if found.isEmpty {
            found = Self.tracked().map {
                VRControllerUnit(name: $0.vendorName ?? $0.productCategory,
                                 battery: $0.battery.map { Double($0.batteryLevel) })
            }
            if #available(visionOS 27.0, *) {
                // Tracked things of any kind; a stylus is not a game's controller. This list says
                // nothing of batteries, so it only counts when it knows of more.
                let accessories = GCSpatialAccessory.spatialAccessories
                    .filter { $0.productCategory == GCProductCategorySpatialController }
                    .map { VRControllerUnit(name: $0.vendorName ?? $0.productCategory, battery: nil) }
                if accessories.count > found.count { found = accessories }
            }
        }
        found.sort { $0.name < $1.name }
        // A battery creeping down is not news for the PC or the log: only who is there.
        let same = found.map(\.name) == names
        if found != units { units = found }
        guard !same else { return }
        guessUse()
        say()
        if VRPlay.shared.isPlayingOnPC { tellPC() }
    }

    /// The system's controllers that are tracked in the room, for reading what is pressed on them.
    static func tracked() -> [GCController] {
        GCController.controllers().filter { $0.productCategory == GCProductCategorySpatialController }
    }

    /// Says how many are on to the PC a VR game is being played from. Said again every so often
    /// while playing: a PC that was restarted, or missed it, must not keep the wrong one.
    func tellPC() {
        let count = self.count
        Task {
            _ = await VRHands.ask(sending: "controllers=\(count)")
        }
    }

    /// The wearer's choice, from the panel in VR.
    func choose(_ choice: VRInput) {
        guard choice != input else { return }
        input = choice
        guessUse()
        Task {
            _ = await VRHands.ask(sending: "input=\(choice.rawValue)\ncontrollers=\(count)")
        }
    }

    /// A VR game has begun: what the PC keeps now is what its SteamVR started with. (Taken
    /// from the PC's next answer, which is asked for as the VR space opens.)
    func sessionBegan() {
        startedLike = like
        startedModel = model
        awaitsStart = true
    }

    /// The choices made since the game began that its SteamVR has not taken, in words; nil when
    /// there are none. They count once the game is started again.
    var waitsForRestart: String? {
        var waiting: [String] = []
        if let startedLike, let like, like != startedLike { waiting.append("What games see the controllers as") }
        if let startedModel, let model, model != startedModel { waiting.append(waiting.isEmpty ? "Whether games draw a controller" : "whether they draw one") }
        return waiting.isEmpty ? nil : waiting.joined(separator: " and ")
    }

    /// What games are told the controllers are, from the panel in VR. The PC's driver reads it
    /// when SteamVR starts, so it counts from the next game on.
    func choose(_ choice: VRControllerLike) {
        guard choice != like else { return }
        awaitsStart = false
        like = choice
        Task {
            _ = await VRHands.ask(sending: "controller_like=\(choice.rawValue)")
        }
    }

    /// Whether games are given a controller to draw, from the panel in VR. Read by the PC's
    /// driver when SteamVR starts, like what the controllers are: it counts from the next game on.
    func choose(_ choice: VRControllerModel) {
        guard choice != model else { return }
        awaitsStart = false
        model = choice
        Task {
            _ = await VRHands.ask(sending: "controller_model=\(choice.rawValue)")
        }
    }

    /// The PC's answer to anything asked about the hands: it carries its side of this as well.
    func took(answer: String) {
        var theirInput: VRInput?
        var using: Bool?
        var theirLike: VRControllerLike?
        var theirModel: VRControllerModel?
        for line in answer.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("input=") { theirInput = VRInput(rawValue: String(line.dropFirst(6))) }
            if line.hasPrefix("using=") { using = line.dropFirst(6) == "controllers" }
            if line.hasPrefix("controller_like=") { theirLike = VRControllerLike(rawValue: String(line.dropFirst(16))) }
            if line.hasPrefix("controller_model=") { theirModel = VRControllerModel(rawValue: String(line.dropFirst(17))) }
        }
        if theirLike != like { like = theirLike }
        if theirModel != model { model = theirModel }
        // The first answer of a game: this is what its SteamVR started with.
        if awaitsStart {
            awaitsStart = false
            if startedLike != theirLike { startedLike = theirLike }
            if startedModel != theirModel { startedModel = theirModel }
        }
        let old = using == nil
        if old != hostTooOld { hostTooOld = old }
        if let theirInput, theirInput != input { input = theirInput }
        let now = using ?? false
        if now != inUse {
            inUse = now
            say()
        }
    }

    /// Until the PC has answered: what it will say, by its own rule.
    private func guessUse() {
        let guess = !hostTooOld && (input == .controllers || (input == .auto && count > 0))
        if guess != inUse { inUse = guess }
    }

    /// What is on and what the game is getting, in words for the panel.
    var status: String {
        if hostTooOld { return "Update Pythia Host on the PC to play with controllers." }
        let on = count == 0 ? "No controllers on." : count == 1 ? "1 controller on." : "\(count) controllers on."
        switch (inUse, count > 0) {
        case (true, true):
            // On Automatic a hand that puts its controller down plays as itself (VRFingers).
            return on + (input == .auto ? " Put one down and that hand plays." : " The game is getting them.")
        case (true, false): return on + " The game is waiting for them: your hands do nothing."
        case (false, true): return on + " Put them down: your hands are playing."
        case (false, false): return on + " The game is getting your hands."
        }
    }

    private func say() {
        let list = names.isEmpty ? "none" : names.joined(separator: ", ")
        TestLog.send("VR CONTROLLERS\n\(count) on: \(list)\nChoice: \(input.rawValue). Game gets: \(inUse ? "controllers" : "hands")."
                     + (hostTooOld ? "\nThe PC's Pythia Host does not know about controllers." : ""),
                     toHostAt: VRHandAdjust.address, always: true)
    }
}
