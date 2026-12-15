import Foundation

@main struct DiaryChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let html = URL(fileURLWithPath:CommandLine.arguments[2])
        let folder = root.appendingPathComponent("simulations",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        var checks = 0
        func expect(_ result:Bool, _ what:String) {
            precondition(result,what)
            checks += 1
        }
        let d = ReportClock.day, t = 1797300000
        let db = try Diary(directory:root.appendingPathComponent("mock"),template:html)
        try db.begin(at:t)
        let end = t + d
        expect(try db.clock().due == end,"schedule")
        try db.begin(at:t+99)
        expect(try db.clock().due == end,"persisted schedule")
        let empty = try db.summary(ending:end,now:end,archive:false,example:true)
        expect(empty.covered == 0 && empty.bands.reduce(0,+) == 0,"no data")
        let blank = try db.render(empty,in:folder)
        try fm.copyItem(at:blank,to:root.appendingPathComponent("empty.html"))
        try db.write(time:t-1,score:99,expression:99,mixed:false)
        try db.write(time:t,score:20,expression:50,mixed:true)
        try db.write(time:t,score:65,expression:77,mixed:false)
        try db.write(time:t+3599,score:40,expression:40,mixed:false)
        try db.write(time:t+3600,score:70,expression:70,mixed:false)
        try db.write(time:end-1,score:100,expression:100,mixed:false)
        try db.write(time:end,score:0,expression:0,mixed:false)
        try db.rate(time:t,value:4)
        try db.rate(time:t+10,value:8)
        try db.rate(time:t+10,value:nil)
        let day = try db.summary(ending:end, now:end,archive:true,example:true)
        expect(day.covered == 4 && day.total == 230,"boundaries and duplicate second")
        expect(day.bands == [1,0,1,1,1],"distribution")
        expect(day.ratedCount == 1 && day.ratedSum == 4 && day.influenced == 1,"ratings")
        expect(day.expression == 260 && day.minutes[1][0] == 0,"independent face average and empty minutes")
        expect(day.hours[0][0] == 2 && day.hours[1][0] == 1 && day.hours[23][0] == 1,"hourly grouping")
        do {
            try db.write(time:t+1,score:101,expression:4,mixed:false)
            fatalError("invalid sample accepted")
        } catch DiaryError.invalidValue { checks += 1 }
        expect(try db.catchUp(now:end-1,folder:folder)==0,"no early archive")
        let unrelated = folder.appendingPathComponent("情绪报告_\(ReportClock.string(end,"yyyy-MM-dd_HHmm")).html")
        try Data("not a report".utf8).write(to:unrelated)
        do {
            try db.catchUp(now:end,folder:folder)
            fatalError("conflict ignored")
        } catch DiaryError.conflict {
            expect(try db.clock().due == end,"failed save keeps checkpoint")
            expect(try String(contentsOf:unrelated,encoding:.utf8) == "not a report","do not overwrite other files")
        }
        try fm.removeItem(at:unrelated)
        expect(try db.catchUp(now:end,folder:folder)==1,"first report")
        let original = try Data(contentsOf:unrelated)
        let second = try Diary(directory:root.appendingPathComponent("mock"),template:html)
        expect(try second.catchUp(now:end,folder:folder)==0,"second process does not duplicate")
        expect(try db.catchUp(now:end+2*d+150,folder:folder)==2,"missed reports backfilled")
        expect(try db.clock().due == end+3*d,"scheduled cadence stays fixed")
        expect(try Data(contentsOf:unrelated) == original,"archives immutable")
        expect(try db.summary(ending:end,now:end+2*d+150,archive:false).covered == 0,"prune after successful archive")
        let fresh = try db.summary(ending:end+d,now:end+2*d+150,archive:false)
        expect(fresh.ratedCount == 0 && fresh.covered == 0,"old ratings and readings cleared")
        for m in 0..<1440 where (45...380).contains(m) || (700...1085).contains(m) || (1300...1415).contains(m) {
            for sec in 0..<3 {
                let score = Int(50 + 41 * sin(Double(m)/40.0) + 7 * cos(Double(m)/7.0))
                try db.write(time:end+2*d+m*60+sec,score:score,expression:score,mixed:false)
            }
        }
        let populated = try db.summary(ending:end+3*d,now:end+3*d,archive:false,example:true)
        let filled = try db.render(populated,in:folder)
        try fm.copyItem(at:filled,to:root.appendingPathComponent("populated.html"))
        expect(populated.covered>2000 && populated.bands.allSatisfy({$0>0}),"all bands")
        print("PASS \(checks) diary checks")
    }
}
