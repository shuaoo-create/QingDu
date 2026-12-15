import Foundation

func clip(_ value: Double, _ low: Double = 0, _ high: Double = 1) -> Double {
    min(high, max(low, value))
}

enum Band: Int, CaseIterable {
    case lower, low, baseline, high, higher

    init(_ value: Int) {
        switch value {
        case ..<25: self = .lower
        case 25..<40: self = .low
        case 40...60: self = .baseline
        case 61...75: self = .high
        default: self = .higher
        }
    }
    var range: String { ["0–24", "25–39", "40–60", "61–75", "76–100"][rawValue] }
    var name: String { ["明显偏低", "略低", "接近中间", "略高", "明显偏高"][rawValue] }
    var sample: Int { [18, 32, 50, 68, 86][rawValue] }
}

enum Issue: String, Equatable {
    case absent = "没看到人脸"
    case multiple = "画面中有多人"
    case small = "请靠近一些"
    case angle = "请正对屏幕"
    case light = "请调整光线"
    case occluded = "请露出眉眼和嘴角"
    case talking = "请等嘴部动作放缓"
    case restless = "请放松面部，保持自然"
    case waiting = "等待新画面"
    case failed = "暂时无法分析"
}

struct Features: Equatable {
    let lift: Double        // lip corner rise relative to lip center
    let width: Double       // corner separation
    let gap: Double         // inner brow separation
    let height: Double      // inner brow height above eye line
    let opening: Double     // inner lip separation
    let pose: Double        // eye line to nose, for relative pitch gating

    var vector: [Double] { [lift, width, gap, height, opening, pose] }
    var sane: Bool {
        vector.allSatisfy(\.isFinite) && abs(lift) < 0.46 && (0.38...1.95).contains(width)
        && (0.04...1.25).contains(gap) && (-0.04...0.8).contains(height)
        && (0...0.88).contains(opening) && (0.22...1.26).contains(pose)
    }
    static func median(_ values: [Features]) -> Features {
        let rows = values.map(\.vector)
        let m = (0..<6).map { i in rows.map { $0[i] }.sorted()[rows.count / 2] }
        return Self(lift: m[0], width: m[1], gap: m[2], height: m[3], opening: m[4], pose: m[5])
    }
}

enum Capture {
    case valid(Features), unavailable(Issue)
}

struct PointSample {
    let time: Double
    let score: Int
    let segment: Int
}

struct Reading: Equatable {
    let score: Int
    let expression: Int
    let rating: Int?
    let remaining: Int
    let cue: String
}

struct Meter {
    static let calibrationTime = 5.0
    static let reportTime = 180.0
    private(set) var reference: Features?
    private var warmup: [(Double, Features)] = []
    private var recent: [(Double, Features)] = []
    private var filtered: Double?
    private var lastValid: Double?
    private var lastFrame: Double?
    private var checkIn: (time: Double, value: Int)?
    private var segment = 0
    private var cue = ""
    private(set) var issue: Issue?
    private(set) var progress = 0.0
    private(set) var reading: Reading?
    private(set) var trace: [PointSample] = []

    mutating func rate(_ value: Int?, now: Double) {
        if let value {
            guard reading != nil, (1...9).contains(value) else { return }
            checkIn = (now, value)
        } else {
            checkIn = nil
        }
        if reading != nil {
            segment += 1
            publish(now)
        }
    }

