import AppKit
@main enum Test {
    static func main() throws {
        var opts=Options()
        precondition(opts.settings.exposureEV==0.60 && Options.evText(opts.ev)=="+0.60 EV")
        let defaults=try JSONEncoder().encode(opts)
        var legacy=try JSONSerialization.jsonObject(with:defaults) as! [String:Any]
        for thirds in -3...3 {
            legacy["exposureThirds"]=thirds
            let data=try JSONSerialization.data(withJSONObject:legacy)
            opts=try JSONDecoder().decode(Options.self,from:data)
            precondition(opts.ev==Double(thirds)/3 && opts.evPresets.contains(0.60))
            opts.ev=0.6
            let saved=try JSONEncoder().encode(opts)
            let restored=try JSONDecoder().decode(Options.self,from:saved)
            precondition(restored.settings.exposureEV==0.6)
        }
        for n in stride(from:5,through:-11,by:-1){
            opts.stepExposure(-1)
            precondition(opts.ev==max(-1,Double(n)/10))
        }
        for n in -9...11 {
            opts.stepExposure(1)
            precondition(opts.ev==min(1,Double(n)/10))
        }
        print("PASS +0.60 EV default, legacy settings, bounds and 0.10 EV controls")
        let dir=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/fixtures")
        let sample=dir.appendingPathComponent("测试 01.dng")
        let tsv=dir.appendingPathComponent(UUID().uuidString+".tsv")
        let m=Marks(file:tsv)
        try m.set(Mark(stars:5,keep:true),for:sample)
        let next=Marks(file:tsv)
        precondition(next[sample]==Mark(stars:5,keep:true))
        try next.set(Mark(stars:3,keep:false),for:sample)
        precondition(Marks(file:tsv)[sample]==Mark(stars:3,keep:false))
        try FileManager.default.removeItem(at:tsv)
        print("PASS atomic TSV and independent mark persistence")
        let cancelled=RLRequest()
        cancelled.cancel()
        precondition(cancelled.decode(sample.path,settings:Options().settings).image == nil)
        precondition(RLRequest().decode(sample.path,settings:Options().settings).image != nil)
        print("PASS cancelled request is isolated from subsequent decode")
        let q=OperationQueue()
        q.maxConcurrentOperationCount=2
        for n in 1...4 {
            q.addOperation {
                let file=dir.appendingPathComponent("测试 0\(n).dng")
                let thumb=thumbnail(file,edge:290)
                precondition(thumb != nil && max(thumb!.width,thumb!.height)==290)
                precondition((thumb!.width>thumb!.height)==(n%2==1))
                let full=Photo(file,Options())
                precondition(full.image != nil && full.hist.count==1024)
                print("PASS worker thread DNG \(n), thumbnail \(thumb!.width) × \(thumb!.height)")
            }
        }
        q.waitUntilAllOperationsAreFinished()
        let png=Photo(URL(fileURLWithPath:"../docs/RawLens.png"),Options())
        precondition(png.image?.width==256 && png.hist.count==1024)
        print("PASS ImageIO")
    }
}
