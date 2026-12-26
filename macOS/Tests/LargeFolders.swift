// Regression checks for large catalogs. Operate only in a disposable directory.
import AppKit
import ImageIO

@main enum LargeFolders {
    static func wait(_ line:UInt = #line, _ ready:()->Bool) {
        let end=Date().addingTimeInterval(20)
        while !ready(),Date()<end {RunLoop.main.run(until:Date().addingTimeInterval(0.005))}
        precondition(ready(),"timeout at line \(line)")
    }

    static func checkHeader(_ folder:URL) throws {
        let packet=Data("""
        <?xpacket begin='' id='W5M0MpCehiHzreSzNTczkc9d'?>
        <x:xmpmeta xmlns:x='adobe:ns:meta/'><rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#'>
        <rdf:Description rdf:about='' xmlns:xmp='http://ns.adobe.com/xap/1.0/'><xmp:Rating>4</xmp:Rating></rdf:Description>
        </rdf:RDF></x:xmpmeta>
        <?xpacket end='w'?>
        """.utf8)
        var header=Data([73,73,42,0,8,0,0,0,6,0])
        func entry(_ tag:UInt16,_ type:UInt16,_ count:UInt32,_ value:UInt32) {
            for n in [tag,type]{withUnsafeBytes(of:n.littleEndian){header.append(contentsOf:$0)}}
            for n in [count,value]{withUnsafeBytes(of:n.littleEndian){header.append(contentsOf:$0)}}
        }
        entry(0x103,3,1,6);entry(0x10f,2,5,86);entry(0x112,3,1,6)
        entry(0x201,4,1,1024);entry(0x202,4,1,512)
        entry(0x2bc,1,UInt32(packet.count),91)
        header.append(contentsOf:[0,0,0,0,83,79,78,89,0])
        header.append(packet)
        let file=folder.appendingPathComponent("header.ARW")
        try header.write(to:file)
        let info=SonyDirectory(header)
        precondition(info?.jpeg==1024..<1536 && info?.orientation==6 && info?.xmp==packet)
        precondition(FileRating.read(file).embedded==4)
        for length in 0..<header.count {
            precondition(SonyDirectory(header.prefix(length))?.xmp==nil)
        }
        header[42]=2
        precondition(SonyDirectory(header)?.jpeg==nil)
        header[4]=255;header[7]=255
        precondition(SonyDirectory(header)==nil)
        print("PASS Sony IFD0 rating, orientation, short reads and out-of-range offsets")

        // Little-endian, portrait orientation. Store an active AF rectangle,
        // then verify that a zero status cannot produce a false positive.
        header=Data([73,73,42,0,8,0,0,0,3,0])
        entry(0x10f,2,5,50);entry(0x112,3,1,6);entry(0x8769,4,1,55)
        header.append(contentsOf:[0,0,0,0,83,79,78,89,0,1,0])
        entry(0x927c,7,44,73)
        header.append(contentsOf:[0,0,0,0,2,0])
        entry(0x2027,3,4,103);entry(0x2037,7,6,111)
        header.append(contentsOf:[0,0,0,0])
        for number:UInt16 in [6000,4000,1200,1200,300,240,1] {
            withUnsafeBytes(of:number.littleEndian){header.append(contentsOf:$0)}
        }
        let box=SonyDirectory(header)!.focus!.first!
        precondition(abs(box.midX-0.7)<1e-6 && abs(box.midY-0.2)<1e-6)
        precondition(abs(box.width-0.06)<1e-6 && abs(box.height-0.05)<1e-6)
        for end in 0..<header.count {precondition(SonyDirectory(header.prefix(end))?.focus==nil)}
        header[115]=0
        precondition(SonyDirectory(header)?.focus==[])
        print("PASS Sony portrait AF coordinates, rectangle status and incomplete metadata")
    }

