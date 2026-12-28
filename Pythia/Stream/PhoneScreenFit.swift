//
//  PhoneScreenFit.swift
//  Pythia
//
//  A phone's screen is the shape it is, and a game is asked for in that shape: the PC makes the
//  screen the game runs on to match (as it does for the Vision Pro app's screen shapes), and the
//  picture then fills the phone's screen with no bars.
//
//  The stream can be asked for in the shape of the device's own screen, so there are no black
//  bars. The Duo's screens
//
//  By itself this is on where the screen is less wide than 16:9 (the Duo, closed or open), and
//  off on a phone that is wider: there the bars are at the two ends, under the camera's island
//  and the round corners, and a picture that fills the screen loses some of itself to them.
//  Settings, Stream has the switch for either way.
//

#if os(iOS)
import UIKit

@MainActor
enum PhoneScreenFit {
    /// The owner's own choice, when they have made one. Unset: by the screen's shape.
    static let key = "pythia.stream.fillScreen"

    /// How much wider than tall the screen is, held on its side. The window's, which on the
    /// Duo is the cover's or the open screen's, whichever the app is on.
    static var aspect: Double {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let size = scene?.keyWindow?.bounds.size ?? scene?.screen.bounds.size ?? CGSize(width: 16, height: 9)
        return Double(max(size.width, size.height)) / Double(max(min(size.width, size.height), 1))
    }

    /// What it does with no choice made: fills where 16:9 would leave bars along the long sides.
    static var fillsByItself: Bool { aspect < 16.0 / 9.0 }

    static var fills: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fillsByItself
    }

    /// The picture's size for a height from the Picture size setting: as wide as the screen's
    /// shape makes it, to the nearest whole number of fours (encoders want even numbers, and
    /// some of their blocks sit better on fours).
    static func size(forHeight height: Int, aspect: Double) -> (width: Int, height: Int) {
        let width = (Int((Double(height) * aspect).rounded()) + 2) / 4 * 4
        // Nothing wider than the Vision Pro app's widest: past it is more than a 4K picture and a half.
        return (min(max(width, height), 5120), height)
    }

    /// Whether a picture of this shape is near enough the screen's to be drawn filling it. A
    /// picture rounded to whole numbers is a hair off the screen's shape, and the Duo's two
    /// screens differ by a fiftieth: better a sliver cut from two edges than a hairline of
    /// black along them.
    static func nearlyFills(width: Int32, height: Int32) -> Bool {
        guard height > 0 else { return false }
        let picture = Double(width) / Double(height)
        return abs(picture - aspect) / aspect < 0.03
    }

    /// Asks for the game in the screen's own shape, where that is wanted.
    static func apply(to config: StreamConfiguration) {
        guard fills else { return }
        let size = size(forHeight: Int(config.height), aspect: aspect)
        config.width = Int32(size.width)
        config.height = Int32(size.height)
    }
}
#endif
