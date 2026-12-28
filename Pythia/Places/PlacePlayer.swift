//
//  PlacePlayer.swift
//  Pythia
//
//  Which place the wearer sits in, and whether it is up. One place is chosen (or none); it
//  opens when a game starts on a screen and stays up afterwards, in the library too, until
//  the wearer chooses "None", presses the Digital Crown, or starts a VR game. The headset
//  shows one surrounding at a time, and a VR game is one.
//
//  A place is made ready whole before any of it is shown: the wearer stays in their room
//  while its picture, its model and what moves in it are read and built, and then the
//  surroundings open with all of it there and it comes up from black at once. (It used to
//  open at once and fill in part by part, which looked unfinished.)
//

import RealityKit
import SwiftUI

@MainActor
@Observable
final class PlacePlayer {
    static let shared = PlacePlayer()

    private static let chosenKey = "pythia.place.chosen"
    private static let brightnessKey = "pythia.place.brightness"

    /// The place to sit in, by its id. Nil for none. Kept between runs.
    private(set) var chosenID: String? {
        didSet { UserDefaults.standard.set(chosenID, forKey: Self.chosenKey) }
    }

    /// How bright the place is drawn: 1 as the picture is. Kept between runs.
    var brightness: Double {
        didSet { UserDefaults.standard.set(brightness, forKey: Self.brightnessKey) }
    }

    /// The place's space is on screen.
    private(set) var isOpen = false

    /// The place being made ready, and how much of that is done: 0 to 1. Nil when none is.
    private(set) var loading: (id: String, share: Double)?

    /// Draws the place. It is the player's, not the space's: a place is built in it before
    /// the space opens.
    @ObservationIgnored let dome = PlaceDome()
    /// The place the dome holds whole, by its id.
    @ObservationIgnored private var readyID: String?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The ways to open and close the space, as last handed over by a view: an update that
    /// arrives for the place that is up has no view to ask.
    @ObservationIgnored private var opener: OpenImmersiveSpaceAction?
    @ObservationIgnored private var closer: DismissImmersiveSpaceAction?

    /// Whether Pythia's library window is showing, and whether a game's is. With a place up and
    /// neither showing, the place has a control of its own for getting back (PlaceWayBack.swift).
    var libraryShowing = false
    var gameShowing = false
    var needsWayBack: Bool {
        #if DEBUG
        if VRHud.standsInAPlace { return false }
        #endif
        return isOpen && loading == nil && !libraryShowing && !gameShowing
    }

    /// Tips the place towards the wearer, for the simulator (see PlaceDebug).
    var tilt = 0.0
    /// Moves the place, in metres, for the simulator (see PlaceDebug).
    var shift: SIMD3<Float> = .zero
    /// Counts the times the wearer has asked for the place to be put round their head again.
    private(set) var recentres = 0

    func recentre() { recentres += 1 }

    /// A fetched place took the place of an earlier fetch of itself: if that was the one
    /// chosen, the new one is, and if it was up or on its way up, the new one is made ready
    /// and shown in its stead.
    func replaced(_ old: Place, with new: Place) {
        guard chosenID == old.id else { return }
        let wasWanted = isOpen || loading != nil
        chosenID = new.id
        if wasWanted, let opener { bringUp(open: opener, dismiss: closer) }
    }

    private init() {
        let defaults = UserDefaults.standard
        chosenID = defaults.string(forKey: Self.chosenKey)
        brightness = defaults.object(forKey: Self.brightnessKey) as? Double ?? 0.8
    }

    var chosen: Place? { PlaceStore.shared.place(id: chosenID) }

    /// The wearer picks a place, or none.
    func choose(_ place: Place?, open: OpenImmersiveSpaceAction, dismiss: DismissImmersiveSpaceAction) {
        chosenID = place?.id
        if place == nil {
            Task { await leave(using: dismiss) }
        } else {
            bringUp(open: open, dismiss: dismiss)
        }
    }

