import Foundation
import SQLite3

enum DiaryError: Error {
    case database(Int32), missingFolder, access, format, conflict, invalidValue
}

enum ReportClock {
    static let day = 86_400
    static var now: Int { Int(Date().timeIntervalSince1970) }
    static func string(_ seconds: Int, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.timeZone = TimeZone(identifier:"Asia/Tokyo")
        f.dateFormat = format
        return f.string(from: Date(timeIntervalSince1970:Double(seconds)))
    }
}

struct DaySummary: Encodable {
    let start: Int
    let end: Int
    let first: Int
    let generated: Int
    let archive: Bool
    let example: Bool
    var counts = [Int](repeating:0,count:101)
    var bands = [Int](repeating:0,count:5)
    var covered = 0
    var total = 0
    var expression = 0
    var influenced = 0
    var ratedCount = 0
    var ratedSum = 0
    var hours = [[Int]](repeating:[0,0,0,0,0,0,0,0],count:24)
    // Each cell holds count and sum. No individual timestamps, coordinates or photos are exported.
    var minutes = [[Int]](repeating:[0,0],count:1440)

    mutating func add(_ t: Int, _ q: Int, _ e: Int, _ mixed: Int) {
        guard start <= t && t < end && (0...100).contains(q) && (0...100).contains(e) else { return }
        let h = (t - start) / 3600, m = (t - start) / 60
        let b = Band(q).rawValue
        covered += 1
        total += q
        expression += e
        influenced += mixed
        counts[q] += 1
        bands[b] += 1
        hours[h][0] += 1
        hours[h][1] += q
        hours[h][2] += e
        hours[h][3+b] += 1
        minutes[m][0] += 1
        minutes[m][1] += q
    }
}

final class Diary {
    private var db: OpaquePointer?
    private let directory: URL
    private var insert: OpaquePointer?
    private let template: URL
    private let fm = FileManager.default

