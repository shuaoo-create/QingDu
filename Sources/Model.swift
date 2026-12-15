import AppKit
import AVFoundation
import SwiftUI

enum Phase: Equatable {
    case off, standby, asking, starting, looking, active, denied, problem(String)
    var busy: Bool { self == .asking || self == .starting || self == .looking || self == .active || self == .standby }
    var label: String {
        switch self {
        case .off: return "相机已关"
        case .standby: return "待命 · 相机已关"
        case .looking: return "检测人脸"
        case .asking: return "等待授权"
        case .starting: return "相机启动中"
        case .active: return "内置相机"
        case .denied: return "未获授权"
        case .problem: return "连接中断"
        }
    }
}

/// Only the explicit one-shot commissioning run emits operational milestones.
/// Neither frames, face geometry nor actual scores are emitted.
final class Trial {
    var enabled: Bool
    private var seen = Set<String>()
    private var initialBand: Band?
    private var firstValue: Int?
    func end() {
        firstValue = nil
        initialBand = nil
        enabled = false
    }
    func interrupt() {
        firstValue = nil
        initialBand = nil
    }
    init(enabled: Bool) { self.enabled = enabled }
    func log(_ event: String) {
        guard enabled, seen.insert(event).inserted else { return }
        FileHandle.standardOutput.write(Data(("CHECK " + event + "\n").utf8))
    }
    func rendered(_ value: Int) {
        guard enabled else { return }
        log("menu-score-rendered")
        if seen.contains("activity-triggered-probe") { log("score-after-return") }
        if let firstValue, let initialBand {
            if abs(value - firstValue) >= 5 { log("menu-score-responded") }
            if Band(value) != initialBand { log("menu-color-changed") }
        } else {
            initialBand = Band(value)
            firstValue = value
        }
    }
}

@MainActor
final class Model: ObservableObject {
    @Published private(set) var phase: Phase = .off
    @Published private(set) var meter = Meter()
    @Published private(set) var notice = ""
    @Published private(set) var trialSeconds: Int?
    var redraw: (() -> Void)?
    var onSample: ((Reading) -> Void)?
    var onRating: ((Int?) -> Void)?
    var exportReport: (() -> Void)?
    var chooseFolder: (() -> Void)?
    @Published var reportMessage = "本机保存最近 24 小时的有效读数"
    @Published var reportAt = ""
    @Published var reportError = false
    let trial: Trial
    private let camera = Camera()
    private var serial = 0
    private var timer: Timer?
    private var gate = PresenceGate()
    private var suspended = Set<String>()
    private var trialEnd: Double?
    private var startTime: Double?
    private var lastFrame: Double?
    private var errorStart: Double?
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(check: Bool = false) { trial = Trial(enabled: check) }