    /// Puts the chosen place up, if there is one and nothing else has the wearer's
    /// surroundings. It returns at once: the place comes when it is ready.
    func show(using open: OpenImmersiveSpaceAction) async {
        bringUp(open: open, dismiss: closer)
    }

    /// Makes the chosen place ready, whole, and then opens the space on it.
    private func bringUp(open: OpenImmersiveSpaceAction, dismiss: DismissImmersiveSpaceAction?) {
        opener = open
        if let dismiss { closer = dismiss }
        guard let place = chosen, !VRTest.sessionIsActive else { return }
        // Up already, or on its way.
        if isOpen, readyID == place.id, loading == nil { return }
        if loading?.id == place.id { return }

        work?.cancel()
        loading = (place.id, 0)
        work = Task {
            let clock = ContinuousClock()
            let started = clock.now
            // Another place is up: it goes first, and the room is back while this one is made
            // ready. Two at once would not fit in the headset's memory.
            if isOpen {
                NSLog("[Pythia] place: the one that is up goes down while %@ is made ready", place.name)
                dome.setBrightness(0, over: 0.3)
                try? await Task.sleep(for: .milliseconds(350))
                // (With no way to close the space at hand, it stays up, dark, and the new
                // place is shown in it.)
                if let dismiss {
                    await dismiss()
                    isOpen = false
                }
            }
            dome.clear()
            readyID = nil
            guard !Task.isCancelled, chosenID == place.id else { return finish(place.id) }

            dome.shift = shift
            var report = await dome.prepare(place, from: PlaceStore.shared, tilt: tilt) { [weak self] share in
                if self?.loading?.id == place.id { self?.loading = (place.id, share) }
            }
            guard !Task.isCancelled, chosenID == place.id, !VRTest.sessionIsActive else {
                // Not wanted any more: another was chosen, none was, or a VR game began.
                if chosenID != place.id || VRTest.sessionIsActive { dome.clear() }
                return finish(place.id)
            }
            readyID = place.id
            report.lines.append(String(format: "all of it ready after %.1f s, before the surroundings open", (clock.now - started) / .seconds(1)))

            if !isOpen {
                switch await open(id: SceneID.place) {
                case .opened:
                    isOpen = true
                case .userCancelled:
                    NSLog("[Pythia] place: the wearer turned the space down")
                case .error:
                    NSLog("[Pythia] place: the system would not open the space")
                @unknown default:
                    break
                }
            }
            guard isOpen, !Task.isCancelled, chosenID == place.id else {
                if !isOpen { dome.clear(); readyID = nil }
                return finish(place.id)
            }
            report.lines.append(await dome.reveal(brightness: Float(brightness)))
            report.lines.append(String(format: "shown whole after %.1f s", (clock.now - started) / .seconds(1)))
            finish(place.id)

            NSLog("[Pythia] place: %@", report.text.replacingOccurrences(of: "\n", with: "; "))
            let host = HostStore.shared.currentHost
            TestLog.send("PLACE\n" + report.text, toHostAt: host?.activeAddress ?? host?.address, always: true)
        }
    }

    /// The making ready of that place is over, one way or another.
    private func finish(_ id: String) {
        if loading?.id == id { loading = nil }
    }

    /// Takes the place down, and stops one that is on its way up. The choice stays.
    func leave(using dismiss: DismissImmersiveSpaceAction) async {
        closer = dismiss
        work?.cancel()
        work = nil
        loading = nil
        if isOpen {
            await dismiss()
            isOpen = false
        }
        dome.close()
        readyID = nil
    }

    /// A place was removed: if it was the chosen one, there is none now.
    func removed(_ place: Place, dismiss: DismissImmersiveSpaceAction) {
        guard place.id == chosenID else { return }
        chosenID = nil
        Task { await leave(using: dismiss) }
    }

    fileprivate func spaceOpened() { isOpen = true }

