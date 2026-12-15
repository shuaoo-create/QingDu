import SwiftUI
import AppKit

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

extension Band {
    var fill: NSColor {
        NSColor(hex: [0xFF8582, 0xFFBF67, 0xA7C7FF, 0x67E1D4, 0x9AE55F][rawValue])
    }
    var deep: NSColor {
        NSColor(hex: [0xA02E36, 0x8C4B00, 0x315993, 0x006B64, 0x366811][rawValue])
    }
}

enum Style {
    static let ink = NSColor(hex: 0x102335)
    static let idle = NSColor(hex: 0xD6DFE8)
    static let mint = NSColor(hex: 0x86E6D1)
    static let dark = NSColor(hex: 0x123E3B)
    static func face(_ size: CGFloat, strong: Bool = false) -> Font {
        for name in strong ? ["DengXian-Bold", "MicrosoftYaHei-Bold", "PingFangSC-Semibold"]
                           : ["DengXian-Regular", "MicrosoftYaHei", "PingFangSC-Regular"] {
            if let font = NSFont(name: name, size: size) { return Font(font) }
        }
        return .system(size: size, weight: strong ? .semibold : .regular)
    }

    static func badge(_ value: String, band: Band?) -> NSImage {
        let size = NSSize(width: 36, height: 18)
        let bg = band?.fill ?? idle
        let image = NSImage(size: size, flipped: false) { rect in
            bg.setFill()
            let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            path.fill()
            ink.withAlphaComponent(0.16).setStroke()
            path.lineWidth = 0.7
            path.stroke()
            if value == "Ⅱ" {
                ink.setFill()
                for x in [13.0, 20.0] {
                    NSBezierPath(roundedRect: NSRect(x:x,y:4,width:3,height:10), xRadius:1, yRadius:1).fill()
                }
            } else {
                let font = NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
                let str = NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: ink])
                let s = str.size()
                str.draw(at: NSPoint(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2 + 0.35))
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// App mark and reading illustration share a single vector face.
struct FaceMark: View {
    var expression: Double
    var ink: Color
    var resting = false
    var body: some View {
        Canvas { c, size in
            let k = min(size.width, size.height) / 100
            c.scaleBy(x: k, y: k)
            let stroke = StrokeStyle(lineWidth: 5.6, lineCap: .round, lineJoin: .round)
            for x: Double in [34,66] {
                if resting || expression > 0.44 {
                    var eye = Path()
                    eye.move(to: CGPoint(x:x-6,y:43))
                    eye.addQuadCurve(to: CGPoint(x:x+6,y:43), control: CGPoint(x:x,y:resting ? 50 : 33))
                    c.stroke(eye, with: .color(ink), style: stroke)
                } else {
                    c.fill(Path(ellipseIn: CGRect(x:x-3.8,y:34,width:7.6,height:12)), with:.color(ink))
                }
            }
            var smile = Path()
            let e = resting ? 0.50 : expression
            smile.move(to: CGPoint(x:30,y:65-e*6))
            smile.addQuadCurve(to: CGPoint(x:70,y:65-e*6), control: CGPoint(x:50,y:65+e*21))
            c.stroke(smile, with:.color(ink), style:stroke)
        }
    }
}

struct AppMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Color(nsColor: Style.mint),Color(nsColor: Band.higher.fill)],
                                     startPoint: .topLeading, endPoint:.bottomTrailing))
            FaceMark(expression: 0.8, ink: Color(nsColor: Style.dark))
        }.frame(width: 28, height: 28)
    }
}
