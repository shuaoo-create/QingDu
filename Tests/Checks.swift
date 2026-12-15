import AppKit
import Foundation
import Vision
import CoreGraphics

@main struct Checks {
    static func main() throws {
        var count = 0
        func expect(_ value: Bool, _ detail: String) {
            if !value { fatalError("未通过 \(detail)") }
            count += 1
        }
        let edge = [0,24,25,39,40,60,61,75,76,100].map { Band($0).rawValue }
        expect(edge == [0,0,1,1,2,2,3,3,4,4], "五档边界")
        func sample(_ lift: Double = 0, _ width: Double = 0.93,
                    _ gap: Double = 0.48, _ height: Double = 0.23,
                    open: Double = 0.035, pose: Double = 0.59) -> Features {
            Features(lift:lift,width:width,gap:gap,height:height,opening:open,pose:pose)
        }
        let natural = sample()
        let smile = sample(0.17,1.18)
        let brow = sample(0,0.93,0.29,0.12)
        let sad = sample(-0.13,0.92,0.29,0.12)
        let measure: (Features) -> Double = { Meter.estimate($0,relativeTo:natural).0 }
        expect(measure(natural) == 50, "自然表情")
        expect(measure(smile) == 100, "上限")
        expect(measure(sad) == 0, "下限")
        expect(measure(brow) >= 40, "单独皱眉不进入低分区")
        expect(measure(sample(0.008)) == 50, "抑制小变化")
        var m = Meter()
        for n in 0...24 { m.push(.valid(natural),now:Double(n)*0.2) }
        expect(m.reference == nil && m.reading == nil,"未完成校准不出分")
        m.push(.valid(natural),now:5)
        expect(m.reference == natural && m.reading?.score == 50, "完成校准")
        m.rate(9,now:5)
        expect(m.reading?.score == 90 && m.reading?.expression == 50,"自评与估计分离")
        m.rate(nil,now:5)
        expect(m.reading?.score == 50 && m.reading?.rating == nil,"撤销")
        m.rate(1,now:5)
        for n in 26...475 { m.push(.valid(natural),now:Double(n)*0.2) }
        expect(m.reading?.score == 30 && m.reading?.remaining == 90,"自评淡出")
        for n in 476...925 { m.push(.valid(natural),now:Double(n)*0.2) }
        expect(m.reading?.score == 50 && m.reading?.rating == nil,"自评过期")
        expect((m.trace.first?.time ?? 0) >= 125, "趋势只保留一分钟")
        for n in 926...950 { m.push(.valid(smile),now:Double(n)*0.2) }
        expect((m.reading?.score ?? 0) > 90, "持续上扬")
        m.push(.unavailable(.absent),now:190.2)
        expect(m.reading == nil, "无人立即清屏")
        m.push(.unavailable(.multiple),now:190.4)
        expect(m.reading == nil && m.issue == .multiple,"多人不打分")
        m.push(.valid(sample(open:0.6)),now:190.6)
        expect(m.issue == .talking && m.reading == nil, "过度张嘴")
        m.push(.valid(sample(pose:0.9)),now:191)
        expect(m.issue == .angle,"姿态变化")
        m.push(.valid(sample(.nan)),now:191.2)
        expect(m.issue == .occluded,"过滤非法输入")
        var unstable = Meter()
        for n in 0...27 {
            unstable.push(.valid(n % 2 == 0 ? smile : natural),now:Double(n)*0.2)
        }
        expect(unstable.reading == nil && unstable.issue == .restless, "不稳时暂缓校准")
        var gate = PresenceGate()
        gate.begin(0)
        gate.detect(1,now:0.2)
        expect(!gate.opened,"单帧不启动")
        gate.detect(1,now:0.4)
        expect(gate.opened && !gate.shouldClose(at:10),"看到人脸")
        gate.sample(.unavailable(.absent),now:11)
        expect(!gate.shouldClose(at:13.99) && gate.shouldClose(at:14),"3 秒后关相机")
        gate.standby(14)
        expect(!gate.opened && !gate.shouldProbe(at:24,inputAge:11), "待命不重复开相机")
        expect(!gate.shouldProbe(at:14.5,inputAge:0.1), "切换保护")
        expect(gate.shouldProbe(at:15,inputAge:0.2),"新输入唤醒")
        gate.begin(15)
        gate.detect(2,now:16)
        expect(!gate.opened && gate.shouldClose(at:18),"多人不启动")
        gate.begin(20)
        expect(gate.shouldClose(at:23),"空画面超时")
        let reader = FaceReader()
        func image(_ buffer: CGImage) -> Capture {
            reader.read(VNImageRequestHandler(cgImage:buffer,orientation:.up),width:buffer.width,height:buffer.height)
        }
        func bitmap(_ width:Int, _ height:Int) -> CGContext {
            CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        }
        if case .unavailable(.absent) = image(bitmap(640,480).makeImage()!) { count += 1 }
        else { fatalError("空画面处理失败") }
        if CommandLine.arguments.count > 1 {
            let url = URL(fileURLWithPath:CommandLine.arguments[1])
            let cg = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL,nil)!,0,nil)!
            if case .valid(let feat) = image(cg) { expect(feat.sane,"真实图像关键点") }
            else { fatalError("测试照片未能识别") }
            let pair = bitmap(cg.width*2,cg.height)
            for i in 0...1 { pair.draw(cg,in:CGRect(x:i*cg.width,y:0,width:cg.width,height:cg.height)) }
            if case .unavailable(.multiple) = image(pair.makeImage()!) { count += 1 }
            else { fatalError("多人处理失败") }
            let small = bitmap(320,400)
            small.draw(cg, in:CGRect(x:0,y:0,width:320,height:400))
            if case .unavailable(.small) = image(small.makeImage()!) { count += 1 }
            else { fatalError("远距离处理失败") }
        }
        print("PASS",count)
    }
}
