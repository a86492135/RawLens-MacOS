// Read-only microbenchmark isolating first visible pixels from AppKit and scrolling.
// Alternate the order to limit bias from card and OS block caches.
import AppKit
@main enum GridBenchmark {
    static func main() throws {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let photos=try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
            .filter{$0.isRAW || standardTypes.contains($0.pathExtension.lowercased())}
            .sorted{$0.lastPathComponent<$1.lastPathComponent}
        let width=min(40,photos.count)
        guard width>0 else{return}
        let q=OperationQueue()
        q.maxConcurrentOperationCount=min(5,max(2,ProcessInfo.processInfo.activeProcessorCount/2))
        q.qualityOfService = .userInitiated
        let cache=NSCache<NSURL,CGImage>()
        cache.totalCostLimit=112*1024*1024
        let lock=NSLock()
        final class Counter {var missing=0}
        let counter=Counter()
        func time(_ batch:ArraySlice<URL>,_ mode:Int) -> Double {
            let start=ProcessInfo.processInfo.systemUptime
            for url in batch {
                if mode==2,cache.object(forKey:url as NSURL) != nil {continue}
                q.addOperation {
                    autoreleasepool {
                        guard let cg=(mode==0 ? thumbnail(url,edge:464):gridPreview(url)) else{
                            lock.lock();counter.missing+=1;lock.unlock();return
                        }
                        if mode==1 {cache.setObject(cg,forKey:url as NSURL,cost:cg.height*cg.bytesPerRow)}
                    }
                }
            }
            q.waitUntilAllOperationsAreFinished()
            return (ProcessInfo.processInfo.systemUptime-start)*1000
        }
        var stats=[[Double]](repeating:[],count:3)
        let batches=photos.count/width
        for i in 0..<batches {
            let start=(i%2==0 ? i/2:batches-1-i/2)*width
            let batch=photos[start..<start+width]
            for mode in i%2==0 ? [0,1,2]:[1,0,2] {stats[mode].append(time(batch,mode))}
        }
        print("files",photos.count,"batches",batches,"per batch",width,"misses",counter.missing)
        for (key,row) in zip(["464","160","cached"],stats){
            let t=row.sorted()
            print(key,String(format:"median %.3f ms p95 %.3f ms",t[t.count/2],t[Int(ceil(Double(t.count)*0.95))-1]))
        }
    }
}
