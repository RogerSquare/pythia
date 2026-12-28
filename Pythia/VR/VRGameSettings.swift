//
//  VRGameSettings.swift
//  Pythia
//
//  What VR games are played with and what they are given to draw, set from the library before a
//  game is started: for every game, and for one game alone.
//
//  These are the choices of the HUD's panel in VR (VRHud). They could only be made there, inside
//  a game, and the PC kept one of each for all games. Two of them, what games are told the
//  controllers are and whether they are given one to draw, are read by the PC when SteamVR
//  starts, so a change meant starting the game again. Set from the library before the game is
//  started, they are right from the first moment.
//
//  The PC keeps them (Pythia Host, `/vr/hands`), beside how each game's hands hold things. A
//  game has its own of whatever was set for it, here or in its panel while it was played, and
//  goes by the default for the rest. Set here, they are there when SteamVR starts.
//

import SwiftUI

// MARK: - The choices

/// One of the choices, by the name the PC knows it by.
enum VRChoice: String, CaseIterable, Identifiable {
    case input
    case like = "controller_like"
    case model = "controller_model"
    case glove
    case grip

    var id: String { rawValue }

    var title: String {
        switch self {
        case .input: return "Play With"
        case .like: return "Games See Controllers As"
        case .model: return "Controller in Your Hand"
        case .glove: return "Hand the Game Draws"
        case .grip: return "Grip"
        }
    }

    var detail: String {
        switch self {
        case .input: return "Automatic: controllers while they are on."
        case .like: return "Try Oculus Touch when a game's buttons do nothing."
        case .model: return "Hide it when a game draws it over its own gun."
        case .glove: return "For bare hands."
        case .grip: return "For bare hands. The trigger is an index pinch."
        }
    }

    /// What there is to choose from: the PC's word for it, and ours.
    var options: [(word: String, title: String)] {
        switch self {
        case .input: return VRInput.allCases.map { ($0.rawValue, $0.title) }
        case .like: return VRControllerLike.allCases.map { ($0.rawValue, $0.title) }
        case .model: return VRControllerModel.allCases.map { ($0.rawValue, $0.title) }
        case .glove: return VRGlove.allCases.map { ($0.rawValue, $0.title) }
        case .grip: return VRGripGesture.allCases.map { ($0.rawValue, $0.title) }
        }
    }

    func title(of word: String) -> String { options.first { $0.word == word }?.title ?? word }
}

/// The choices as the PC has them for one game, or for every game.
struct VRChoices: Equatable {
    /// What the game gets. A choice the PC does not know (an older Pythia Host) is not here.
    private(set) var values: [VRChoice: String] = [:]
    /// What every game gets that has none of its own.
    private(set) var every: [VRChoice: String] = [:]
    /// Which of them are the game's own.
    private(set) var own: Set<VRChoice> = []
    /// The game's hands hold things in a way set for it.
    private(set) var ownHold = false
    /// The PC keeps them by game. One from before that takes any for every game.
    private(set) var keptByGame = false

    /// From the PC's answer. Nil when it is not one.
    init?(answer: String?) {
        guard let answer else { return nil }
        for line in answer.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { continue }
            if let choice = VRChoice(rawValue: parts[0]) { values[choice] = parts[1] }
            if parts[0].hasPrefix("every."), let choice = VRChoice(rawValue: String(parts[0].dropFirst(6))) { every[choice] = parts[1] }
            switch parts[0] {
            case "own_choices": own = Set(parts[1].split(separator: ",").compactMap { VRChoice(rawValue: String($0)) })
            case "own": ownHold = parts[1] == "1"
            case "per_game": keptByGame = parts[1] == "1"
            default: break
            }
        }
        if values.isEmpty { return nil }
    }

    /// As it will be once the PC has taken a choice. Nil goes back to the default.
    mutating func choose(_ choice: VRChoice, _ word: String?) {
        values[choice] = word ?? every[choice]
        if word == nil { own.remove(choice) } else { own.insert(choice) }
    }
}