    /// The space went away: taken down here, or by itself (the Digital Crown, the system).
    /// What it held is let go, unless another place is being made ready in its stead.
    fileprivate func spaceClosed() {
        isOpen = false
        guard loading == nil else { return }
        dome.close()
        readyID = nil
    }

    /// The space is up with nothing made ready for it (the system brought it back by itself):
    /// the chosen place is made ready where it stands.
    fileprivate func spaceIsBare(open: OpenImmersiveSpaceAction, dismiss: DismissImmersiveSpaceAction) {
        guard readyID == nil, loading == nil, chosen != nil else { return }
        bringUp(open: open, dismiss: dismiss)
    }
}

/// What the place's space holds: the place, made ready before the space opened.
struct PlaceSpaceContent: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    private let player = PlacePlayer.shared
    @State private var wayBack = PlaceWayBackRig()

    var body: some View {
        let dome = player.dome
        RealityView { content, attachments in
            content.add(dome.root)
            if let capsule = attachments.entity(for: "way back") {
                wayBack.root.addChild(capsule)
            }
            content.add(wayBack.root)
        } attachments: {
            Attachment(id: "way back") {
                PlaceWayBack()
            }
        }
        // The way back into Pythia, while none of its windows is showing. Not at once: a
        // window that is only changing places with another (the library with a game) is back
        // within the moment.
        .task(id: player.needsWayBack) {
            guard player.needsWayBack else {
                await wayBack.show(false)
                return
            }
            guard (try? await Task.sleep(for: .seconds(0.8))) != nil, player.needsWayBack else { return }
            await wayBack.show(true)
            while (try? await Task.sleep(for: .seconds(0.5))) != nil {
                wayBack.keepInReach(every: 0.5)
            }
        }
        .onChange(of: player.chosen?.turn) { _, turn in
            if let turn { dome.face(turn: turn, tilt: player.tilt) }
        }
        .onChange(of: player.tilt) { _, tilt in
            dome.face(turn: player.chosen?.turn ?? 0, tilt: tilt)
        }
        .onChange(of: player.brightness) { _, brightness in
            // Not while a place is coming up from black: that ends at the brightness set.
            if player.loading == nil { dome.setBrightness(Float(brightness), over: 0.15) }
        }
        .onChange(of: player.recentres) {
            Task { await dome.centreOnHead() }
        }
        .onAppear {
            player.spaceOpened()
            player.spaceIsBare(open: openImmersiveSpace, dismiss: dismissImmersiveSpace)
        }
        .onDisappear { player.spaceClosed() }
    }
}

/// The button for the place under a game: opens the panel of places (PlacesGrid.swift) to
/// choose one, fetch one, set how bright it is, and turn it. In the library window the same
/// is a tab of its own.
struct PlaceButton: View {
    @State private var showing: Bool
    private let player = PlacePlayer.shared

    init() {
        #if DEBUG
        // `-pythia.debug.placePanel YES` has the panel open from the start, for pictures.
        _showing = State(initialValue: UserDefaults.standard.bool(forKey: "pythia.debug.placePanel"))
        #else
        _showing = State(initialValue: false)
        #endif
    }

    var body: some View {
        Button {
            showing = true
        } label: {
            Label("Place", systemImage: player.isOpen ? "mountain.2.fill" : "mountain.2")
        }
        .help("Sit in a place of your own while you play")
        .popover(isPresented: $showing) {
            PlacesPanel()
        }
    }
}

