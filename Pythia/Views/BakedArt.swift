//
//  BakedArt.swift
//  Pythia
//
//  A picture softened, greyed or darkened once, as a picture. The interface used to ask for
//  these as it drew (a blur behind the games, a blur behind a game that is starting), and a
//  blur asked for that way is worked out again every time the window is redrawn: each frame
//  while something in it moves, such as a tile answering a look or a spinner turning. Done
//  once here, the window has only a picture to draw.
//

import CoreImage
import UIKit

enum BakedArt {
    /// What the picture is for: each has its own softness and darkness.
    enum Use: String {
        /// Behind the library's row: the game's banner, greyed, a little soft, half dark.
        case backdrop
        /// Behind the row when the game has no banner: its cover, far out of focus, half dark.
        case farBackdrop
        /// Behind a cover shown whole in a wide tile: the same cover out of focus, a little dark.
        case tileFill
        /// Behind a game that is starting: its art far out of focus and dim.
        case launch

        /// Pixels across. What is far out of focus needs few.
        var width: CGFloat {
            switch self {
            case .backdrop: return 960
            case .farBackdrop, .tileFill, .launch: return 256
            }
        }
        /// How soft, as a share of the picture's width (the blur's radius over the width it is shown at).
        var blur: CGFloat {
            switch self {
            case .backdrop: return 3.0 / 1280
            case .farBackdrop: return 60.0 / 1280
            case .tileFill: return 30.0 / 600
            case .launch: return 80.0 / 1600
            }
        }
        var saturation: CGFloat { self == .backdrop || self == .farBackdrop ? 0.4 : 1 }
        /// How much of its light is left: 1 as it is.
        var light: CGFloat {
            switch self {
            case .backdrop, .farBackdrop: return 0.5
            case .tileFill: return 0.78
            case .launch: return 0.4
            }
        }
    }

    /// Worked in the picture's own numbers, not in linear light: that is how the interface
    /// dims and blurs, and half the light counted the other way comes out far brighter.
    private static let context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: NSNull()])
    /// Made once for each picture and use, and let go with the picture.
    private static let kept = NSMapTable<UIImage, NSMutableDictionary>(keyOptions: [.weakMemory, .objectPointerPersonality],
                                                                      valueOptions: .strongMemory)
    private static let lock = NSLock()

    /// `image` as it is wanted for `use`, made the first time it is asked for.
    static func picture(_ image: UIImage, for use: Use) -> UIImage {
        lock.lock()
        if let made = kept.object(forKey: image)?[use.rawValue] as? UIImage {
            lock.unlock()
            return made
        }
        lock.unlock()
        let made = make(image, for: use)
        lock.lock()
        let uses = kept.object(forKey: image) ?? NSMutableDictionary()
        uses[use.rawValue] = made
        kept.setObject(uses, forKey: image)
        lock.unlock()
        return made
    }

    /// The work itself. Returns the picture untouched if it cannot be read.
    static func make(_ image: UIImage, for use: Use) -> UIImage {
        guard let source = image.cgImage else { return image }
        var picture = CIImage(cgImage: source)
        let scale = min(1, use.width / max(picture.extent.width, 1))
        if scale < 1 {
            picture = picture.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        }
        let whole = picture.extent
        if use.saturation != 1 {
            picture = picture.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: use.saturation])
        }
        if use.light != 1 {
            let light = use.light
            picture = picture.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: light, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: light, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: light, w: 0),
            ])
        }
        if use.blur > 0 {
            // Its edge carried outwards first, so the blur does not fade the picture's border to nothing.
            picture = picture.clampedToExtent().applyingGaussianBlur(sigma: Double(use.blur * whole.width)).cropped(to: whole)
        }
        guard let made = context.createCGImage(picture, from: whole) else { return image }
        return UIImage(cgImage: made, scale: 1, orientation: image.imageOrientation)
    }
}
