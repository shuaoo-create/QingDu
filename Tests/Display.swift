import AppKit
import SwiftUI

@main struct Display {
    @MainActor static func main() throws {
        let _ = NSApplication.shared
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        func save(_ cg: CGImage, _ file: String) throws {
            let data = NSBitmapImageRep(cgImage:cg).representation(using:.png, properties:[:])!
            try data.write(to:root.appendingPathComponent(file + ".png"))
        }
        let model = Model()
        func panel(_ name: String, phase: Phase = .off, meter: Meter = Meter(), help: Bool = false,
                   dark: Bool = false, trial: Bool = false) throws {
            model.preview(phase, meter, checking:trial)
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let renderer = ImageRenderer(content:Panel(model:model, showHelp:help).environment(\.colorScheme,dark ? .dark : .light))
            renderer.scale = 2
            try save(renderer.cgImage!, name)
        }
        model.reportAt = "08:00"
        let reportPanel = ImageRenderer(content:Panel(model:model,showHelp:false,showReport:true))
        reportPanel.scale = 2
        try save(reportPanel.cgImage!,"reports")
        try panel("off")
        try panel("help",help:true)
        try panel("denied",phase:.denied)
        try panel("standby",phase:.standby)
        try panel("trial",phase:.looking,trial:true)
        var meter = Meter()
        let now = ProcessInfo.processInfo.systemUptime
        for n in 0...330 {
            let lift = n < 30 ? 0 : 0.012 + sin(Double(n)/18)*0.06 + Double(max(0,n-300))/180
            let f = Features(lift:lift,width:0.95 + lift, gap:0.43,height:0.22,opening:0.04,pose:0.54)
            meter.push(.valid(f),now:now-Double(330-n)*0.2)
            if n == 16 { try panel("cal",phase:.active,meter:meter,trial:true) }
        }
        try panel("live",phase:.active,meter:meter)
        try panel("dark",phase:.active,meter:meter,dark:true)
        meter.rate(3, now:now)
        try panel("rated",phase:.active,meter:meter,trial:true)
        let images = [0,18,32,50,68,86,100].map { Style.badge(String($0),band:Band($0)) }
        let canvas = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:700,pixelsHigh:84,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        canvas.size = NSSize(width:350,height:42)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:canvas)
        NSColor(hex:0x192833).setFill()
        NSRect(x:0,y:0,width:350,height:42).fill()
        for (i,img) in images.enumerated() {
            img.draw(in:NSRect(x:7+i*50,y:12,width:36,height:18))
        }
        NSGraphicsContext.restoreGraphicsState()
        try save(canvas.cgImage!,"badges")
    }
}
