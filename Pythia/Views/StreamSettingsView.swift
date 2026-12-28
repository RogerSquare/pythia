//
//  StreamSettingsView.swift
//  Pythia
//
//  What Pythia asks the PC for when a game starts: picture size, frame rate,
//  how much data, and how frames are shown. Changes apply to the next game
//  started, not to one that is running.
//
//  The few choices there are stand side by side, so the one in use and the others are seen
//  at once. What a control does beyond its name is its tooltip, not a paragraph under it.
//

import SwiftUI

struct StreamSettingsView: View {
    @AppStorage(StreamSettings.Keys.height) private var height = 1080
    @AppStorage(StreamSettings.Keys.width) private var width = 1920
    @AppStorage(StreamSettings.Keys.frameRate) private var frameRate = 60
    @AppStorage(StreamSettings.Keys.bitrate) private var bitrateKbps = 20_000
    @AppStorage(StreamSettings.Keys.hdr) private var hdr = false
    @AppStorage(StreamSettings.Keys.framePacing) private var framePacing = false
    @AppStorage(StreamSettings.Keys.showStats) private var showStats = false
    @AppStorage(StreamSettings.Keys.adaptiveRate) private var adaptiveRate = true
    #if os(iOS)
    /// The game's picture in this screen's own shape. Until it is chosen, by the screen (PhoneScreenFit).
    @AppStorage(PhoneScreenFit.key) private var fillScreen = PhoneScreenFit.fillsByItself
    #endif

    private static let sizes: [(label: String, width: Int, height: Int)] = [
        ("720p", 1280, 720), ("1080p", 1920, 1080), ("1440p", 2560, 1440), ("4K", 3840, 2160),
    ]
    private static let frameRates = [60, 90, 120]
    private static let bitrates = [10, 15, 20, 30, 40, 50, 80, 100, 150]

    /// Where the readout sits: above the window on the headset, over the picture on a phone.
    private static var performanceWords: String {
        #if os(visionOS)
        return "Frame rate, data rate and delay above the game."
        #else
        return "Frame rate, data rate and delay over the game."
        #endif
    }

    var body: some View {
        let suggested = StreamSettings.suggestedBitrateKbps(width: width, height: height, frameRate: frameRate)
        Form {
            Section {
                LabeledContent("Resolution") {
                    Picker("Resolution", selection: Binding(get: { height }, set: { newHeight in
                        if let size = Self.sizes.first(where: { $0.height == newHeight }) {
                            width = size.width
                            height = size.height
                        }
                    })) {
                        ForEach(Self.sizes, id: \.height) { size in
                            Text(size.label).tag(size.height)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .choiceWidth(380)
                }
                // As plain digits: a number put straight into the text gains a thousands separator.
                .help("The game's picture: \(String(width)) × \(String(height)). Larger is sharper and asks more of the PC and the network.")

                LabeledContent("Frame Rate") {
                    Picker("Frame Rate", selection: $frameRate) {
                        ForEach(Self.frameRates, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .choiceWidth(285)
                }
                .help("Frames per second. More is smoother and asks more of the PC and the network.")
                #if os(iOS)
                SettingToggle("Fill the Screen", detail: "The game is asked for in this screen's shape: no bars. In a game, pinch in to bring its corners inside the screen's round ones, and out again.",
                              tip: "The PC makes the screen the game runs on in the shape of this one, so the picture fills it. Off, the picture is 16:9 with bars beside or above it. In a game, a pinch goes between the picture to the screen's edges and all of it inside the round corners.",
                              isOn: $fillScreen)
                #endif
            } header: {
                Text("Picture")
            }

            Section {
                Picker("Data Rate", selection: $bitrateKbps) {
                    ForEach(Self.bitrates, id: \.self) { rate in
                        Text(rate * 1000 == suggested ? "\(rate) Mbps (suggested)" : "\(rate) Mbps").tag(rate * 1000)
                    }
                }
                .help("How much data the picture may use. Higher looks better; if the picture stutters, lower this first.")
                if bitrateKbps != suggested {
                    Button("Use \(suggested / 1000) Mbps, Suggested for This Picture") {
                        bitrateKbps = suggested
                    }
                }
                SettingToggle("Adjust While Playing", detail: "Lowers the data rate when frames are lost.",
                              tip: "When frames are being lost on the network, Pythia lowers the data rate so more get through, and brings it back once the connection has been clean for a while. The data rate above is the most it will use. Needs Pythia Host on the PC with an NVIDIA card.",
                              isOn: $adaptiveRate)
            } header: {
                Text("Network")
            }

            Section {
                SettingToggle("HDR", tip: "Asks the PC for a high dynamic range picture, for games that have one.", isOn: $hdr)
                SettingToggle("Smooth Frame Timing", detail: "Hides small hitches. Adds a little delay.",
                              tip: "Evens out when frames are shown. Leave it off for the quickest response.",
                              isOn: $framePacing)
                SettingToggle("Show Performance", detail: Self.performanceWords,
                              tip: "A strip above the game with frames per second, the data rate, the delay to the PC and frames lost. The gauge button under the game switches it too.",
                              isOn: $showStats)
            } header: {
                Text("While You Play")
            } footer: {
                Text("Changes apply to the next game you start.")
            }
        }
        .navigationTitle("Stream")
    }
}

private extension View {
    /// The width of a row's choices standing side by side: exactly that on the headset, whose
    /// window always has the room, and no more than that on a phone, whose screen may not.
    @ViewBuilder
    func choiceWidth(_ width: CGFloat) -> some View {
        #if os(visionOS)
        frame(width: width)
        #else
        frame(maxWidth: width)
        #endif
    }
}
