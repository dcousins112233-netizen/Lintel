import AppKit
import SwiftUI

/// Lintel's mark: a beam resting on two posts, with an arched opening beneath.
enum Glyph {
    static func path(in r: CGRect) -> CGPath {
        // y runs downward, as in SwiftUI.
        let p = CGMutablePath()
        let beam = r.height * 0.27
        p.addRoundedRect(in: CGRect(x: r.minX, y: r.minY, width: r.width, height: beam),
                         cornerWidth: beam * 0.35, cornerHeight: beam * 0.35)
        let post = r.width * 0.19, inset = r.width * 0.09, top = r.minY + beam + r.height * 0.09
        for x in [r.minX + inset, r.maxX - inset - post] {
            p.addRoundedRect(in: CGRect(x: x, y: top, width: post, height: r.maxY - top),
                             cornerWidth: post * 0.3, cornerHeight: post * 0.3)
        }
        return p
    }

    struct Mark: Shape {
        func path(in rect: CGRect) -> Path { Path(Glyph.path(in: rect)) }
    }

    static func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(path(in: CGRect(x: 1.5, y: 2.5, width: 15, height: 13)))
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Lintel"
        return image
    }
}
