//
//  ScreenShape.swift
//  Pythia
//
//  The shape of the screen a game is played on: the PC's virtual display is made in it, and the
//  stream's window takes it. Chosen from the bar under the stream, also while a game runs.
//

import SwiftUI
import UIKit

enum ScreenShape: String, CaseIterable, Identifiable {
    // Narrowest first, the order they are offered in.
    case classic
    case tall
    case standard
    case ultrawide
    case superUltrawide

    var id: String { rawValue }

    var name: String {
        switch self {
        case .classic: return "Classic"
        case .tall: return "Tall"
        case .standard: return "Standard"
        case .ultrawide: return "Ultrawide"
        case .superUltrawide: return "Super ultrawide"
        }
    }

    /// As monitors are sold: "21:9".
    var ratio: String {
        switch self {
        case .classic: return "4:3"
        case .tall: return "16:10"
        case .standard: return "16:9"
        case .ultrawide: return "21:9"
        case .superUltrawide: return "32:9"
        }
    }

    /// The screen's size for a picture height from the Picture size setting (720, 1080, 1440, 2160).
    func size(forHeight height: Int) -> (width: Int, height: Int) {
        var width: Int
        switch self {
        case .classic: width = height * 4 / 3
        case .tall: width = height * 16 / 10
        case .standard: width = height * 16 / 9
        case .ultrawide:
            // The sizes ultrawide monitors come in. Games list these by name; none is exactly 21:9.
            switch height {
            case 720: width = 1720
            case 1080: width = 2560
            case 1440: width = 3440
            case 2160: width = 5120
            default: width = height * 43 / 18
            }
        case .superUltrawide: width = height * 32 / 9
        }
        width -= width % 2
        // Nothing wider than 5120: past it is more than a 4K picture and a half, every frame.
        guard width > Self.widest else { return (width, height) }
        var shorter = Self.widest * height / width
        shorter -= shorter % 2
        return (Self.widest, shorter)
    }

    private static let widest = 5120

    /// The shape a picture of this size is, or is nearest to.
    static func closest(toWidth width: Int, height: Int) -> ScreenShape {
        guard width > 0, height > 0 else { return .standard }
        let aspect = Double(width) / Double(height)
        return allCases.min { abs($0.aspect - aspect) < abs($1.aspect - aspect) } ?? .standard
    }

    private var aspect: Double {
        let size = size(forHeight: 1080)
        return Double(size.width) / Double(size.height)
    }
}

extension StreamSettings {
    /// The shape last chosen for a PC. Kept for each PC, since it is that PC's screen.
    static func shape(forHost uuid: String) -> ScreenShape {
        UserDefaults.standard.string(forKey: shapeKey(uuid)).flatMap(ScreenShape.init(rawValue:)) ?? .standard
    }

    static func setShape(_ shape: ScreenShape, forHost uuid: String) {
        UserDefaults.standard.set(shape.rawValue, forKey: shapeKey(uuid))
    }

    private static func shapeKey(_ uuid: String) -> String { "pythia.stream.shape.\(uuid)" }
}

/// Gives the window the picture's shape, at the height it has, and keeps that shape when the
/// window is resized by hand. Without it a picture that is not 16:9 sits in a 16:9 window with
/// glass at its sides.
struct WindowShape: UIViewRepresentable {
    /// Width over height.
    let aspect: CGFloat

    func makeUIView(context: Context) -> ShapeView {
        let view = ShapeView()
        view.isUserInteractionEnabled = false
        view.aspect = aspect
        return view
    }

    func updateUIView(_ view: ShapeView, context: Context) {
        view.aspect = aspect
    }

    final class ShapeView: UIView {
        var aspect: CGFloat = 0 {
            didSet { if aspect != oldValue { fit() } }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            fit()
        }

        private func fit() {
            // A headset's window can be given any shape. A phone's screen is the shape it is: the
            // picture is fitted into it where it is drawn.
            #if os(visionOS)
            guard aspect > 0, let window, let scene = window.windowScene else { return }
            let now = window.bounds.size
            guard now.height > 0 else { return }
            var size = CGSize(width: (now.height * aspect).rounded(), height: now.height)
            // A very wide picture keeps to a width a person can still take in, and gets shorter.
            if size.width > Self.widest {
                size = CGSize(width: Self.widest, height: (Self.widest / aspect).rounded())
            }
            let preferences = UIWindowScene.GeometryPreferences.Vision(size: size, resizingRestrictions: .uniform)
            scene.requestGeometryUpdate(preferences) { error in
                NSLog("[Pythia] the window did not take the picture's shape: %@", error.localizedDescription)
            }
            #endif
        }

        private static let widest: CGFloat = 2800
    }
}