    var reading: Reading? { meter.reading }
    var calibrating: Bool { phase == .active && meter.reference == nil }
    var title: String {
        switch phase {
        case .standby: return suspended.isEmpty ? "等待你回来" : "已自动暂停"
        case .looking: return gate.multiple ? "画面中有多人" : "正在检测人脸"
        case .off: return notice.isEmpty ? "准备开始" : notice
        case .asking: return "请允许相机访问"
        case .starting: return "正在连接内置相机"
        case .denied: return "需要相机权限"
        case .problem(let text): return text
        case .active:
            if let issue = meter.issue { return issue.rawValue }
            if calibrating { return "请保持自然表情" }
            if let reading { return Band(reading.score).name }
            return "正在读取表情"
        }
    }
    var detail: String {
        switch phase {
        case .standby: return "操作键盘或触控板后检测人脸。\n看到你后再开始评分。"
        case .looking: return "只在画面里有一张脸时启动。\n请面向屏幕，放松眉眼和嘴角。"
        case .off: return "正对屏幕，放松眉眼和嘴角。\n前 5 秒会记下你的自然表情。"
        case .asking: return "在 macOS 的提示框中点「允许」。\n只使用这台 Mac 的内置相机。"
        case .starting: return "稍后请保持自然表情 5 秒。"
        case .denied: return "在相机设置中允许晴度访问，\n然后点「重试」或重开应用。"
        case .problem: return "已停止采集。请确认相机可用后重试。"
        case .active:
            if let issue = meter.issue {
                switch issue {
                case .multiple: return "请只让自己留在画面里。"
                case .light: return "避开逆光，让面部光线均匀。"
                case .absent: return "离开 3 秒后会自动关相机。"
                case .talking, .restless: return "嘴唇自然合拢，暂时别说话。"
                case .angle, .small, .occluded: return "看向屏幕，尽量让整张脸入镜。"
                case .waiting, .failed: return "画面恢复后会继续。"
                }
            }
            if calibrating { return "放松眉眼，先别说话。" }
            return reading?.cue ?? "请稍等片刻。"
        }
    }
    var badge: String {
        if let reading { return String(reading.score) }
        switch phase {
        case .off: return "Ⅱ"
        case .standby: return "—"
        case .looking: return "···"
        case .asking, .starting: return "···"
        case .denied, .problem: return "!"
        case .active:
            if calibrating && meter.issue == nil {
                return String(max(1, Int(ceil((1 - meter.progress) * Meter.calibrationTime)))) + "s"
            }
            return "—"
        }
    }
    var tooltip: String {
        if let reading {
            return "晴度  \(reading.score) / 100  ·  \(reading.rating == nil ? "表情估计" : "自评与表情")  ·  \(reading.cue)"
        }
        return "晴度  ·  " + title
    }