    mutating func push(_ frame: Capture, now: Double) {
        guard now.isFinite, now >= (lastFrame ?? now) else { return }
        if let lastFrame, now - lastFrame > 1.1 { drop(.waiting, now) }
        lastFrame = now
        trace.removeAll { now - $0.time > 60 }
        if let checkIn, now - checkIn.time >= Self.reportTime { self.checkIn = nil }
        switch frame {
        case .unavailable(let why): drop(why, now)
        case .valid(let face):
            guard face.sane else { drop(.occluded, now); return }
            guard face.opening < 0.50, !(face.opening > 0.32 && face.width < 1.16) else {
                drop(.talking, now)
                return
            }
            issue = nil
            if reference == nil {
                guard face.opening < 0.145 else { drop(.restless, now); return }
                warmup.append((now, face))
                while warmup.count > 2 && now - warmup[1].0 >= Self.calibrationTime { warmup.removeFirst() }
                let elapsed = now - warmup[0].0
                progress = min(clip(elapsed / Self.calibrationTime), Double(warmup.count) / 18)
                guard progress >= 1 else { return }
                let frames = warmup.map { $0.1 }
                let median = Features.median(frames)
                let steady = frames.filter {
                    abs($0.lift - median.lift) < 0.035 && abs($0.width - median.width) < 0.10
                    && abs($0.pose - median.pose) < 0.09 && abs($0.gap - median.gap) < 0.09
                }
                guard steady.count * 4 >= frames.count * 3 else {
                    issue = .restless
                    progress = 0.8
                    return
                }
                reference = Features.median(steady)
                warmup.removeAll()
                recent = [(now, face)]
                filtered = 50
                cue = "已记住自然表情"
                lastValid = now
                publish(now)
                return
            }
            guard let base = reference else { return }
            guard abs(face.pose - base.pose) < 0.16 else { drop(.angle, now); return }
            recent.append((now, face))
            recent.removeAll { now - $0.0 > 1.0 }
            let op = recent.map { $0.1.opening }
            let motion = zip(op, op.dropFirst()).reduce(0.0) { $0 + abs($1.0 - $1.1) }
            if op.count >= 4 && motion - abs(op.last! - op.first!) > 0.27 {
                drop(.talking, now, retainMotion: true)
                return
            }
            guard recent.count >= 3 else { return }
            let f = Features.median(recent.suffix(3).map { $0.1 })
            let (value, hint) = Self.estimate(f, relativeTo: base)
            let dt = now - (lastValid ?? now)
            let alpha = 1 - exp(-clip(dt, 0, 1) / 1.15)
            if let prior = filtered, dt <= 1.1 {
                filtered = prior + alpha * (value - prior)
            } else {
                filtered = value
            }
            cue = hint
            lastValid = now
            publish(now)
        }
    }

    // Engineering defaults for relative movement. No clinical thresholds or action-unit classifier.
    static func estimate(_ f: Features, relativeTo base: Features) -> (Double, String) {
        let d = f.lift - base.lift
        let lift = d >= 0 ? max(0, d - 0.010) / 0.135 : min(0, d + 0.010) / 0.095
        let widen = clip((f.width - base.width - 0.025) / 0.18)
        let brow = sqrt(clip((base.gap - f.gap - 0.014) / 0.08)
                        * clip((base.height - f.height - 0.012) / 0.08))
        let mouth = lift * (lift >= 0 ? (0.84 + 0.16 * widen) : 0.85)
        let delta = mouth - 0.20 * brow * (1 - clip(lift))
        let hint: String
        if lift > 0.20 { hint = "嘴角比平时上扬" }
        else if lift < -0.20 { hint = brow > 0.35 ? "嘴角下压，眉间收紧" : "嘴角比平时下压" }
        else if brow > 0.35 { hint = "眉间略收紧" }
        else { hint = "接近自然表情" }
        return (clip(50 + 50 * delta, 0, 100), hint)
    }

    private mutating func drop(_ why: Issue, _ now: Double, retainMotion: Bool = false) {
        if reading != nil { segment += 1 }
        issue = why
        reading = nil
        if !retainMotion { recent.removeAll() }
        if reference == nil {
            if why == .multiple || now - (warmup.last?.0 ?? now) > 0.75 {
                warmup.removeAll()
                progress = 0
            }
        }
        if why == .multiple || now - (lastValid ?? now) > 1.1 {
            filtered = nil
            lastValid = nil
        }
    }

    private mutating func publish(_ now: Double) {
        guard let filtered else { return }
        var value = filtered
        var remaining = 0
        if let report = checkIn {
            let span = max(0, Self.reportTime - (now - report.time))
            remaining = Int(ceil(span))
            let weight = 0.8 * span / Self.reportTime
            value += weight * (Double(report.value - 1) * 12.5 - filtered)
        }
        let score = Int(clip(value.rounded(), 0, 100))
        reading = Reading(score: score, expression: Int(filtered.rounded()), rating: checkIn?.value,
                          remaining: remaining, cue: cue)
        if trace.last?.segment != segment || now - (trace.last?.time ?? now) >= 0.45 {
            trace.append(PointSample(time: now, score: score, segment: segment))
        }
    }
}
