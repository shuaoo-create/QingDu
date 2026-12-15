import SwiftUI
import AppKit
@main struct Icon {
    @MainActor static func main() throws {
        let _ = NSApplication.shared
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory:true)
        for side in [16,32,128,256,512] {
            for scale in [1,2] {
                let renderer = ImageRenderer(content: ZStack {
                    RoundedRectangle(cornerRadius: 193,style:.continuous)
                        .fill(LinearGradient(colors:[Color(nsColor: Style.mint),Color(nsColor: Band.higher.fill)],
                                             startPoint:.topLeading,endPoint:.bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius:193,style:.continuous).strokeBorder(.white.opacity(0.32),lineWidth:9))
                        .shadow(color:.black.opacity(0.17),radius:15,y:13)
                    FaceMark(expression: 0.9,ink:Color(nsColor:Style.dark)).padding(30)
                }.frame(width:824,height:824).padding(100))
                renderer.scale = Double(side * scale) / 1024.0
                guard let cg = renderer.cgImage else { fatalError("icon") }
                let png = NSBitmapImageRep(cgImage:cg).representation(using:.png, properties:[:])!
                let name = "icon_\(side)x\(side)" + (scale == 1 ? "" : "@2x") + ".png"
                try png.write(to:root.appendingPathComponent(name))
            }
        }
    }
}
