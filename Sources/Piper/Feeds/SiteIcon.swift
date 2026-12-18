import AppKit
import Feeds
import PiperCore
import SwiftUI

/// The icon of a site, or a tile with the first letter of its title while the
/// site has no icon.
struct SiteIcon: View {
    let favicons: FaviconStore
    let host: String
    let title: String
    var side: CGFloat = Metrics.size

    /// The icon that the task of this view loaded, with its host.
    @State private var loaded: (host: String, image: NSImage)?

    private var radius: CGFloat { side * Metrics.tileCornerFraction }

    private var image: NSImage? {
        if let loaded, loaded.host == host { return loaded.image }
        return favicons.image(for: host)
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: radius))
            } else {
                Text(Self.monogram(title))
                    .font(.system(size: side * Metrics.monogramFraction, weight: .bold))
                    .foregroundStyle(PiperTheme.onAccent)
                    .frame(width: side, height: side)
                    .background(Color(nsColor: Self.tagColor(for: host)), in: RoundedRectangle(cornerRadius: radius))
            }
        }
        .accessibilityHidden(true)
        // Each icon loads in its own view, so a new icon draws only the rows of its site.
        .task(id: host) {
            guard let image = await favicons.loadImage(for: host), !Task.isCancelled else { return }
            loaded = (host, image)
        }
    }
}

extension SiteIcon {
    enum Metrics {
        static let size: CGFloat = 18
        /// The corner radius of a tile, as a fraction of its side.
        static let tileCornerFraction: CGFloat = 0.28
        /// The size of the letter on a tile, as a fraction of its side.
        static let monogramFraction: CGFloat = 0.6
        /// The colors of the letter tiles of sites, in the order of the rows:
        /// violet, emerald, orange, sky, rose, lime, fuchsia, and amber. Rows
        /// next to each other get hues that are far apart. Each color is the
        /// Tailwind shade 500 in the light appearance and 400 in the dark.
        static let tags: [NSColor] = [
            PiperTheme.color(light: 0x8B5CF6, dark: 0xA78BFA), PiperTheme.color(light: 0x10B981, dark: 0x34D399),
            PiperTheme.claudeNS, PiperTheme.color(light: 0x0EA5E9, dark: 0x38BDF8),
            PiperTheme.color(light: 0xF43F5E, dark: 0xFB7185), PiperTheme.color(light: 0x84CC16, dark: 0xA3E635),
            PiperTheme.color(light: 0xD946EF, dark: 0xE879F9), PiperTheme.starNS
        ]
    }

    /// The color of the letter tile of a site. One site has one color in every list.
    static func tagColor(for host: String) -> NSColor {
        let colors = Metrics.tags
        return colors[Site(host: host).key.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 997 } % colors.count]
    }

    /// The letter on a tile: the first letter or digit of the name, in capitals.
    static func monogram(_ name: String) -> String {
        name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "•"
    }
}