    init(directory: URL, template: URL) throws {
        self.directory = directory
        self.template = template
        try fm.createDirectory(at:directory, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        let file = directory.appendingPathComponent("readings.sqlite3")
        guard sqlite3_open_v2(file.path,&db,SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            db = nil
            throw DiaryError.database(SQLITE_CANTOPEN)
        }
        sqlite3_busy_timeout(db,6000)
        try exec("""
          PRAGMA journal_mode=WAL;
          PRAGMA synchronous=NORMAL;
          PRAGMA secure_delete=ON;
          CREATE TABLE IF NOT EXISTS samples (
            t INTEGER PRIMARY KEY,
            q INTEGER NOT NULL CHECK(q BETWEEN 0 AND 100),
            e INTEGER NOT NULL CHECK(e BETWEEN 0 AND 100),
            mixed INTEGER NOT NULL CHECK(mixed IN (0,1)));
          CREATE TABLE IF NOT EXISTS ratings (
            t INTEGER PRIMARY KEY, rating INTEGER NOT NULL CHECK(rating BETWEEN 1 AND 9));
          CREATE TABLE IF NOT EXISTS clock (
            id INTEGER PRIMARY KEY CHECK(id=1), first INTEGER NOT NULL, due INTEGER NOT NULL);
        """)
        try fm.setAttributes([.posixPermissions:0o600], ofItemAtPath:file.path)
        guard sqlite3_prepare_v2(db,"INSERT OR IGNORE INTO samples(t,q,e,mixed) VALUES(?,?,?,?)",-1,&insert,nil) == SQLITE_OK
        else { throw DiaryError.database(sqlite3_errcode(db)) }
    }
    deinit { sqlite3_finalize(insert); sqlite3_close_v2(db) }

    private func exec(_ sql: String) throws {
        let r = sqlite3_exec(db,sql,nil,nil,nil)
        if r != SQLITE_OK { throw DiaryError.database(r) }
    }
    private func query(_ sql: String, _ callback:(OpaquePointer)->Void) throws {
        var stmt: OpaquePointer?
        let result = sqlite3_prepare_v2(db,sql,-1,&stmt,nil)
        guard result == SQLITE_OK, let stmt else { throw DiaryError.database(result) }
        defer { sqlite3_finalize(stmt) }
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw DiaryError.database(step) }
            callback(stmt)
        }
    }
    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try exec("COMMIT")
            return value
        } catch { try? exec("ROLLBACK"); throw error }
    }
    func begin(at now: Int) throws {
        let next = (now / 60)*60 + ReportClock.day
        try exec("INSERT OR IGNORE INTO clock VALUES(1,\(now),\(next))")
    }
    func clock() throws -> (first:Int, due:Int) {
        var state: (Int,Int)?
        try query("SELECT first,due FROM clock WHERE id=1") {
            state = (Int(sqlite3_column_int64($0,0)),Int(sqlite3_column_int64($0,1)))
        }
        guard let state else { throw DiaryError.format }
        return state
    }
    func write(time: Int, score: Int, expression: Int, mixed: Bool) throws {
        guard (0...100).contains(score), (0...100).contains(expression) else { throw DiaryError.invalidValue }
        sqlite3_reset(insert)
        for (i,n) in [time,score,expression,mixed ? 1:0].enumerated() {
            sqlite3_bind_int64(insert,Int32(i+1),Int64(n))
        }
        let r = sqlite3_step(insert)
        sqlite3_reset(insert)
        guard r == SQLITE_DONE else { throw DiaryError.database(r) }
    }
    func rate(time: Int, value: Int?) throws {
        try transaction {
            if let value {
                guard (1...9).contains(value) else { throw DiaryError.invalidValue }
                try exec("INSERT OR REPLACE INTO ratings VALUES(\(time),\(value))")
            } else {
                try exec("DELETE FROM ratings WHERE t=\(time)")
            }
        }
    }
    func summary(ending end: Int, now: Int, archive: Bool, example: Bool = false) throws -> DaySummary {
        let start = end - ReportClock.day
        var day = DaySummary(start:start,end:end,first:try clock().first,generated:now,archive:archive,example:example)
        try query("SELECT t,q,e,mixed FROM samples WHERE t>=\(start) AND t<\(end) ORDER BY t") { s in
            day.add(Int(sqlite3_column_int64(s,0)), Int(sqlite3_column_int(s,1)),
                    Int(sqlite3_column_int(s,2)), Int(sqlite3_column_int(s,3)))
        }
        try query("SELECT COUNT(*),COALESCE(SUM(rating),0) FROM ratings WHERE t>=\(start) AND t<\(end)") {
            day.ratedCount = Int(sqlite3_column_int64($0,0))
            day.ratedSum = Int(sqlite3_column_int64($0,1))
        }
        return day
    }

    @discardableResult
    func render(_ day: DaySummary, in folder: URL) throws -> URL {
        let label = ReportClock.string(day.end,"yyyy-MM-dd_HHmm")
        let name = day.archive ? "情绪报告_\(label).html" : "最近24小时.html"
        let file = folder.appendingPathComponent(name)
        let mark = "<!-- QingDu/1 \(day.archive ? String(day.end) : "rolling") -->"
        if fm.fileExists(atPath:file.path) {
            guard (try? file.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) != true,
                  let old = try? String(contentsOf:file,encoding:.utf8), old.hasPrefix(mark) else {
                throw DiaryError.conflict
            }
            if day.archive && old.hasSuffix("</html>\n") { return file }
        }
        let content = try String(contentsOf:template,encoding:.utf8)
        guard content.contains("@@REPORT_DATA@@") else { throw DiaryError.format }
        let json = String(decoding:try JSONEncoder().encode(day),as:UTF8.self)
        let page = mark + "\n" + content.replacingOccurrences(of:"@@REPORT_DATA@@",with:json)
        try Data(page.utf8).write(to:file,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600], ofItemAtPath:file.path)
        return file
    }

    // Serializes a scheduled launch and the menu process. The checkpoint advances only after a file exists.
    @discardableResult
    func catchUp(now: Int, folder: URL) throws -> Int {
        var count = 0
        while try clock().due <= now {
            let written = try transaction { () -> Bool in
                let due = try clock().due
                guard due <= now else { return false }
                let day = try summary(ending:due,now:now,archive:true)
                try render(day,in:folder)
                try exec("UPDATE clock SET due=due+\(ReportClock.day) WHERE id=1")
                return true
            }
            if !written { break }
            count += 1
        }
        try prune(now:now)
        return count
    }

    func prune(now: Int) throws {
        let boundary = min(now - ReportClock.day, try clock().due - ReportClock.day)
        try transaction {
            try exec("DELETE FROM samples WHERE t<\(boundary); DELETE FROM ratings WHERE t<\(boundary);")
        }
    }
}
