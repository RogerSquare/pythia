//
//  SettingsView.swift
//  Pythia
//
//  The Settings tab: a short list of pages at the side, the chosen page beside it. The list
//  starts with the PC in use and how it stands, since that is what settings are most often
//  opened for. Each page puts its switches and choices first, named for what they do, with at
//  most one short line under a name; anything longer is the control's tooltip.
//

import SwiftUI

enum SettingsPage: String, Hashable {
    case pc, stream, controllers, vr, about
}

/// Light or dark, on a device that has both (a phone): as the device is set, or one of the two
/// whatever the device is set to.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "pythia.appearance"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "As the \(ThisDevice.word)"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// Nil leaves it to the device.
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct SettingsView: View {
    @Environment(HostStore.self) private var store
    @State private var page: SettingsPage?
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    /// The page it opens on. Where the list and the page stand side by side (the headset), the
    /// PC's, unless another is named; on a phone, where the list is a screen of its own, the list.
    init(first: SettingsPage? = nil) {
        #if os(visionOS)
        _page = State(initialValue: first ?? .pc)
        #else
        _page = State(initialValue: first)
        #endif
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                NavigationLink(value: SettingsPage.pc) {
                    PCSummary()
                }
                Section {
                    NavigationLink(value: SettingsPage.stream) {
                        Label("Stream", systemImage: "tv")
                    }
                    NavigationLink(value: SettingsPage.controllers) {
                        Label("Controllers", systemImage: "gamecontroller")
                    }
                    #if os(visionOS)
                    if VRTest.isOn {
                        NavigationLink(value: SettingsPage.vr) {
                            Label("VR", systemImage: "visionpro")
                        }
                    }
                    #endif
                }
                #if os(iOS)
                Section {
                    Picker(selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.label).tag($0.rawValue) }
                    } label: {
                        Label("Appearance", systemImage: "circle.lefthalf.filled")
                    }
                }
                #endif
                Section {
                    NavigationLink(value: SettingsPage.about) {
                        Label("About", systemImage: "info.circle")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(320)
        } detail: {
            // A stack for each page, so a page pushed on one is not left on the next.
            NavigationStack {
                switch page ?? .pc {
                case .pc: HostSetupView(isFirstScreen: false)
                case .stream: StreamSettingsView()
                case .controllers: ControllersView()
                #if os(visionOS)
                case .vr: VRSettingsView()
                #else
                // (VR games are the headset's; a phone has no such page)
                case .vr: StreamSettingsView()
                #endif
                case .about: AboutView()
                }
            }
            .id(page ?? .pc)
        }
    }
}

/// The PC in use, at the top of the list: its name, and in a word or two how it stands.
private struct PCSummary: View {
    @Environment(HostStore.self) private var store

    var body: some View {
        let host = store.currentHost
        HStack(spacing: 14) {
            Image(systemName: "desktopcomputer")
                .font(.title3)
                .frame(width: 46, height: 46)
                .background(.thinMaterial, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(host?.name ?? "No PC")
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if let mark {
                        Image(systemName: mark.symbol)
                            .foregroundStyle(mark.colour)
                            .imageScale(.small)
                    }
                    Text(words)
                        .lineLimit(1)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private var state: PCState { PCState(of: store.currentHost, in: store) }
    private var words: String { state.words }
    private var mark: (symbol: String, colour: Color)? {
        switch state {
        case .ready: return ("checkmark.circle.fill", .green)
        case .needsSetup: return ("exclamationmark.circle.fill", .orange)
        default: return nil
        }
    }
}

/// How the PC in use stands, in the fewest words.
enum PCState {
    case none, offline, checking, notPaired, needsSetup, ready

    @MainActor
    init(of host: TemporaryHost?, in store: HostStore) {
        guard let host else {
            self = .none
            return
        }
        if host.state == .offline {
            self = .offline
        } else if host.state != .online {
            self = .checking
        } else if host.pairState != .paired {
            self = .notPaired
        } else if store.launchBlocked.contains(host.uuid) || store.setup(for: host).toDo != nil {
            self = .needsSetup
        } else {
            self = .ready
        }
    }

    var words: String {
        switch self {
        case .none: return "Add one to play"
        case .offline: return "Offline"
        case .checking: return "Checking"
        case .notPaired: return "Not paired"
        case .needsSetup: return "Needs setup"
        case .ready: return "Ready to play"
        }
    }
}

/// A switch named for what it does, with at most one short line under the name. What is too
/// long for that line is the tooltip.
struct SettingToggle: View {
    let title: String
    var detail: String?
    var tip: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, tip: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.tip = tip
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .help(tip ?? detail ?? title)
    }
}

struct AboutView: View {
    @Environment(\.openURL) private var openURL
    @AppStorage(TestLog.enabledKey) private var sendsReadings = false

    /// Where the app's source is. The GNU licence gives everyone who has the app a right to it.
    static let source = URL(string: "https://github.com/RogerSquare/pythia")!

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: AppVersion.text)
            }
            Section {
                // (A row like the ones round it: a Link here is a button to the form, set in a little
                // further than they are and in the accent colour.)
                LabeledContent("Source Code") {
                    Image(systemName: "arrow.up.right")
                }
                .contentShape(.rect)
                .hoverEffect()
                .onTapGesture { openURL(Self.source) }
                .accessibilityAddTraits(.isLink)
                NavigationLink("Licences") { LicencesView() }
            } footer: {
                Text("Pythia is open source, under the GNU General Public License v3. It is built on Moonlight, the visionOS port by RikuKunMS2 and tht7, and NeoMoonlight by NeoVectorX.")
            }
            Section {
                Toggle("Send Test Readings to My PC", isOn: $sendsReadings)
            } footer: {
                Text("For finding faults: controllers, the stream's figures and crash reports. They go to your own PC and nowhere else.")
            }
        }
        .navigationTitle("About")
        #if os(iOS)
        .onChange(of: sendsReadings) { CrashReports.shared.start() }
        #endif
    }
}

/// The licences of everything the app is made with, as their authors wrote them.
struct LicencesView: View {
    /// By paragraph: one text of this length would be laid out whole before the page could show.
    @State private var paragraphs: [String] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    if paragraph.hasPrefix("== ") {
                        Text(paragraph.dropFirst(3))
                            .font(.headline)
                            .padding(.top, 12)
                    } else {
                        Text(paragraph)
                            .font(.footnote)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .navigationTitle("Licences")
        .task {
            guard paragraphs.isEmpty, let file = Bundle.main.url(forResource: "Licences", withExtension: "txt"),
                  let text = try? String(contentsOf: file, encoding: .utf8) else { return }
            paragraphs = text.components(separatedBy: "\n\n").filter { !$0.isEmpty }
        }
    }
}