/// A VR game to set: Steam's number for it, and its name.
struct VRGame: Identifiable, Equatable {
    let id: Int
    let title: String
}

// MARK: - Asking the PC

/// The choices of one game, or the default for every game, on their way from and to the PC.
@MainActor
@Observable
final class VRChoicesKeeper {
    /// Nil: what every game gets.
    let game: VRGame?
    private(set) var choices: VRChoices?
    /// The PC did not answer when it was asked what it has.
    private(set) var unanswered = false
    /// What came of the last change, when it was not taken.
    private(set) var note: String?
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var asked = 0

    init(game: VRGame?) {
        self.game = game
    }

    func load(from host: TemporaryHost) async {
        unanswered = false
        let answer = await ask([], on: host)
        if let answer { choices = answer } else if choices == nil { unanswered = true }
    }

    /// Nil: back to the default. Shown at once, and as the PC has it once it has said.
    func choose(_ choice: VRChoice, _ word: String?, on host: TemporaryHost) {
        choices?.choose(choice, word)
        change(["\(choice.rawValue)=\(word ?? "default")"], on: host) { answer in
            answer.values[choice] == (word ?? answer.every[choice] ?? answer.values[choice])
        }
    }

    /// The game's hands hold things as in every other game again.
    func forgetHold(on host: TemporaryHost) {
        change(["hold=default"], on: host) { !$0.ownHold }
    }

    private func change(_ lines: [String], on host: TemporaryHost, taken: @escaping (VRChoices) -> Bool) {
        asked += 1
        let mine = asked
        let before = last
        last = Task {
            await before?.value         // in the order they were made
            let answer = await ask(lines, on: host)
            TestLog.send("VR SETTINGS\n\(game?.title ?? "Every game"): \(lines.joined(separator: ", ")), \(answer == nil ? "no answer" : "answered")",
                         toHostAt: host.activeAddress ?? host.address, always: true)
            // A game that is running and paused gets them too, or waits for its next start: the
            // panel and the restart it offers go by what the PC says of the running game.
            if VRPlay.shared.isPlayingOnPC { _ = await VRHands.ask(sending: nil) }
            guard mine == asked else { return }
            if let answer {
                choices = answer
                note = taken(answer) ? nil : "\(host.name) did not take that. This headset needs the Launch Apps permission there."
            } else {
                note = "\(host.name) did not answer. The change was not taken."
                if let theirs = await ask([], on: host), mine == asked { choices = theirs }
            }
        }
    }

    private func ask(_ lines: [String], on host: TemporaryHost) async -> VRChoices? {
        // The game is always named, also none (0): without it the PC takes the running one.
        VRChoices(answer: await HostStore.shared.vrHands(on: host, sending: ["appid=\(game?.id ?? 0)"] + lines))
    }
}

// MARK: - On screen

/// The choices in a form: a row each, with what is in use at its end.
struct VRChoicesSection: View {
    let keeper: VRChoicesKeeper
    let host: TemporaryHost

