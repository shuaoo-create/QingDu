import AppKit
import SwiftUI

struct Panel: View {
    static let size = NSSize(width: 352, height: 494)
    @ObservedObject var model: Model
    @State private var help = false
    @State private var report = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { Color(nsColor: scheme == .dark ? Style.mint : Style.dark) }
    private var card: Color { Color.primary.opacity(0.048) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                AppMark()
                Text("晴度").font(Style.face(19, strong: true))
                Spacer()
                Circle().fill(model.phase == .active || model.phase == .looking ? Color.green : .secondary.opacity(0.6))
                    .frame(width: 7, height: 7)
                Text(model.phase.label).font(Style.face(13)).foregroundStyle(.secondary)
                Button { report.toggle(); help = false } label: {
                    Image(systemName:report ? "xmark.circle.fill" : "chart.bar.xaxis")
                        .font(.system(size:16,weight:.medium))
                        .foregroundStyle(model.reportError ? Color.orange : Color.primary)
                        .frame(width:23,height:25)
                }.buttonStyle(.plain).help(report ? "返回" : "24 小时情绪报告")
                Button { help.toggle(); report = false } label: {
                    Image(systemName: help ? "xmark.circle.fill" : "questionmark.circle")
                        .font(.system(size: 17, weight:.medium)).frame(width: 23, height: 25)
                }.buttonStyle(.plain).help(help ? "返回" : "读数与隐私说明")
            }.frame(height:30)
            Spacer().frame(height:15)
            if report { reportView }
            else if help { explanation }
            else {
                hero
                Spacer().frame(height:12)
                if model.phase == .active && !model.calibrating {
                    live
                } else {
                    instructions
                }
            }
            Spacer(minLength: 4)
            actions
            Spacer().frame(height:11)
            HStack {
                if let seconds = model.trialSeconds {
                    Label("实测还剩 \(seconds) 秒，到时关闭相机", systemImage: "timer")
                        .monospacedDigit()
                } else {
                    Label("本机记分，不保存影像", systemImage: "lock")
                }
                Spacer()
                Button("退出") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain).keyboardShortcut("q", modifiers: .command)
            }.font(Style.face(12)).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear { help = false; report = false }
    }

    private var hero: some View {
        let reading = model.reading
        let shade = reading.map { Band($0.score).fill } ?? Style.mint
        let tint = Color(nsColor: shade)
        let fg = Color(nsColor: Style.ink)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.80), tint.opacity(0.68)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .background(tint, in: RoundedRectangle(cornerRadius: 19,style:.continuous))
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 4) {
                    if let reading {
                        Text(reading.rating == nil ? "表情估计" : "自评与表情").font(Style.face(14, strong:true))
                        HStack(alignment: .lastTextBaseline, spacing: 7) {
                            Text("\(reading.score)").font(.system(size: 47, weight: .bold, design: .rounded)).monospacedDigit()
                            Text(model.title).font(Style.face(14, strong:true))
                        }.frame(height:52)
                        Text(reading.rating == nil ? reading.cue : "表情 \(reading.expression) 分 · 自评 \(reading.rating!)/9")
                            .font(Style.face(13))
                    } else {
                        Text(model.title).font(Style.face(19,strong:true)).lineLimit(2).minimumScaleFactor(0.79)
                        Text(model.detail).font(Style.face(13)).lineSpacing(3)
                            .lineLimit(3).fixedSize(horizontal:false,vertical:true)
                        if model.calibrating {
                            ZStack(alignment: .leading) {
                                Capsule().fill(fg.opacity(0.16))
                                Capsule().fill(fg).frame(width: 158 * model.meter.progress)
                            }.frame(width:158,height:5).padding(.top,8)
                        }
                    }
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle().fill(.white.opacity(0.42))
                    FaceMark(expression: Double((reading?.score ?? 50)-50) / 50, ink: fg, resting: reading == nil)
                }.frame(width:76, height:76)
            }.padding(.horizontal,16)
        }.frame(height:126).foregroundStyle(fg)
    }

    private func row(_ icon: String, _ name: String, _ detail: String) -> some View {
        HStack(spacing:12) {
            Image(systemName:icon).font(.system(size:17,weight:.medium)).foregroundStyle(accent)
                .frame(width:35,height:35).background(card,in:Circle())
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(Style.face(14,strong:true))
                Text(detail).font(Style.face(12.5)).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
        }
    }

    private var instructions: some View {
        VStack(alignment:.leading,spacing:14) {
            if model.trialSeconds != nil {
                row("viewfinder","面向屏幕，自然放松","校准时保持 5 秒，等菜单栏出现数字。")
                row("face.smiling","试着微笑几秒","看数字和底色是否跟着嘴角变化。")
                row("keyboard","试试离开再回来","离开镜头 4 秒，回来后滑动触控板。")
            } else {
                row("viewfinder","有一张脸时开始","检测到人脸后，先校准 5 秒。")
                row("moon.zzz","离开后自动关相机","连续 3 秒没有人脸，停止采集并清空实时显示。")
                row("keyboard","操作电脑时再检测","按键、移动鼠标或滑动触控板即可唤醒。")
            }
            Text("分数反映表情变化，实际感受以你为准。")
                .font(Style.face(12.5)).foregroundStyle(.secondary)
        }.padding(.top,7)
    }

    private var live: some View {
        let r = model.reading
        return VStack(alignment: .leading,spacing: 12) {
            VStack(spacing: 4) {
                HStack {
                    Text("最近 60 秒").font(Style.face(13,strong:true))
                    Spacer()
                    Text(r?.rating == nil ? "虚线为 50 分" : "自评影响剩余 \(r?.remaining ?? 0) 秒")
                        .font(Style.face(12)).foregroundStyle(.secondary)
                }
                Trend(points: model.meter.trace, now: ProcessInfo.processInfo.systemUptime,
                      ink: accent, valid: r != nil).frame(height:47)
            }.padding(.horizontal,12).padding(.vertical,9).background(card,in:RoundedRectangle(cornerRadius:12))
            VStack(spacing:7) {
                HStack {
                    Text("此刻感觉如何？").font(Style.face(14,strong:true))
                    Spacer()
                    if r?.rating != nil {
                        Button("撤销自评") { model.rate(nil) }.buttonStyle(.plain).foregroundStyle(accent)
                    } else {
                        Text("可选 · 影响 3 分钟").foregroundStyle(.secondary)
                    }
                }.font(Style.face(12))
                HStack(spacing:4) {
                    ForEach(1...9,id:\.self) { n in
                        Button { model.rate(n) } label: {
                            Text("\(n)").font(.system(size:14,weight:.semibold,design:.rounded))
                                .foregroundStyle(r?.rating == n ? Color(nsColor:Style.ink) : .primary)
                                .frame(maxWidth:.infinity,minHeight:29)
                                .background(r?.rating == n ? Color(nsColor:Style.mint) : card,
                                            in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(r == nil)
                         .accessibilityLabel("自评 \(n) 分，满分 9 分")
                    }
                }
                HStack { Text("很不愉快"); Spacer(); Text("中性"); Spacer(); Text("很愉快") }
                    .font(Style.face(12)).foregroundStyle(.secondary)
            }
        }
    }


    private var reportView: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("24 小时情绪报告").font(Style.face(19,strong:true))
            VStack(alignment:.leading,spacing:6) {
                Text(model.reportAt.isEmpty ? "报告设置" : "每天 " + model.reportAt + " · 东京时间")
                    .font(Style.face(16,strong:true))
                Text(model.reportMessage).font(Style.face(13)).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
                .background(card,in:RoundedRectangle(cornerRadius:12))
            Text("每秒最多保存一次有效读数。应用运行时每 5 分钟更新即时报告，离开与暂停期间不计分。")
                .lineSpacing(3)
            Text("逐秒分数保存在本机，通常保留 24 小时。报告写入所选文件夹，文件夹同步时报告也可能同步。")
                .lineSpacing(3)
            action("生成最近 24 小时报告",icon:"doc.badge.plus",primary:false) { model.exportReport?() }
            Button("选择报告文件夹…") { model.chooseFolder?() }.buttonStyle(.plain).foregroundStyle(accent)
        }.font(Style.face(13)).fixedSize(horizontal:false,vertical:true)
    }

    private var explanation: some View {
        VStack(alignment:.leading,spacing:11) {
            Text("怎么看这个分数").font(Style.face(18,strong:true))
            Text("50 分代表接近你的自然表情。嘴角上扬通常加分，嘴角下压或眉间收紧会减分。")
                .lineSpacing(2)
            HStack(spacing:3) {
                ForEach(Band.allCases, id:\.rawValue) { band in
                    VStack(spacing:6) {
                        Text(band.range).font(.system(size:11.5,weight:.bold,design:.rounded))
                            .foregroundStyle(Color(nsColor:Style.ink)).frame(maxWidth:.infinity,minHeight:25)
                            .background(Color(nsColor:band.fill),in: RoundedRectangle(cornerRadius:6))
                        Text(band.name).font(Style.face(12))
                    }
                }
            }.padding(.vertical,2)
            Divider()
            Text("自评优先").font(Style.face(14,strong:true))
            Text("选 1–9 分表达此刻的愉快程度。自评最初占 80%，在 3 分钟内减到零。可随时撤销。").lineSpacing(2)
            Text("边界与隐私").font(Style.face(14,strong:true))
            Text("仅供自我观察，无法确认真实心情或作诊断。只检测人脸，不辨认身份。待命只查询输入时间，不读取按键内容。暂停或离开会清空实时显示。已记录的分数用于生成日报。").lineSpacing(2)
        }.font(Style.face(13)).fixedSize(horizontal:false,vertical:true)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing:9) {
            if model.phase == .denied {
                action("打开相机设置",icon:"gear",primary:true) { model.privacySettings() }
                action("重试",icon:"arrow.clockwise",primary:false) { help = false; report = false; model.start() }
            } else if model.phase.busy {
                action("暂停检测",icon:"pause.fill",primary:true) { model.stop(); help = false; report = false }
                if model.phase == .active && !model.calibrating {
                    action("重新校准",icon:"viewfinder",primary:false) { help = false; report = false; model.reset() }
                } else if model.phase == .standby {
                    action("立即检测",icon:"viewfinder",primary:false) { help = false; model.probeNow() }
                }
            } else {
                action("开启自动检测",icon:"video.fill",primary:true) { help = false; report = false; model.start() }
            }
        }
    }

    private func action(_ text: String, icon: String, primary: Bool, block: @escaping () -> Void) -> some View {
        Button(action:block) {
            HStack(spacing:7) {
                Image(systemName:icon).font(.system(size:13,weight:.medium))
                Text(text).font(Style.face(14,strong:true))
            }.frame(maxWidth:.infinity,minHeight:38)
             .foregroundStyle(primary ? Color(nsColor:scheme == .dark ? Style.dark : .white) : Color.primary)
             .background(primary ? accent : card,in:RoundedRectangle(cornerRadius:11,style:.continuous))
             .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Trend: View {
    let points: [PointSample]
    let now: Double
    let ink: Color
    let valid: Bool
    var body: some View {
        Canvas { c,size in
            var baseline = Path()
            baseline.move(to: CGPoint(x:0,y:size.height/2))
            baseline.addLine(to: CGPoint(x:size.width,y:size.height/2))
            c.stroke(baseline,with:.color(.secondary.opacity(0.5)),style:StrokeStyle(lineWidth:1,dash:[4,4]))
            var p = Path()
            var last: PointSample?
            var end: CGPoint?
            for point in points where now - point.time <= 60 {
                let xy = CGPoint(x: 4 + (size.width-8) * clip(1-(now-point.time)/60),
                                 y: 4 + (size.height-8) * (1-Double(point.score)/100))
                if let last, last.segment == point.segment && point.time-last.time < 1.4 { p.addLine(to:xy) }
                else { p.move(to:xy) }
                last = point
                end = xy
            }
            c.stroke(p,with:.color(ink),style:StrokeStyle(lineWidth:2.1,lineCap:.round,lineJoin:.round))
            if valid, let end {
                c.fill(Path(ellipseIn:CGRect(x:end.x-3.5,y:end.y-3.5,width:7,height:7)),with:.color(ink))
            }
        }.accessibilityLabel("最近一分钟得分走势")
    }
}

#if OFFLINE_TEST
extension Panel {
    init(model: Model, showHelp: Bool, showReport: Bool = false) {
        self._report = State(initialValue:showReport)
        self.model = model
        self._help = State(initialValue: showHelp)
    }
}
#endif
