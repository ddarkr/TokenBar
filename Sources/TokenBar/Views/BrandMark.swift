import AppKit
import SwiftUI

extension Color {
    static let tokenBarAccent = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 0x73 / 255.0, green: 0xEF / 255.0, blue: 0xD7 / 255.0, alpha: 1)
                : NSColor(srgbRed: 0x00 / 255.0, green: 0x65 / 255.0, blue: 0x60 / 255.0, alpha: 1)
        })
}

/// The popover and Settings sidebar share the B-Meter template.
struct BrandMark: View {
    @Environment(\.colorScheme) private var scheme
    private var indicator: Color {
        scheme == .dark
            ? Color(red: 1, green: 0.71, blue: 0.36)
            : Color(red: 0.72, green: 0.29, blue: 0)
    }

    /// Loaded once: `NSImage` PDF rasterisation is not free and the mark is
    /// drawn on every popover layout pass.
    private static let image: NSImage? = {
        guard let url = Bundle.tokenBarResources.url(forResource: "brandmark", withExtension: "pdf"),
            let img = NSImage(contentsOf: url)
        else { return nil }
        img.isTemplate = true
        return img
    }()

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image)
                .resizable()
                .renderingMode(.template)
                .aspectRatio(contentMode: .fit)
                // Isolate the dot in the tightly cropped PDF without redrawing the glyph.
                .foregroundStyle(
                    EllipticalGradient(
                        colors: [indicator, .tokenBarAccent],
                        center: UnitPoint(x: 0.858, y: 0.196),
                        startRadiusFraction: 0.12, endRadiusFraction: 0.16))
        } else {
            // An unbundled build with no resource bundle still lays out the
            // header correctly rather than collapsing the frame to zero.
            Color.clear
        }
    }
}