    var body: some View {
        Section {
            if let choices = keeper.choices {
                ForEach(VRChoice.allCases.filter { choices.values[$0] != nil }) { choice in
                    row(choice, in: choices)
                }
            } else if keeper.unanswered {
                LabeledContent("\(host.name) did not answer") {
                    Button("Try Again") { Task { await keeper.load(from: host) } }
                }
            } else {
                HStack(spacing: 14) {
                    ProgressView()
                    Text("Asking \(host.name)").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(keeper.game == nil ? "Default for Every Game" : "VR Settings")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let note = keeper.note { Text(note).foregroundStyle(.orange) }
                Text(keeper.game == nil
                     ? "A game can have its own: VR Settings, in its options."
                     : "What you choose in the HUD while playing is kept for the game too.")
            }
        }
    }

    private func row(_ choice: VRChoice, in choices: VRChoices) -> some View {
        Picker(selection: Binding(get: {
            // For a game, its own or none; for every game there is always one.
            keeper.game == nil || choices.own.contains(choice) ? choices.values[choice] ?? "" : ""
        }, set: { word in
            keeper.choose(choice, word.isEmpty ? nil : word, on: host)
        })) {
            if keeper.game != nil {
                Text("Default (\(choice.title(of: choices.every[choice] ?? "")))").tag("")
                Divider()
            }
            ForEach(choice.options, id: \.word) { Text($0.title).tag($0.word) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.title)
                Text(choice.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("vr-choice-\(choice.rawValue)")
    }
}

/// Whether there is a HUD in VR games, and whether its button stays in sight. Kept on this headset.
struct VRHudSection: View {
    @AppStorage(VRTest.showBarKey) private var showsHud = true
    @AppStorage(VRTest.hudMarkKey) private var keepsMark = false

    var body: some View {
        Section {
            SettingToggle("Show the HUD", detail: "Look up in a game to find it.",
                          tip: "Look up in a game and a button with the stream's numbers appears at the top of your view. Pinch it for your hands, how they hold things and the way out. Without the HUD, press the Digital Crown to step out of a game.",
                          isOn: $showsHud)
            SettingToggle("Keep Its Button Visible", detail: "A faint mark stays where the button appears.",
                          isOn: $keepsMark)
                .disabled(!showsHud)
        } header: {
            Text("HUD in VR Games")
        }
    }
}

/// What of the wearer is over the game. Kept on this headset.
struct VRHandsSection: View {
    @AppStorage(VRTest.showHandsKey) private var showHands = true
    @AppStorage(VRTest.showPadsKey) private var showsPads = true

    var body: some View {
        Section {
            SettingToggle("Show My Hands", detail: "Your hands and controllers, drawn over the game.",
                          tip: "Off, nothing of you is drawn over the game. The same choice is in the HUD, under Over the game.",
                          isOn: $showHands)
            SettingToggle("Thumbstick on My Hands", detail: "Drag a finger on the back of the other hand.",
                          tip: "Lay the other hand's index finger on the ring on the back of a hand and drag. A short touch is a click.",
                          isOn: $showsPads)
        } header: {
            Text("Hands")
        }
    }
}

/// A game is running that has not taken a choice made since it began: said, with the way to have it now.
struct VRRestartSection: View {
    /// Before the game is closed and opened again: puts away what this stands in.
    let leaving: () -> Void
    private let play = VRPlay.shared
    private let controllers = VRControllers.shared

    var body: some View {
        if play.isPlayingOnPC, let waits = controllers.waitsForRestart {
            Section {
                LabeledContent {
                    Button("Restart Now") {
                        leaving()
                        play.restart()
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Restart \(play.title) to use this")
                        Text("\(waits) is read when SteamVR starts.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// What the library opens over itself: the HUD's settings for every game, or one game's own.
enum VRSettingsSheet: Identifiable, Equatable {
    case everyGame
    case game(VRGame)

    var id: Int {
        switch self {
        case .everyGame: return 0
        case .game(let game): return game.id
        }
    }
}

struct VRSettingsSheetView: View {
    let host: TemporaryHost
    @State private var keeper: VRChoicesKeeper
    @State private var asksAboutHold = false
    @Environment(\.dismiss) private var dismiss

    init(_ sheet: VRSettingsSheet, on host: TemporaryHost) {
        self.host = host
        switch sheet {
        case .everyGame: _keeper = State(initialValue: VRChoicesKeeper(game: nil))
        case .game(let game): _keeper = State(initialValue: VRChoicesKeeper(game: game))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let game = keeper.game, let choices = keeper.choices, !choices.keptByGame {
                    // Sent to such a PC, a choice for this game would be every game's.
                    ContentUnavailableView {
                        Label("Update Pythia Host", systemImage: "arrow.down.circle")
                    } description: {
                        Text("Pythia Host on \(host.name) is too old to keep settings for \(game.title) alone.")
                    }
                } else {
                    form
                }
            }
            .navigationTitle(keeper.game?.title ?? "HUD Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 740, minHeight: 660)     // each row on one line, "Default (Oculus Touch)" too
        .task { await keeper.load(from: host) }
    }

    private var form: some View {
        Form {
            VRRestartSection { dismiss() }
            if keeper.game == nil {
                VRHudSection()
                VRHandsSection()
                VRChoicesSection(keeper: keeper, host: host)
            } else {
                VRChoicesSection(keeper: keeper, host: host)
                if let choices = keeper.choices { hold(isOwn: choices.ownHold) }
            }
        }
    }

    /// How the game's hands hold things: set in the game, where it can be seen, and only said here.
    private func hold(isOwn: Bool) -> some View {
        Section {
            LabeledContent {
                if isOwn {
                    Button("Reset") { asksAboutHold = true }
                } else {
                    Text("Default")
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("How Your Hands Hold Things")
                    Text(isOwn ? "Set for this game." : "Set it in the game: Hold, in the HUD.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .confirmationDialog("Forget how your hands hold things in \(keeper.game?.title ?? "this game")?",
                            isPresented: $asksAboutHold, titleVisibility: .visible) {
            Button("Reset to Default", role: .destructive) { keeper.forgetHold(on: host) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - In the library

extension EnvironmentValues {
    /// Opens a VR game's own settings. Set by the library; nil where there are none to open.
    @Entry var openVRSettings: ((LibraryItem) -> Void)? = nil
}

extension LibraryItem {
    /// The game as its VR settings know it. Nil for a game that is not a VR game.
    var vrGame: VRGame? {
        guard vr != nil, let steamID, let id = Int(exactly: steamID) else { return nil }
        return VRGame(id: id, title: title)
    }
}

// MARK: - A stand-in PC

#if DEBUG
/// `-pythia.debug.vrPC new|old|silent`: in a PC's place where there is none (tests and pictures),
/// one that keeps the choices by game as Pythia Host does, one from before that, or one that does
/// not answer. For this run only.
@MainActor
final class VRStandInPC {
    static let shared: VRStandInPC? = {
        guard let kind = UserDefaults.standard.string(forKey: "pythia.debug.vrPC") else { return nil }
        return VRStandInPC(kind: kind)
    }()

    private let kind: String
    private var every = ["input": "auto", "controller_like": "touch", "controller_model": "shown", "glove": "grip", "grip": "middle"]
    private var own: [String: [String: String]] = [:]
    private var holds: Set<String> = []

    private init(kind: String) {
        self.kind = kind
        // `-pythia.debug.vrHoldOf 8000002`: that game's hands hold things in a way of their own.
        if let game = UserDefaults.standard.string(forKey: "pythia.debug.vrHoldOf") { holds.insert(game) }
    }

    func answer(_ lines: [String]) -> String? {
        if kind == "silent" { return nil }
        let asked = Dictionary(lines.map { line in
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            return (parts[0], parts.count > 1 ? parts[1] : "")
        }, uniquingKeysWith: { $1 })
        let game = kind == "old" ? "0" : asked["appid"] ?? "0"
        for (name, word) in asked where every[name] != nil {
            if word == "default" { own[game]?[name] = nil } else if game == "0" { every[name] = word } else { own[game, default: [:]][name] = word }
        }
        if asked["hold"] == "default" { holds.remove(game) }
        let mine = game == "0" ? [:] : own[game] ?? [:]
        var out = every.merging(mine) { $1 }.map { "\($0)=\($1)" } + ["using=hands", "own=\(holds.contains(game) ? 1 : 0)"]
        if kind != "old" {
            out += ["per_game=1", "own_choices=\(mine.keys.sorted().joined(separator: ","))"] + every.map { "every.\($0)=\($1)" }
        }
        return out.joined(separator: "\n")
    }
}
#endif
