//
//  PhonePictureZoom.swift
//  Pythia for iPhone and the Duo
//
//  Whole screen or whole picture. A phone's screen has round corners, the Duo's open screen
//  large ones, and a picture drawn to the screen's edges loses its own corners behind them:
//  a game's map or its counters, where it keeps them there.
//
//  So the picture has two sizes, and a pinch goes between them as it does in the phone's own
//  video player: fingers apart, the picture to the screen's edges; fingers together, the
//  whole picture, as large as it can be drawn with its corners inside the screen's round
//  ones. The same stream serves both: only the size it is drawn at changes, so the change is
//  at once and costs nothing. The choice is kept for each screen by its size: the Duo's
//  cover and its open screen each have their own.
//

import SwiftUI
import UIKit

/// The two sizes the game's picture is drawn at.
enum PhonePictureZoom: String {
    /// To the screen's edges: nothing black, and the picture's corners behind the screen's round ones.
    case fill
    /// All of the picture, clear of the screen's round corners.
    case fit

    var word: String { self == .fill ? "Fill" : "Fit" }
    var symbol: String {
        self == .fill ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left"
    }
}

/// Where the picture goes on a screen with round corners. Sizes in points; nothing here knows
/// of a view, so it can be checked with numbers alone.
enum PhonePictureGeometry {
    /// Room kept between the picture's corners and the screen's. The system gives a corner's
    /// rounding as one number, a circle's; the glass is cut to a curve that leaves the edge
    /// sooner than a circle of that number does and is within a point of it all the way.
    static let margin: CGFloat = 2

    /// The largest picture of this shape with all of it on the screen, the corners not counted.
    static func whole(aspect: CGFloat, in screen: CGSize) -> CGSize {
        guard aspect > 0, screen.width > 0, screen.height > 0 else { return screen }
        if screen.width > screen.height * aspect {
            return CGSize(width: screen.height * aspect, height: screen.height)
        }
        return CGSize(width: screen.width, height: screen.width / aspect)
    }

    /// By how much `whole` grows to cover the screen. One for a picture of the screen's shape.
    static func fillScale(aspect: CGFloat, in screen: CGSize) -> CGFloat {
        let whole = whole(aspect: aspect, in: screen)
        guard whole.width > 0, whole.height > 0 else { return 1 }
        return max(screen.width / whole.width, screen.height / whole.height)
    }

    /// By how much `whole` shrinks, about the screen's middle, for its corners to be inside
    /// the screen's round ones. One where they already are: a picture with bars along two
    /// sides has its corners on the straight of the screen's edge.
    static func fitScale(aspect: CGFloat, in screen: CGSize, cornerRadius: CGFloat) -> CGFloat {
        let whole = whole(aspect: aspect, in: screen)
        let radius = max(0, cornerRadius)
        guard radius > 0, whole.width > 0, whole.height > 0 else { return 1 }

        func clear(_ scale: CGFloat) -> Bool {
            // How far in from the screen's corner the picture's is, along each edge.
            let alongX = (screen.width - whole.width * scale) / 2 - margin
            let alongY = (screen.height - whole.height * scale) / 2 - margin
            // Past the corner's rounding along either edge, the screen's edge is straight.
            if alongX >= radius || alongY >= radius { return true }
            // Else it must be inside the circle the corner is rounded to.
            let x = radius - alongX, y = radius - alongY
            return x * x + y * y <= radius * radius
        }

        if clear(1) { return 1 }
        // The smaller the picture the clearer its corners: halve the gap to the largest that is.
        var clearAt: CGFloat = 0.5, notAt: CGFloat = 1
        for _ in 0..<24 {
            let middle = (clearAt + notAt) / 2
            if clear(middle) { clearAt = middle } else { notAt = middle }
        }
        return clearAt
    }
}

/// What was chosen, for each screen.
@MainActor
enum PhonePictureZoomMemory {
    /// A dictionary: the screen's size in points, long side first ("951x669"), to `fill` or `fit`.
    static let key = "pythia.stream.pictureZoom"

    static func name(of screen: CGSize) -> String {
        "\(Int(max(screen.width, screen.height).rounded()))x\(Int(min(screen.width, screen.height).rounded()))"
    }

    /// The choice made on a screen of this size, when one has been.
    static func choice(for screen: CGSize) -> PhonePictureZoom? {
        let kept = UserDefaults.standard.dictionary(forKey: key) as? [String: String]
        return kept?[name(of: screen)].flatMap(PhonePictureZoom.init(rawValue:))
    }

    static func keep(_ zoom: PhonePictureZoom, for screen: CGSize) {
        var kept = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        kept[name(of: screen)] = zoom.rawValue
        UserDefaults.standard.set(kept, forKey: key)
    }
}

/// How round the screen's corners are, asked of the system: a view that fills the window and
/// is told to keep its corners concentric with what holds it is given the screen's own. Read
/// where the system says it keeps the answer current (in the view's layout), so that the Duo
/// opened or closed in the middle of a game brings the other screen's.
struct PhoneScreenCornerReader: UIViewRepresentable {
    let found: (CGFloat) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.found = found
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.found = found
    }

    final class Probe: UIView {
        var found: ((CGFloat) -> Void)?
        private var last: CGFloat = -1

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            cornerConfiguration = .corners(radius: .containerConcentric())
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not from a file") }

        override func layoutSubviews() {
            super.layoutSubviews()
            let radius = effectiveRadius(corner: .allCorners)
            guard radius != last else { return }
            last = radius
            // Told after the layout is over: the answer changes what is laid out.
            DispatchQueue.main.async { [weak self] in self?.found?(radius) }
        }
    }
}

extension PhoneScreenCornerReader {
    /// The rounding used when the system gives none. On the Duo's open screen it gave none
    /// (a real one, though the simulator's cover screen answers 59), and
    /// the guess then in use, a sixth of the short side, came to 100 points there: Fit drew
    /// the picture at 92% where 96% clears the corners. So the Duo's two screens are known
    /// here by their sizes, each with the rounding of the shape its simulator is given for it
    /// (the open screen's measured from that shape: 53 points). Any other screen: no phone
    /// this app runs on has square corners, and theirs are about a sixth of the short side.
    static func supposed(for screen: CGSize) -> CGFloat {
        let long = max(screen.width, screen.height), short = min(screen.width, screen.height)
        if abs(long - 951) < 3, abs(short - 669) < 3 { return 53 }
        if abs(long - 678) < 3, abs(short - 466) < 3 { return 59 }
        return short * 0.15
    }
}
