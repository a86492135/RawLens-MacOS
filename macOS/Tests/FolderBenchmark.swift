// Optional read-only benchmark. No window, no file writes in the source folder.
import AppKit

@main enum FolderBenchmark {
    static func main() throws {
        guard CommandLine.arguments.count>=2 else {print("Specify a photo directory");return}
        let directory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let prefs=UserDefaults.standard,previous=prefs.object(forKey:"recent")
        defer{prefs.set(previous,forKey:"recent")}
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session=Session(marks:Marks(file:temp))
        session.opts=Options()
        let reverse=CommandLine.arguments.contains("--reverse")
        session.opts.prefetch=reverse
        func now()->Double {ProcessInfo.processInfo.systemUptime}
        let start=now()
        func report(_ key:String){print(key,Int(((now()-start)*1000).rounded()),"ms");fflush(stdout)}
        func tick(){RunLoop.main.run(until:Date().addingTimeInterval(0.002))}
        session.open(directory)
        var listed=false,preview=false,ratings=false,full=false
        while now()-start<120 {
            tick()
            if !listed && !session.list.isEmpty {
                listed=true;report("catalog (\(session.list.count))")
            }
            if !preview && (session.quick != nil || session.current?.image != nil) {
                preview=true;report("preview available")
            }
            if !full,let photo=session.current {
                guard photo.image != nil,!photo.previewOnly else{print("No full render available");return}
                full=true;report("full image (\(photo.engine))")
            }
            if !ratings && listed && !session.scanning {ratings=true;report("ratings (\(session.marks.ratings.count))")}
            if full && ratings {break}
        }
        guard full,ratings,session.list.count==session.marks.ratings.count else{print("Incomplete");return}
        if (reverse || CommandLine.arguments.contains("--scrub")) && session.list.count>=61 {
            // Measure session readiness, excluding filmstrip and display work.
            let interval=reverse ? 0.033 : 0.050
            let indices=reverse ? Array(1...40)+Array((20..<40).reversed()) : Array(1...60)
            var misses=0,delays=[Double]()
            for i in indices {
                let began=now()
                session.select(i)
                while now()-began<interval && session.current==nil && session.quick==nil {tick()}
                if session.quick==nil && session.current?.image==nil {misses+=1}
                else{delays.append((now()-began)*1000)}
                while now()-began<interval {tick()}
            }
            delays.sort()
            print("under 3ms",delays.filter{$0<3}.count)
            print("missed previews",misses,"/ 60")
            if !delays.isEmpty {print("median among delivered previews",delays[delays.count/2],"ms")}
            let end=now()+30
            while session.current==nil && now()<end {tick()}
            precondition(session.current?.url==session.list[indices.last!] && session.current?.image != nil)
        }
        session.closeFolder()
        if CommandLine.arguments.contains("--reopen") {
            let reopened=now()
            session.open(directory)
            while now()-reopened<120 && (session.busy || session.scanning || session.list.isEmpty) {tick()}
            precondition(!session.list.isEmpty && session.list.count==session.marks.ratings.count)
            print("reopened with ratings",Int(((now()-reopened)*1000).rounded()),"ms")
            session.closeFolder()
        }
    }
}
