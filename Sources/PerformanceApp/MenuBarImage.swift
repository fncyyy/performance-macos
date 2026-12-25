import AppKit

/// Draws a readout as a template image, which macOS colors to suit the menu bar.
enum MenuBarImage {
    static let height: CGFloat = 22
    private static let spacing: CGFloat = 7
    private static let badgeWidth: CGFloat = 18

    static func make(_ readout: MenuBarReadout) -> NSImage {
        // Drawn on demand, so it's sharp on every display.
        let image = NSImage(size: NSSize(width: width(readout), height: height), flipped: false) { _ in
            draw(readout)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func width(_ readout: MenuBarReadout) -> CGFloat {
        var widths = readout.items.map(width)
        if widths.isEmpty { widths = [badgeWidth] }
        if readout.badge != nil { widths.insert(badgeWidth, at: 0) }
        return widths.reduce(0, +) + spacing * CGFloat(widths.count - 1)
    }

    /// Goes by the longest text the item can have, not by what it says now.
    static func width(_ item: MenuBarReadout.Item) -> CGFloat {
        if item.kind == .network { return ceil(arrowWidth + size(item.widest, small)) }
        if item.side != nil { return ceil(sideWidth + max(size(item.widest, pair), size(item.top, pair), size(item.bottom, pair))) }
        return ceil(max(size(item.top, label), size(item.widest, value), size(item.bottom, value)))
    }

    // MARK: - Drawing

    private static let arrowWidth: CGFloat = 10
    /// A sideways label and the gaps around it.
    private static let sideWidth: CGFloat = 9
    private static var sideLabel: NSFont { .systemFont(ofSize: 7, weight: .semibold) }
    private static var label: NSFont { .systemFont(ofSize: 8, weight: .semibold) }
    private static var value: NSFont { .monospacedDigitSystemFont(ofSize: 12, weight: .medium) }
    private static var small: NSFont { .monospacedDigitSystemFont(ofSize: 9, weight: .medium) }

    private static var pair: NSFont { .monospacedDigitSystemFont(ofSize: 10, weight: .medium) }

    private static func draw(_ readout: MenuBarReadout) {
        var x: CGFloat = 0
        if let badge = readout.badge {
            symbol(badge.rawValue, x)
            x += badgeWidth + spacing
        }
        if readout.items.isEmpty { symbol("gauge.with.dots.needle.50percent", x) }
        for item in readout.items {
            let width = width(item)
            if item.kind == .network {
                text("↑", small, x, baseline: 12.5)
                text(item.top, small, x + width - size(item.top, small), baseline: 12.5)
                text("↓", small, x, baseline: 3)
                text(item.bottom, small, x + width - size(item.bottom, small), baseline: 3)
            } else if let side = item.side {
                sideways(side, x)
                text(item.top, pair, x + sideWidth, baseline: 12.5)
                text(item.bottom, pair, x + sideWidth, baseline: 2.5)
            } else {
                text(item.top, label, x, baseline: 13.5)
                text(item.bottom, value, x, baseline: 2.5)
            }
            x += width + spacing
        }
    }

    private static func text(_ string: String, _ font: NSFont, _ x: CGFloat, baseline: CGFloat) {
        (string as NSString).draw(at: NSPoint(x: x, y: baseline + font.descender), withAttributes: attributes(font))
    }

    /// Reads from bottom to top, centered in the menu bar.
    private static func sideways(_ string: String, _ x: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let turn = NSAffineTransform()
        // Round letters are slightly taller than the rest, and the image's edge would cut that off.
        turn.translateX(by: x + 1 + sideLabel.capHeight, yBy: (height - size(string, sideLabel)) / 2)
        turn.rotate(byDegrees: 90)
        turn.concat()
        text(string, sideLabel, 0, baseline: 0)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func size(_ string: String, _ font: NSFont) -> CGFloat {
        (string as NSString).size(withAttributes: attributes(font)).width
    }

    private static func attributes(_ font: NSFont) -> [NSAttributedString.Key: Any] { [.font: font, .foregroundColor: NSColor.black] }

    private static func symbol(_ name: String, _ x: CGFloat) {
        let style = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(style) else { return }
        let size = image.size
        image.draw(in: NSRect(x: x + (badgeWidth - size.width) / 2, y: (height - size.height) / 2, width: size.width, height: size.height))
    }
}