    static func main() throws {
        let fm=FileManager.default
        let root=fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString,isDirectory:true)
        let large=root.appendingPathComponent("large",isDirectory:true)
        let single=root.appendingPathComponent("single",isDirectory:true)
        try fm.createDirectory(at:large,withIntermediateDirectories:true)
        defer{try? fm.removeItem(at:root)}
        try fm.createDirectory(at:single,withIntermediateDirectories:true)
        try checkHeader(root)
        for count in [0,1,900,1300,50_000] {
            for size in [112,168,234] {
                let grid=GridLayout(width:1512,minimum:size,count:count)
                for fraction in [0.0,0.99,0.1,0.86,0.03,0.5,1.0] {
                    let view=CGRect(x:0,y:max(0,grid.height-830)*fraction,width:1512,height:830)
                    let window=grid.range(view,extra:1)
                    precondition(window.upperBound<=count && window.count<130)
                    if count>0 && fraction==1 {precondition(window.contains(count-1))}
                    if count>0 && fraction==0 {precondition(window.contains(0))}
                    for i in grid.range(view) {precondition(window.contains(i))}
                }
            }
        }
        print("PASS constant-size viewport across 0…50,000 photos")
        let seed=root.appendingPathComponent("test.jpg")
        let icon=URL(fileURLWithPath:"../docs/RawLens.png")
        let source=CGImageSourceCreateWithURL(icon as CFURL,nil)!
        let dst=CGImageDestinationCreateWithURL(seed as CFURL,"public.jpeg" as CFString,1,nil)!
        CGImageDestinationAddImageFromSource(dst,source,0,nil)
        precondition(CGImageDestinationFinalize(dst))
        try RatingExport.write(seed,stars:4,to:single)
        let sample=single.appendingPathComponent("test.jpg")
        for i in 1...1300 {
            try fm.linkItem(at:i.isMultiple(of:5) ? sample:seed,to:large.appendingPathComponent("file\(i).jpg"))
        }
        let defaults=UserDefaults.standard,prior=defaults.object(forKey:"recent")
        defer{defaults.set(prior,forKey:"recent")}
        let priorFocus=defaults.object(forKey:"showCameraFocus")
        defer{defaults.set(priorFocus,forKey:"showCameraFocus")}
        defaults.removeObject(forKey:"showCameraFocus")
        let s=Session(marks:Marks(file:root.appendingPathComponent("test.tsv")))
        precondition(s.showFocus)
        s.opts.prefetch=false
        s.open(large)
        wait{!s.busy}
        s.toggleFocus()
        precondition(!s.showFocus && !Session(marks:s.marks).showFocus)
        s.toggleFocus()
        precondition(s.showFocus && Session(marks:s.marks).showFocus)
        print("PASS camera focus enabled by default and manual changes saved")
        precondition(s.list.count==1300 && s.list[9].lastPathComponent=="file10.jpg")
        s.toggleGrid()
        s.refilter(.best)
        wait{!s.scanning}
        precondition(s.list.count==260 && s.marks.ratings.count==1300)
        precondition(s.list.allSatisfy{s.marks[$0].stars==4})
        s.refilter(.all)
        let saved=[s.list[0],s.list[4]]
        s.edit(photo:saved[0]);s.edit(photo:saved[1])
        s.refilter(.best)
        precondition(s.keptInFolder==2 && s.cardFiles==saved && !s.list.contains(saved[0]))
        let alias=root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at:alias,withDestinationURL:large)
        for bad in ["", " ", ".", "..", "../escape", "a:b","a/b", "large"] {
            precondition((try? CardCopy.target(in:root,name:bad))==nil)
        }
        for bad in [large,alias] {
            precondition((try? CardCopy.destination(bad,source:large))==nil)
        }
        var progress=[Int]()
        let target=try CardCopy.run(s.cardFiles,source:large,parent:root,name:"航展 01"){progress.append($0)}
        let names=try fm.contentsOfDirectory(atPath:target.path)
        precondition(progress==[1,2] && Set(names)==Set(saved.map(\.lastPathComponent)))
        precondition((try? CardCopy.run(saved,source:large,parent:root,name:"航展 01"){_ in})==nil)
        for file in saved {
            precondition(fm.contentsEqual(atPath:file.path,andPath:target.appendingPathComponent(file.lastPathComponent).path))
        }
        let missing=large.appendingPathComponent("missing.jpg")
        precondition((try? CardCopy.run([saved[0],missing],source:large,parent:root,name:"partial"){_ in})==nil)
        let partial=try fm.contentsOfDirectory(atPath:root.appendingPathComponent("partial").path)
        precondition(partial==[saved[0].lastPathComponent])
        print("PASS kept-only copy, hidden selection, original bytes, names, source aliases, collisions and interruption")
        s.refilter(.all)
        s.openTile(s.list[2])
        for i in 3..<150 {s.select(i)}
        wait{s.current?.url==s.list[149]}
        precondition(s.index==149 && s.mark.stars==4)
        s.select(300)
        s.toggleGrid()
        s.toggleGrid()
        wait{s.current?.url==s.list[300]}
        s.closeFolder()
        s.open(large);wait{!s.busy}
        s.closeFolder();s.open(single)
        wait{!s.busy && !s.scanning && s.current != nil}
        precondition(s.current?.url.resolvingSymlinksInPath().path==sample.resolvingSymlinksInPath().path)
        precondition(s.list.count==1 && s.list.first==s.current?.url && s.mark.stars==4 && s.marks.ratings.count==1)
        s.closeFolder()
        print("PASS 1300 files, live rating filter, rapid navigation, grid interruption, folder replacement")

        let pipe=Pipeline(),first=UUID(),second=UUID()
        var delivered=0
        pipe.thumbs.isSuspended=true
        pipe.subscribe(sample,tile:true,client:first){_ in fatalError("stale thumbnail")}
        pipe.subscribe(sample,tile:false,client:second){_ in delivered+=1}
        precondition(pipe.thumbs.operationCount==1)
        pipe.unsubscribe(sample,client:first)
        pipe.thumbs.isSuspended=false
        wait{delivered==1}
        pipe.clear()
        print("PASS grid/strip sharing and independent thumbnail cancellation")

        let photos=[seed,sample]
        var hits=0
        pipe.planPreviews(photos,index:0,direction:1,rapid:true,enabled:true,needsImage:true){_ in hits+=1}
        let canPrefetch=ProcessInfo.processInfo.thermalState.rawValue<ProcessInfo.ThermalState.serious.rawValue
        wait{hits==1 && (!canPrefetch || pipe.cachedPreview(sample) != nil)}
        if canPrefetch {
            pipe.planPreviews(photos,index:1,direction:1,rapid:true,enabled:true,needsImage:true){_ in hits+=1}
            precondition(hits==2)
        }
        pipe.clear()
        precondition(pipe.cachedPreview(seed)==nil && pipe.cachedPreview(sample)==nil)
        pipe.preview.isSuspended=true
        pipe.planPreviews(photos,index:1,direction:1,rapid:true,enabled:false,needsImage:true){_ in fatalError("stale preview")}
        precondition(pipe.preview.operationCount==1)
        pipe.planPreviews(photos,index:0,direction:-1,rapid:true,enabled:false,needsImage:true){_ in hits+=1}
        let expected=hits+1
        pipe.preview.isSuspended=false
        wait{hits==expected}
        precondition(pipe.cachedPreview(sample)==nil && pipe.cachedPreview(seed) != nil)
        pipe.clear()
        print("PASS preview hits, disabled prefetch, cancelled selection and invalidation")

        let memo=CameraMetadataCache(),copy=root.appendingPathComponent("memo.jpg")
        try fm.copyItem(at:sample,to:copy)
        precondition(memo.read(copy,sidecar:nil).stars==4)
        try Data(contentsOf:seed).write(to:copy,options:.atomic)
        precondition(memo.read(copy,sidecar:nil).stars==0)
        print("PASS metadata invalidation when replacing a file at the same path")
    }
}
