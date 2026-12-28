//
//  RateGovernor.swift
//  Pythia
//
//  Decides the stream's data rate from how the last few seconds went. Fed once
//  a second: it lowers the rate when frames are being lost on the network and
//  brings it back, more slowly, once the connection has been clean for a while.
//  It judges each step down by what it bought: loss that the data rate causes
//  falls with it, and loss that stays where it was has another cause (radio
//  interference, a scan), so after two steps that changed nothing it gives the
//  picture its quality back and leaves the rate alone for a while.
//  It only decides; asking the PC is the caller's job.
//

import Foundation

struct RateGovernor {
    /// The rate chosen in Stream quality. Never exceeded.
    let ceiling: Int
    /// Below this the picture is worse than the stutter it avoids.
    let floor: Int
    /// What the stream should be running at, in kbps.
    private(set) var rate: Int

    /// True while the rate is held at what was set because lowering it did not reduce the loss.
    var holding: Bool { hold > 0 }

    /// Whether each of the last few seconds lost enough to count, and how many frames each lost.
    private var recent: [Bool] = []
    private var recentLost: [Double] = []
    /// Seconds left before the last change can be judged.
    private var settling = 0
    /// Seconds the connection has been clean, give or take the odd lost frame.
    private var clean = 0
    /// Frames lost a second when the rate was last stepped down, to judge that step by.
    private var lossAtLastStep: Double?
    /// Steps down in a row that left the loss much as it was.
    private var stepsThatDidNotHelp = 0
    /// Seconds left of holding, and how long the next hold will be.
    private var hold = 0
    private var nextHold = RateGovernor.firstHold

    private static let window = 5
    private static let settleSeconds = 3
    private static let firstRaiseAfter = 20
    private static let nextRaiseAfter = 10
    private static let firstHold = 60
    private static let longestHold = 300

    init(ceiling: Int) {
        self.ceiling = ceiling
        floor = min(ceiling, max(4000, ceiling / 4))
        rate = ceiling
    }

    /// One more second of the stream. Returns the new rate when it should change.
    mutating func step(lostFrames: Double, shownFrames: Double) -> Int? {
        // One lost frame is a blip. Two in a second, or three in a hundred, is the network struggling.
        let total = lostFrames + shownFrames
        let bad = lostFrames >= 2 || (total > 0 && lostFrames / total >= 0.03)
        // A blip sets the way back up behind a little; a bad second starts it again.
        clean = bad ? 0 : lostFrames > 0 ? max(0, clean - 5) : clean + 1

        if hold > 0 {
            hold -= 1
            // A clean stretch means whatever it was has passed: judge afresh from here.
            if clean >= Self.firstRaiseAfter {
                hold = 0
                nextHold = Self.firstHold
            }
            return nil
        }
        if settling > 0 {
            settling -= 1
            return nil
        }
        recent.append(bad)
        recentLost.append(lostFrames)
        if recent.count > Self.window {
            recent.removeFirst()
            recentLost.removeFirst()
        }

        if recent.filter({ $0 }).count >= 2 {
            let loss = recentLost.reduce(0, +) / Double(recentLost.count)
            if let before = lossAtLastStep {
                // Did the last step down buy anything? It did if the loss fell by a good part.
                stepsThatDidNotHelp = loss > before * 0.6 ? stepsThatDidNotHelp + 1 : 0
            }
            if stepsThatDidNotHelp >= 2 || (stepsThatDidNotHelp >= 1 && rate <= floor) {
                // Not the data rate's doing. Give the picture its quality back and leave the rate
                // alone for a while, longer each time this happens again.
                hold = nextHold
                nextHold = min(nextHold * 2, Self.longestHold)
                lossAtLastStep = nil
                stepsThatDidNotHelp = 0
                return change(to: ceiling, cleanAfter: 0)
            }
            if rate > floor {
                lossAtLastStep = loss
                return change(to: max(floor, Self.rounded(Double(rate) * 0.7)), cleanAfter: 0)
            }
        }
        if clean >= Self.firstRaiseAfter, rate < ceiling {
            // The loss answered to the rate after all, or has gone: forget the tally.
            lossAtLastStep = nil
            stepsThatDidNotHelp = 0
            nextHold = Self.firstHold
            // Back up in tenths of the way, and sooner the second time if it stays clean.
            let raised = min(ceiling, rate + max(1000, ceiling / 10))
            return change(to: raised, cleanAfter: Self.firstRaiseAfter - Self.nextRaiseAfter)
        }
        return nil
    }

    private mutating func change(to new: Int, cleanAfter: Int) -> Int? {
        recent.removeAll()
        recentLost.removeAll()
        guard new != rate else { return nil }
        rate = new
        settling = Self.settleSeconds
        clean = cleanAfter
        return new
    }

    private static func rounded(_ kbps: Double) -> Int {
        Int((kbps / 500).rounded()) * 500
    }
}

/// One second of the stream in numbers, from the core's own counters.
struct StreamFigures {
    /// The PC's time to capture and encode a frame over the second, in milliseconds.
    struct PCTime {
        var least: Double
        var most: Double
        var average: Double
    }

    /// When the second ended; two readings with the same value are the same second.
    var windowEnd: Double
    var shownFrames: Double
    var lostFrames: Double
    /// How long the "second" really was: the core closes it on the first frame after one has passed.
    var seconds = 1.0
    /// Picture data that arrived, in kbps. Less than the data rate limit, which also covers
    /// error correction and sound.
    var videoKbps = 0.0
    /// There and back to the PC, in milliseconds. Nil until the core has an estimate.
    var networkMs: Double?
    var networkVarianceMs: Double?
    /// Nil when the PC does not report it.
    var pc: PCTime?
    var codec = ""
    /// Seconds since the first frame arrived.
    var playingFor = 0.0

    var framesPerSecond: Double { seconds > 0 ? shownFrames / seconds : 0 }
}

extension StreamFigures {
    init?(_ metrics: [AnyHashable: Any]?) {
        func number(_ key: String) -> Double? { (metrics?[key] as? NSNumber)?.doubleValue }
        guard let end = number("windowEnd"),
              let shown = number("receivedFrames"),
              let lost = number("lostFrames") else { return nil }
        self.init(windowEnd: end, shownFrames: shown, lostFrames: lost)
        seconds = number("sampleSeconds") ?? 1
        videoKbps = number("videoKbps") ?? 0
        if let rtt = number("rttMs"), rtt >= 0 {
            networkMs = rtt
            networkVarianceMs = number("rttVarianceMs").flatMap { $0 >= 0 ? $0 : nil }
        }
        if let frames = number("hostFrames"), frames > 0,
           let least = number("hostMinMs"), let most = number("hostMaxMs"), let average = number("hostAvgMs") {
            pc = PCTime(least: least, most: most, average: average)
        }
        codec = metrics?["codec"] as? String ?? ""
        playingFor = number("streamUptimeSeconds") ?? 0
    }
}