    func start() {
        guard !phase.busy, suspended.isEmpty else { return }
        serial += 1
        let token = serial
        notice = ""
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: engage(token)
        case .notDetermined:
            phase = .asking
            redraw?()
            trial.log("permission-requested")
            NSApp.activate(ignoringOtherApps: true)
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.serial == token else { return }
                    if allowed { self.engage(token) }
                    else { self.denied() }
                }
            }
        default: denied()
        }
    }

    private func denied() {
        trial.log("permission-denied")
        phase = .denied
        redraw?()
    }

    func privacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    private func engage(_ token: Int) {
        trial.log("permission-granted")
        phase = .starting
        meter = Meter()
        startTime = now
        lastFrame = nil
        errorStart = nil
        if trial.enabled && trialEnd == nil {
            trialEnd = now + 60
            trialSeconds = 60
        }
        redraw?()
        camera.start { [weak self] event in
            DispatchQueue.main.async {
                guard let self, self.serial == token else { return }
                switch event {
                case .started:
                    self.trial.log("built-in-session-running")
                    self.phase = .looking
                    self.startTime = self.now
                    self.gate.begin(self.now)
                case .presence(let count, let timestamp):
                    self.trial.log("frame-received")
                    guard self.now - timestamp < 1.3 else { return }
                    self.lastFrame = self.now
                    self.gate.detect(count, now: timestamp)
                    if self.gate.opened {
                        self.phase = .active
                        self.trial.log("face-gate-opened")
                        if count != 1 { self.meter.push(.unavailable(count == 0 ? .absent : .multiple), now: timestamp) }
                    } else {
                        self.objectWillChange.send()
                    }
                    if self.gate.shouldClose(at: timestamp) { self.standby(); return }
                case .sample(let capture, let timestamp):
                    self.trial.log("frame-received")
                    guard self.now - timestamp < 1.3 else { return }
                    self.lastFrame = self.now
                    if case .unavailable(.failed) = capture {
                        self.errorStart = self.errorStart ?? timestamp
                        if timestamp - (self.errorStart ?? timestamp) > 4 {
                            self.stop(failure: "无法分析画面，请重试")
                            return
                        }
                    } else { self.errorStart = nil }
                    self.gate.sample(capture, now: timestamp)
                    guard self.gate.opened else { return }
                    self.phase = .active
                    self.meter.push(capture, now: timestamp)
                    if !self.trial.enabled, case .valid = capture, let r = self.reading {
                        self.onSample?(r)
                    }
                    if self.gate.shouldClose(at: timestamp) { self.standby(); return }
                    if self.trial.enabled {
                        if let issue = self.meter.issue {
                            self.trial.log("hint-" + issue.rawValue)
                        } else if self.meter.reference == nil {
                            self.trial.log("calibration-start")
                            if self.meter.progress >= 0.50 { self.trial.log("calibration-halfway") }
                        } else { self.trial.log("calibrated") }
                    }
                case .fault(let message):
                    self.stop(failure: message)
                    return
                }
                self.redraw?()
            }
        }
        timer?.invalidate()
        let pulse = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.heartbeat() }
        }
        timer = pulse
        RunLoop.main.add(pulse, forMode: .common)
    }

    func suspend(_ reason: String) {
        suspended.insert(reason)
        if phase == .asking { stop(message: "已暂停") }
        else if phase.busy { standby() }
    }

    func wake(_ reason: String) {
        suspended.remove(reason)
        if phase == .standby && suspended.isEmpty { gate.standby(now) }
    }

    private func standby() {
        serial += 1
        let token = serial
        startTime = nil
        lastFrame = nil
        meter = Meter()
        trial.interrupt()
        gate.standby(now)
        phase = .standby
        redraw?()
        camera.stop { [weak self] in
            guard let self, self.serial == token else { return }
            self.trial.log("standby-camera-released")
        }
    }

    private func heartbeat() {
        guard phase.busy else { return }
        let t = now
        if let end = trialEnd {
            let remaining = Int(ceil(end - t))
            if remaining <= 0 {
                trial.log("trial-finished")
                stop(message: "实测结束，相机已关")
                return
            } else if trialSeconds != remaining { trialSeconds = remaining }
        }
        guard suspended.isEmpty else { return }
        if phase == .standby {
            if gate.shouldProbe(at: t, inputAge: PresenceGate.inputAge()) {
                trial.log("activity-triggered-probe")
                guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                    stop()
                    denied()
                    return
                }
                serial += 1
                engage(serial)
            }
            return
        }
        guard let startTime else { return }
        let lag = t - (lastFrame ?? startTime)
        if lag > 12 {
            stop(failure: "相机没有返回画面")
            return
        }
        if (phase == .looking || phase == .active) && lastFrame != nil && gate.shouldClose(at: t) {
            standby()
            return
        }
        if phase == .active && lag > 1.4 {
            meter.push(.unavailable(.waiting), now: t)
            redraw?()
        }
    }

    func probeNow() {
        guard phase == .standby, suspended.isEmpty else { return }
        serial += 1
        engage(serial)
    }

    func rate(_ value: Int?) {
        guard reading != nil else { return }
        meter.rate(value, now: now)
        if !trial.enabled { onRating?(value) }
        redraw?()
    }
    func reset() {
        guard phase == .active else { return }
        meter = Meter()
        redraw?()
    }
    func stop(message: String = "已暂停", failure: String? = nil) {
        serial += 1
        timer?.invalidate()
        timer = nil
        let wasChecking = trial.enabled
        camera.stop {
            if wasChecking { FileHandle.standardOutput.write(Data("CHECK camera-released\n".utf8)) }
        }
        trialEnd = nil
        startTime = nil
        trialSeconds = nil
        meter = Meter()
        notice = message
        if let failure {
            phase = .problem(failure)
            trial.log("camera-or-analysis-error")
        } else {
            phase = .off
            trial.log("stop-requested")
        }
        trial.end()
        redraw?()
    }
}

#if OFFLINE_TEST
extension Model {
    func preview(_ phase: Phase, _ mock: Meter = Meter(), checking: Bool = false) {
        self.phase = phase
        self.meter = mock
        self.trialSeconds = checking ? 42 : nil
    }
}
#endif