/// Test hooks for the simulator, where nothing can press a button or look up.
///
///   -pythia.debug.placeImport <path>   add the picture at that path, unless a place has its name
///   -pythia.debug.placeDownload <name> fetch that place from the PC in use, unless it is here
///   -pythia.debug.placeRemove <names>  remove the places of those names, with commas between
///   -pythia.debug.placeStopAt <0 to 1> with placeDownload: stop the fetch when that much is here
///   -pythia.debug.place <name>         choose that place and put it up
///   -pythia.debug.placeNext <name>     half a minute after that, choose this one (or "none"),
///                                      as a press on its bubble would; placeNextAfter <seconds>
///   -pythia.debug.placeTurn <degrees>  turn it (as the panel's slider does)
///   -pythia.debug.placeTilt <degrees>  tip it, to see its top (70) or bottom (290)
///   -pythia.debug.placeBrightness <0.1 to 1>
///   -pythia.debug.placeDepth <path>    with placeImport: the picture of distances that goes with it
///   -pythia.debug.placeMotion <folder> with placeImport: the folder holding motion.mp4 and motion.json
///   -pythia.debug.placeScan <folder>   with placeImport: the folder holding scan.bin and scan-picture.jpg
///                                       (and scan-picture-2.jpg and so on, where the model has more)
///   -pythia.debug.placeShift <x,y,z>   move the place by so many metres (right, up, towards the
///                                      wearer), which is what the wearer moving the other way sees.
///                                      With a space before a leading minus: " -0.3,0,0"
///
/// Angles are given from 0 to 360: a value that starts with a minus sign is read as the
/// next argument's name.
enum PlaceDebug {
    @MainActor
    static func run(open: OpenImmersiveSpaceAction, dismiss: DismissImmersiveSpaceAction) async {
        #if DEBUG
        let defaults = UserDefaults.standard
        let store = PlaceStore.shared
        let player = PlacePlayer.shared
        if let path = defaults.string(forKey: "pythia.debug.placeImport") {
            let url = URL(fileURLWithPath: path)
            let name = url.deletingPathExtension().lastPathComponent
            if !store.places.contains(where: { $0.name == name }) {
                do {
                    let depth = defaults.string(forKey: "pythia.debug.placeDepth").map { URL(fileURLWithPath: $0) }
                    let motion = defaults.string(forKey: "pythia.debug.placeMotion").map { URL(fileURLWithPath: $0) }
                        .map { (map: $0.appending(path: "motion.json"), film: $0.appending(path: "motion.mp4")) }
                    let scan = defaults.string(forKey: "pythia.debug.placeScan").map { URL(fileURLWithPath: $0) }
                        .map { (model: $0.appending(path: "scan.bin"), pictures: PlaceStore.scanPictures(in: $0)) }
                    let place = try await store.add(pictureAt: url, depthAt: depth, motion: motion, scan: scan)
                    NSLog("[Pythia debug] place added: %@ (%@)", place.name, place.summary)
                } catch {
                    NSLog("[Pythia debug] place not added: %@", error.localizedDescription)
                }
            }
        }
        for name in defaults.string(forKey: "pythia.debug.placeRemove")?.split(separator: ",") ?? [] {
            for place in store.places where place.name == name.trimmingCharacters(in: .whitespaces) {
                player.removed(place, dismiss: dismiss)
                store.remove(place)
                NSLog("[Pythia debug] place removed: %@", place.name)
            }
        }
        if let name = defaults.string(forKey: "pythia.debug.placeDownload") {
            await download(name)
        }
        NSLog("[Pythia debug] places here: %@", store.places.map { "\($0.name) (\($0.kind)\($0.origin == nil ? "" : ", from a PC"))" }.joined(separator: ", "))
        if defaults.object(forKey: "pythia.debug.placeBrightness") != nil {
            player.brightness = defaults.double(forKey: "pythia.debug.placeBrightness")
        }
        player.tilt = defaults.double(forKey: "pythia.debug.placeTilt")
        if let words = defaults.string(forKey: "pythia.debug.placeShift") {
            let parts = words.split(separator: ",").compactMap { Float($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 3 { player.shift = SIMD3(parts[0], parts[1], parts[2]) }
        }
        guard let name = defaults.string(forKey: "pythia.debug.place") else { return }
        guard let place = store.places.first(where: { $0.name == name }) else {
            NSLog("[Pythia debug] no place named %@", name)
            return
        }
        if defaults.object(forKey: "pythia.debug.placeTurn") != nil {
            store.turn(place, to: defaults.double(forKey: "pythia.debug.placeTurn"), keep: false)
        }
        player.choose(store.place(id: place.id), open: open, dismiss: dismiss)
        if let next = defaults.string(forKey: "pythia.debug.placeNext") {
            let wait = defaults.object(forKey: "pythia.debug.placeNextAfter") != nil ? defaults.double(forKey: "pythia.debug.placeNextAfter") : 30
            try? await Task.sleep(for: .seconds(wait))
            let wanted = store.places.first { $0.name == next }
            NSLog("[Pythia debug] place next: %@ chosen while %@", wanted?.name ?? "none",
                  player.isOpen ? "a place is up" : player.loading != nil ? "a place is being made ready" : "no place is up")
            player.choose(wanted, open: open, dismiss: dismiss)
        }
        #endif
    }

    #if DEBUG
    @MainActor
    private static func download(_ name: String) async {
        // The PC in use is known a moment after the app starts.
        var host: TemporaryHost?
        for _ in 0..<20 where host == nil {
            host = HostStore.shared.currentHost.flatMap { $0.pairState == .paired ? $0 : nil }
            if host == nil { try? await Task.sleep(for: .milliseconds(500)) }
        }
        guard let host else {
            NSLog("[Pythia debug] place download: no paired PC")
            return
        }
        // The app's own, so a panel that is open shows the fetch's ring.
        let onPC = PlacesOnPC.shared
        await onPC.refresh(from: host)
        guard case .offered(let folder, let places) = onPC.answer else {
            NSLog("[Pythia debug] place download: %@ answered %@", host.name, String(describing: onPC.answer))
            return
        }
        NSLog("[Pythia debug] place download: %@ offers %d from %@: %@", host.name, places.count, folder,
              places.map { "\($0.name) (\($0.size)\($0.hasCard ? ", card" : ""))" }.joined(separator: ", "))
        guard let place = places.first(where: { $0.name == name }) else {
            NSLog("[Pythia debug] place download: no place named %@ there", name)
            return
        }
        guard !PlaceStore.shared.places.contains(where: { $0.origin == place.origin }) else {
            NSLog("[Pythia debug] place download: %@ is here already", name)
            return
        }
        if PlaceStore.shared.places.contains(where: { place.isLaterVersion(of: $0) }) {
            NSLog("[Pythia debug] place download: the PC's %@ is newer than the one here: updating", name)
        }
        let started = Date()
        // How the ring went, for the log: each new tenth of the way.
        let watch = Task { @MainActor in
            var said = -1
            while !Task.isCancelled {
                if let share = onPC.progress[place.id], Int(share * 10) > said {
                    said = Int(share * 10)
                    NSLog("[Pythia debug] place download: %@ at %.0f%% after %.2f s", name, share * 100, Date().timeIntervalSince(started))
                }
                if let share = onPC.progress[place.id], UserDefaults.standard.object(forKey: "pythia.debug.placeStopAt") != nil,
                   share >= UserDefaults.standard.double(forKey: "pythia.debug.placeStopAt") {
                    NSLog("[Pythia debug] place download: stopping %@ at %.0f%%", name, share * 100)
                    onPC.stop(place)
                    break
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        await onPC.download(place, from: host)
        watch.cancel()
        if let words = onPC.problem {
            NSLog("[Pythia debug] place download failed: %@", words)
        } else if !PlaceStore.shared.places.contains(where: { $0.origin == place.origin }) {
            NSLog("[Pythia debug] place download: %@ was stopped after %.1f s, and is not here; being fetched now: %d",
                  name, Date().timeIntervalSince(started), onPC.progress.count)
        } else {
            NSLog("[Pythia debug] place download: %@ added in %.1f s, card %@: %@", name, Date().timeIntervalSince(started),
                  onPC.cards[place.id] == nil ? "not fetched" : "fetched",
                  PlaceStore.shared.places.first { $0.origin == place.origin }?.summary ?? "?")
        }
    }
    #endif
}
