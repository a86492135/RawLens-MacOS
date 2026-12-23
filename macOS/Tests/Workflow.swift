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
        precondition(Options.parseExposure(" +0.45 EV ")==0.45)
        precondition(Options.parseExposure("−0,35") == -0.35)
        for value in ["1.01","-1.1","1e-2","nan","inf","--","","+","0.5a","0..5"] {
            precondition(Options.parseExposure(value)==nil)
        }
        var changed=Options()
        changed.ev=0.45;changed.stepExposure(1)
        precondition(changed.ev==0.55 && Options().canReExpose(as:changed))
        changed.sharpen.toggle()
        precondition(!Options().canReExpose(as:changed))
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
        let files=(1...4).map{dir.appendingPathComponent(String(format:"测试 %02d.dng",$0))}
        let pipe=Pipeline()
        func waitFor(_ ready:()->Bool) {
            let end=Date().addingTimeInterval(10)
            while !ready() && Date()<end {RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
            precondition(ready())
        }
        // Include cancellation before the foreground can signal unpack completion.
        for i in 0..<16 {
            pipe.load([files[i%4],files[(i+1)%4]],options:Options()){_,_ in}
            if i.isMultiple(of:3){pipe.clear()}
        }
        pipe.clear()
        var complete=Set<URL>()
        pipe.load(files,options:Options()) {url,photo in
            precondition(photo.image != nil && !photo.previewOnly)
            complete.insert(url)
        }
        waitFor{complete.count==4}
        pipe.clear()
        let missing=dir.appendingPathComponent("not-present.nef")
        pipe.load([missing,files[0]],options:Options()){url,photo in
            if url==missing {precondition(photo.image==nil)}else{precondition(photo.image != nil)}
            complete.insert(url)
        }
        waitFor{complete.contains(missing) && pipe.cache.object(forKey:files[0] as NSURL) != nil}
        pipe.clear()
        print("PASS rapid prefetch cancellation, overlapping decode, failed foreground recovery")
        let png=Photo(URL(fileURLWithPath:"../docs/RawLens.png"),Options())
        precondition(png.image?.width==256 && png.hist.count==1024)
        print("PASS ImageIO")
        precondition(URL(fileURLWithPath:"sample.NeF").supportsRawRecovery)
        precondition(URL(fileURLWithPath:"sample.cR3").supportsRawRecovery)
        precondition(sample.supportsRawRecovery && !png.previewOnly)
        precondition(!URL(fileURLWithPath:"a.jpg").supportsRawRecovery)
        for ext in rawTypes {precondition(URL(fileURLWithPath:"a."+ext.uppercased()).supportsRawRecovery)}
        var compatibility=Options()
        precondition(!compatibility.systemRaw)
        compatibility.systemRaw=true
        let stored=try JSONEncoder().encode(compatibility)
        let roundTrip=try JSONDecoder().decode(Options.self,from:stored)
        precondition(roundTrip.settings.preferSystem && roundTrip.ev==Options.defaultEV)
        for suffix in ["NEF","CR3","DNG","ARW","RAF","RW2","X3F"] {
            let invalid=dir.appendingPathComponent(UUID().uuidString+"."+suffix)
            defer {try? FileManager.default.removeItem(at:invalid)}
            try Data("not a photo".utf8).write(to:invalid)
            let failed=Photo(invalid,Options())
            precondition(failed.image==nil && !failed.previewOnly && !failed.error.isEmpty)
            let aborted=Photo(invalid,compatibility,request:cancelled)
            precondition(aborted.image==nil && !aborted.previewOnly && aborted.error=="cancelled")
        }
        print("PASS RAW routing, preferences, invalid input and cancellation")
        for argument in CommandLine.arguments.dropFirst() {
            let file=URL(fileURLWithPath:argument)
            if !file.supportsRawRecovery {continue}
            let cancelledPhoto=Photo(file,compatibility,request:cancelled)
            precondition(cancelledPhoto.image == nil && !cancelledPhoto.previewOnly)
            for system in [false,true] {
                autoreleasepool {
                    var settings=Options()
                    settings.systemRaw=system
                    let result=Photo(file,settings)
                    guard let image=result.image else {fatalError(result.error)}
                    let count=result.previewOnly ? 512*512 : image.width*image.height
                    precondition(result.hist.count==1024 && result.previewOnly == !result.error.isEmpty)
                    for c in 0..<4 {
                        precondition(result.hist[c*256..<(c+1)*256].reduce(0,+)==count)
                    }
                    if result.previewOnly {
                        precondition(!result.systemRaw && result.gain==0)
                    } else {
                        precondition(result.gain>0)
                    }
                    print("PASS \(file.pathExtension) \(result.engine) \(image.width)×\(image.height)")
                }
            }
        }
    }
}
