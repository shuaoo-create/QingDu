// Only this standalone test target substitutes the camera, authorization and event ages.
// The production Model, PresenceGate, Meter, watchdog and dispatch queues run unchanged.
import Foundation
import AppKit
import AVFoundation

enum AVCaptureDevice {
    static func authorizationStatus(for media: AVMediaType) -> AVAuthorizationStatus { .authorized }
    static func requestAccess(for media: AVMediaType, completionHandler: @escaping (Bool) -> Void) {
        fatalError("测试中不应申请权限")
    }
}

enum CGEventSource {
    static var activity = -100.0
    static func secondsSinceLastEventType(_ state: CGEventSourceStateID, eventType type: CGEventType) -> Double {
        ProcessInfo.processInfo.systemUptime - activity
    }
}

final class Camera {
    enum Event {
        case started
        case presence(Int, Double)
        case sample(Capture, Double)
        case fault(String)
    }
    static var first: ((Event) -> Void)?
    static var sessions = 0
    static var active = false
    static var present = true
    static var smile = false
    private var pulse: Timer?
    func start(_ sink: @escaping (Event) -> Void) {
        precondition(!Self.active, "重复启动")
        Self.sessions += 1
        Self.active = true
        if Self.first == nil { Self.first = sink }
        sink(.started)
        var tracking = false
        var hits = 0
        pulse = Timer.scheduledTimer(withTimeInterval: 0.175, repeats:true) { _ in
            let t = ProcessInfo.processInfo.systemUptime
            if !tracking {
                let single = Self.present
                hits = single ? hits + 1 : 0
                sink(.presence(single ? 1 : 0, t))
                tracking = hits >= 2
            } else if Self.present {
                let f = Features(lift: Self.smile ? 0.14 : 0,
                                width: Self.smile ? 1.15 : 0.90, gap:0.46, height:0.27,opening:0.02,pose:0.55)
                sink(.sample(.valid(f),t))
            } else {
                tracking = false
                hits = 0
                sink(.sample(.unavailable(.absent), t))
            }
        }
    }
    func stop(completion: (() -> Void)? = nil) {
        pulse?.invalidate()
        Self.active = false
        completion?()
    }
}

@main struct Flow {
    @MainActor static func main() {
        let model = Model()
        func wait(_ interval: Double) { RunLoop.main.run(until: Date().addingTimeInterval(interval)) }
        model.start()
        wait(6.4)
        precondition(model.reading?.score == 50 && Camera.sessions == 1 && Camera.active)
        print("1 已完成自然表情校准和初次显示")
        Camera.smile = true
        wait(2.5)
        precondition((model.reading?.score ?? 0) > 75)
        model.rate(3)
        precondition(model.reading?.rating == 3)
        print("2 表情和自评驱动读数")
        Camera.present = false
        wait(0.45)
        precondition(model.reading == nil && Camera.active)
        wait(3.2)
        precondition(model.phase == .standby && !Camera.active && model.meter.trace.isEmpty && model.meter.reference == nil)
        print("3 失去人脸立即清屏，随后关相机和清空状态")
        Camera.first?(.fault("来自旧会话的错误"))
        Camera.present = true
        Camera.smile = false
        wait(1.2)
        precondition(!Camera.active && Camera.sessions == 1 && model.phase == .standby)
        print("4 无新输入时不自行开机，不接收旧会话回调")
        CGEventSource.activity = ProcessInfo.processInfo.systemUptime
        wait(1.3)
        precondition(Camera.sessions == 2 && Camera.active && model.calibrating)
        wait(5.7)
        precondition(model.reading?.score == 50 && model.reading?.rating == nil)
        print("5 新输入唤醒，单人确认、重新校准和再次出分通过")
        model.suspend("lock")
        CGEventSource.activity = ProcessInfo.processInfo.systemUptime
        wait(1.25)
        precondition(!Camera.active && model.phase == .standby)
        model.wake("lock")
        wait(1.1)
        precondition(!Camera.active)
        model.stop()
        CGEventSource.activity = ProcessInfo.processInfo.systemUptime
        wait(1)
        precondition(model.phase == .off && Camera.sessions == 2 && !Camera.active)
        print("6 锁屏和手动暂停后不响应旧输入")
    }
}
