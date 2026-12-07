import AppKit

/// Design tokens from ui_design/DESIGN.md §2 (verbatim values).
enum D {
    // Colors
    static let surface = NSColor(hex: 0x131315)
    static let control = NSColor(hex: 0x202024)
    static let controlSelected = NSColor(hex: 0x3A3A40)
    static let track = NSColor(hex: 0x232327)
    static let textPrimary = NSColor(hex: 0xF5F5F7)
    static let textSecondary = NSColor(hex: 0xA1A1A8)
    static let switchOn = NSColor(hex: 0x0A84FF)
    static let statusOk = NSColor(hex: 0x30D158)
    static let onFill = NSColor(hex: 0x1A1A1C)
    static let thumbDark = NSColor(hex: 0x0F0F11)
    static let offStroke = NSColor(hex: 0x8E8E96)
    static let whiteRing = NSColor(white: 1, alpha: 0.14)

    static let hairline = NSColor(white: 1, alpha: 0.08)
    static let trackBorder = NSColor(white: 1, alpha: 0.12)

    // Geometry
    static let popoverWidth: CGFloat = 360
    static let padding: CGFloat = 20
    static let contentWidth: CGFloat = 320      // popoverWidth - 2 * padding
    static let sectionGap: CGFloat = 20

    // Type
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    // Color-mode swatch hues for the Party conic gradient
    static let partyColors: [NSColor] = [
        NSColor(hex: 0xFF3B8D), NSColor(hex: 0xFFB020), NSColor(hex: 0x34D399),
        NSColor(hex: 0x38BDF8), NSColor(hex: 0xA855F7), NSColor(hex: 0xFF3B8D),
    ]
    static let tempStops: (colors: [NSColor], locations: [CGFloat]) = (
        [NSColor(hex: 0xFF8E1C), NSColor(hex: 0xFFB36B), NSColor(hex: 0xFFD6AE),
         NSColor(hex: 0xFFEFE0), NSColor(hex: 0xF4F6FF), NSColor(hex: 0xCFE0FF)],
        [0, 0.22, 0.44, 0.66, 0.82, 1.0]
    )
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
    }
}

// MARK: - Helpers

func lightDisplayColour(_ state: LightUIState) -> NSColor {
    guard state.isOn else { return D.textSecondary }
    if state.mode == .colour {
        return NSColor(hue: CGFloat(state.hue) / 360, saturation: CGFloat(state.saturation),
                       brightness: 1, alpha: 1)
    }
    // Perceived white pulled toward cream (matches Controls preview math upstream).
    let t = Double(state.kelvin) / 100
    let r = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
    let g = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
    let b = t >= 66 ? 255 : (t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307)
    func mix(_ v: Double, _ cream: Double) -> Double { (min(max(v, 0), 255) / 255) * 0.3 + cream * 0.7 }
    return NSColor(calibratedRed: CGFloat(mix(r, 1)), green: CGFloat(mix(g, 1)),
                   blue: CGFloat(mix(b, 0.8)), alpha: 1)
}

/// Capsule helper for drawing.
func capsulePath(_ rect: CGRect) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
}

// MARK: - Menu bar bulb icon (DESIGN.md §4, non-template with colour dot)

enum MenuBarIcon {
    /// Draws the Lucide-style bulb on a 24-grid; scale param grows the canvas for the dot.
    static func image(isOn: Bool, dotColour: NSColor?, syncing: Bool = false, size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size + 2), flipped: false) { rect in
            let s = rect.width / 24
            let stroke = NSColor(hex: isOn ? 0xF5F5F7 : 0x8E8E96)
            let path = NSBezierPath()
            path.lineWidth = 2 * s
            path.lineCapStyle = .round
            path.lineJoinStyle = .round

            // Bulb dome: circle centred (12, 8) r=6, open at the bottom.
            let c = CGPoint(x: 12 * s, y: rect.height - 8 * s)
            let r = 6 * s
            path.appendArc(withCenter: c, radius: r,
                           startAngle: 250, endAngle: 290, clockwise: true) // bottom gap
            path.appendArc(withCenter: c, radius: r,
                           startAngle: 110, endAngle: 340, clockwise: false)
            stroke.setStroke()
            if isOn {
                // Fill the dome, then re-stroke
                let fill = NSBezierPath()
                fill.appendArc(withCenter: c, radius: r, startAngle: 250, endAngle: 110, clockwise: false)
                fill.close()
                AdapterView.applyFill(fill, NSColor(hex: 0xF5F5F7))
            }
            path.stroke()

            for (x1, x2, y) in [(9.0, 15.0, 18.0), (10.0, 14.0, 22.0)] {
                let line = NSBezierPath()
                line.lineWidth = 2 * s
                line.lineCapStyle = .round
                line.move(to: CGPoint(x: x1 * s, y: rect.height - y * s))
                line.line(to: CGPoint(x: x2 * s, y: rect.height - y * s))
                stroke.setStroke()
                line.stroke()
            }

            if syncing {
                // rounded-rect badge, diagonal blue->orange gradient (DESIGN §4)
                let bRect = NSRect(x: 14 * s, y: rect.height - 14 * s, width: 13 * s, height: 9 * s)
                let badge = NSBezierPath(roundedRect: bRect, xRadius: 3 * s, yRadius: 3 * s)
                if let ctx = NSGraphicsContext.current?.cgContext {
                    ctx.saveGState()
                    badge.addClip()
                    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
                        NSColor(hex: 0x3B5CA8).cgColor, NSColor(hex: 0xD9894F).cgColor,
                    ] as CFArray, locations: [0, 1])!
                    ctx.drawLinearGradient(grad, start: CGPoint(x: bRect.minX, y: bRect.maxY),
                                           end: CGPoint(x: bRect.maxX, y: bRect.minY), options: [])
                    ctx.restoreGState()
                }
                badge.lineWidth = (1.0..<(2.0 * s)).lowerBound * 2
                badge.lineWidth = min(2 * s, 3.2)
                NSColor(hex: 0x131315).setStroke()
                badge.stroke()
            } else if let dot = dotColour {
                let dotRect = NSRect(x: 15 * s, y: rect.height - 15 * s + 2, width: 5.5 * s, height: 5.5 * s)
                dot.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }
            return true
        }
        img.isTemplate = false // non-template: the colour dot must survive tinting (DESIGN.md §4)
        return img
    }
}

enum AdapterView {
    static func applyFill(_ path: NSBezierPath, _ color: NSColor) {
        NSGraphicsContext.current?.saveGraphicsState()
        color.setFill()
        path.fill()
        NSGraphicsContext.current?.restoreGraphicsState()
    }
}
