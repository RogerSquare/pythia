//
//  PerformanceStrip.swift
//  Pythia
//
//  The performance readout: a strip of large numbers that hangs above the
//  game, so it never covers the picture. Tapping it opens the detail behind
//  each number. Switched on and off from the bar under the game.
//

import SwiftUI

/// Everything the readout shows: the stream's latest second and the session so far.
struct PerformanceReading {
    var figures: StreamFigures
    var width: Int
    var height: Int
    var askedFrameRate: Int
    /// The data rate limit in force and the one set in Stream quality, in kbps.
    var rateLimit: Int
    var rateCeiling: Int
    /// The limit in words, "30 Mbps, adjusting". Empty until the PC has been asked.
    var rateNote = ""
    var lostThisSession = 0
    var shownThisSession = 0
    /// The streaming core's own verdict on the connection.
    var connectionPoor = false
    /// One line on a Steam Controller. Empty without one.
    var controllerNote = ""
}

extension PerformanceReading {
    /// How a number is doing. Fine is plain, one to watch is yellow, and the cause of a stutter
    /// sits on solid red: red text alone is too close to the glass in brightness to stand out.
    enum Level {
        case fine, watch, bad

        var colour: Color {
            switch self {
            case .fine: return .primary
            case .watch: return .yellow
            case .bad: return .red
            }
        }
    }

    private var frameTime: Double { 1000 / Double(max(askedFrameRate, 1)) }

    /// Yellow while the adjuster is holding the rate below what was set.
    var rateLevel: Level { rateLimit < rateCeiling ? .watch : .fine }

    var networkLevel: Level {
        guard let ms = figures.networkMs else { return .fine }
        return ms >= 50 ? .bad : ms >= 20 ? .watch : .fine
    }

    /// The PC taking longer than a frame lasts is a stutter the network had no part in.
    var pcLevel: Level {
        guard let pc = figures.pc else { return .fine }
        return pc.average >= frameTime ? .bad : pc.most >= frameTime ? .watch : .fine
    }

    /// The same line the data rate adjuster draws: one lost frame is a blip, more is the network struggling.
    var lostLevel: Level {
        let lost = figures.lostFrames, total = lost + figures.shownFrames
        if lost >= 2 || (total > 0 && lost / total >= 0.03) { return .bad }
        return lost > 0 ? .watch : .fine
    }

    static func mbps(_ kbps: Double) -> String {
        kbps >= 99_950 ? String(format: "%.0f", kbps / 1000) : String(format: "%.1f", kbps / 1000)
    }

    /// A limit as set: whole numbers stay whole.
    private static func limit(_ kbps: Int) -> String {
        kbps % 1000 == 0 ? "\(kbps / 1000)" : String(format: "%.1f", Double(kbps) / 1000)
    }

    private static func ms(_ value: Double) -> String {
        value >= 10 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }

    var framesText: String { String(format: "%.0f", figures.framesPerSecond) }
    var rateText: String { Self.mbps(figures.videoKbps) }
    var rateCaption: String { "Mbps of \(Self.limit(rateLimit))" }
    var networkText: String { figures.networkMs.map { String(format: "%.0f", $0) } ?? "–" }
    var pcText: String { figures.pc.map { Self.ms($0.average) } ?? "–" }
    var lostText: String { String(format: "%.0f", figures.lostFrames) }

    /// The detail behind the numbers, as label and value pairs.
    var details: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        let codec = figures.codec.isEmpty ? "" : ", \(figures.codec)"
        rows.append(("Picture", "\(width) × \(height)\(codec), \(askedFrameRate) frames a second asked for"))

        let limit = rateNote.isEmpty ? "\(Self.limit(rateLimit)) Mbps" : rateNote
        rows.append(("Data rate", "\(rateText) Mbps of picture arriving. Limit \(limit)"))

        if let ms = figures.networkMs {
            let spread = figures.networkVarianceMs.map { String(format: ", varies by %.0f ms", $0) } ?? ""
            rows.append(("Network", String(format: "%.0f ms to the PC and back", ms) + spread))
        } else {
            rows.append(("Network", "Not measured yet"))
        }

        if let pc = figures.pc {
            rows.append(("PC", "\(Self.ms(pc.least)) to \(Self.ms(pc.most)) ms a frame, \(Self.ms(pc.average)) on average"))
        } else {
            rows.append(("PC", "This PC does not report its time per frame"))
        }

        if lostThisSession == 0 {
            rows.append(("Frames lost", "None since the game came up"))
        } else {
            let total = lostThisSession + shownThisSession
            let share = total > 0 ? Double(lostThisSession) / Double(total) * 100 : 0
            rows.append(("Frames lost", "\(lostThisSession.formatted()) of \(total.formatted()) since the game came up"
                         + String(format: " (%.2f%%)", share)))
        }

        if connectionPoor {
            rows.append(("Connection", "Struggling: the PC's data is arriving late or not at all"))
        }
        rows.append(("Playing for", Self.clock(figures.playingFor)))
        if !controllerNote.isEmpty {
            rows.append(("Steam Controller", controllerNote))
        }
        return rows
    }

    static func clock(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds))
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

struct PerformanceStrip: View {
    let reading: PerformanceReading
    @Binding var detailed: Bool

    var body: some View {
        Button {
            withAnimation(.snappy) { detailed.toggle() }
        } label: {
            // The numbers stay put right above the picture; the detail opens above them.
            VStack(spacing: 14) {
                if detailed {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                        ForEach(reading.details, id: \.label) { row in
                            GridRow {
                                Text(row.label)
                                    .foregroundStyle(.secondary)
                                    .gridColumnAlignment(.trailing)
                                Text(row.value)
                                    .monospacedDigit()
                            }
                        }
                    }
                    .font(.callout)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                }
                HStack(spacing: 0) {
                    tile(reading.framesText, "FPS", says: "\(reading.framesText) frames a second")
                    separator
                    tile(reading.rateText, reading.rateCaption, reading.rateLevel,
                         says: "\(reading.rateText) megabits a second arriving")
                    separator
                    tile(reading.networkText, "ms network", reading.networkLevel,
                         says: "\(reading.networkText) milliseconds to the PC and back")
                    separator
                    tile(reading.pcText, "ms PC", reading.pcLevel,
                         says: "\(reading.pcText) milliseconds a frame on the PC")
                    separator
                    tile(reading.lostText, "lost", reading.lostLevel,
                         says: "\(reading.lostText) frames lost in the last second")
                    if reading.connectionPoor {
                        separator
                        VStack(spacing: 4) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background(Color.red, in: Capsule())
                            Text("poor connection")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(minWidth: 124)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("The connection is poor")
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(.hoverEffect, shape)
            .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .floatingGlass(in: shape)
        .help(detailed ? "Show less" : "Show the detail behind these numbers")
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: detailed ? 30 : 38, style: .continuous)
    }

    private var separator: some View {
        Divider().frame(height: 40)
    }

    private func tile(_ value: String, _ caption: String, _ level: PerformanceReading.Level = .fine,
                      says spoken: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(level == .bad ? Color.white : level.colour)
                .padding(.horizontal, level == .bad ? 12 : 0)
                .frame(height: 36)
                .background { if level == .bad { Capsule().fill(Color.red) } }
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        // Wide enough for the longest value, so the strip does not twitch as numbers change.
        .frame(minWidth: 124)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}
