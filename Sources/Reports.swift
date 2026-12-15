import AppKit
import Foundation

/// The menu UI and the headless LaunchAgent use the same sandbox, executable, and diary.
final class Reports {
    static var base: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("QingDu", isDirectory:true)
    }
    static var bookmarkFile: URL { base.appendingPathComponent("reports.bookmark") }
    static let shared = Reports()
    private let queue = DispatchQueue(label:"local.qingdu.diary",qos:.utility)
    private var db: Diary?
    private var lastStored = -1
    private var pendingRating: Int?
    private var previousError = false
    var status: ((String, String, Bool) -> Void)?

    private func journal() throws -> Diary {
        if let db { return db }
        guard let html = Bundle.main.url(forResource:"Daily",withExtension:"html") else { throw DiaryError.format }
        let opened = try Diary(directory:Self.base, template:html)
        try opened.begin(at:ReportClock.now)
        db = opened
        return opened
    }

    static func authorize(_ url: URL) throws {
        guard url.isFileURL, (try url.resourceValues(forKeys:[.isDirectoryKey])).isDirectory == true else {
            throw DiaryError.missingFolder
        }
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let data = try url.bookmarkData(options:.withSecurityScope,includingResourceValuesForKeys:nil,relativeTo:nil)
        try data.write(to:bookmarkFile,options:.atomic)
    }
    static func inFolder<T>(_ body:(URL) throws -> T) throws -> T {
        guard FileManager.default.fileExists(atPath:bookmarkFile.path) else { throw DiaryError.missingFolder }
        let data = try Data(contentsOf:bookmarkFile)
        var stale = false
        let url = try URL(resolvingBookmarkData:data, options:[.withSecurityScope,.withoutUI],
                          relativeTo:nil,bookmarkDataIsStale:&stale)
        guard url.startAccessingSecurityScopedResource() else { throw DiaryError.access }
        defer { url.stopAccessingSecurityScopedResource() }
        guard (try url.resourceValues(forKeys:[.isDirectoryKey])).isDirectory == true else { throw DiaryError.missingFolder }
        if stale { try authorize(url) }
        return try body(url)
    }

    private func inform(_ text: String, _ next: Int = 0, _ error: Bool = false) {
        let at = next > 0 ? ReportClock.string(next,"HH:mm") : ""
        DispatchQueue.main.async { [weak self] in self?.status?(text,at,error) }
    }

    // Called only for a fresh valid estimate. A duplicate second cannot overweight a fast camera.
    func sample(_ reading: Reading) {
        let t = ReportClock.now
        guard t != lastStored else { return }
        lastStored = t
        queue.async {
            do {
                let db = try self.journal()
                try db.write(time:t,score:reading.score,expression:reading.expression,mixed:reading.rating != nil)
                if reading.rating == nil { self.pendingRating = nil }
                if self.previousError { self.previousError = false; self.refresh() }
            } catch {
                self.previousError = true
                self.inform("未能保存读数，请检查可用空间",0,true)
            }
        }
    }
    func rate(_ rating: Int?) {
        let t = ReportClock.now
        queue.async {
            do {
                if let rating {
                    try self.journal().rate(time:t,value:rating)
                    self.pendingRating = t
                } else if let previous = self.pendingRating {
                    try self.journal().rate(time:previous,value:nil)
                    self.pendingRating = nil
                }
            } catch { self.inform("自评记录写入失败",0,true) }
        }
    }

    func refresh(snapshot: Bool = false, reveal: Bool = false) {
        queue.async {
            do {
                let db = try self.journal()
                let now = ReportClock.now
                try Self.inFolder { folder in
                    let number = try db.catchUp(now:now,folder:folder)
                    let next = try db.clock().due
                    var file: URL?
                    if snapshot || number > 0 {
                        let summary = try db.summary(ending:now,now:now,archive:false)
                        file = try db.render(summary,in:folder)
                    }
                    let msg = file != nil ? "即时报告已更新 · " + ReportClock.string(now,"HH:mm") : "有效读数每秒记录一次"
                    self.inform(msg,next)
                    if reveal {
                        let selection = file ?? folder
                        DispatchQueue.main.async {
                            NSWorkspace.shared.activateFileViewerSelecting([selection])
                        }
                    }
                }
            } catch DiaryError.conflict {
                self.inform("目录中有同名文件，未覆盖",0,true)
            } catch {
                self.inform("请重新选择报告文件夹",0,true)
            }
        }
    }

    func flush() { queue.sync {} }

    /// Runs before NSApplication is created. Never requests or activates a camera.
    func command(_ command: String) -> Int32 {
        do {
            let diary = try journal()
            let now = ReportClock.now
            if command == "--schedule" {
                let state = try diary.clock()
                print(ReportClock.string(state.due,"HH mm"))
                return 0
            }
            try Self.inFolder { folder in
                let n = try diary.catchUp(now:now,folder:folder)
                if n > 0 || command == "--snapshot" {
                    let summary = try diary.summary(ending:now,now:now,archive:false)
                    try diary.render(summary,in:folder)
                    print("valid_seconds=\(summary.covered)")
                }
                let next = try diary.clock().due
                print("archived=\(n) next=\(ReportClock.string(next,"yyyy-MM-dd HH:mm")) JST")
            }
            return 0
        } catch {
            let ns = error as NSError
            print("Report operation failed (\(ns.domain) \(ns.code)).")
            return 1
        }
    }
}
