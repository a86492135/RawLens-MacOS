import AppKit
import ImageIO

@main enum RatingsTest {
    static func done(_ condition:()->Bool) {
        let limit=Date().addingTimeInterval(12)
        while !condition(),Date()<limit { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
        precondition(condition())
    }
    static func main() throws {
        let fm=FileManager.default
        let dir=URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent(".build")
        let tmp=dir.appendingPathComponent("catalog-"+UUID().uuidString)
        let jpg=tmp.appendingPathComponent("JPG"),mix=tmp.appendingPathComponent("mixed"),export=tmp.appendingPathComponent("export")
        for d in [jpg,mix,export]{try fm.createDirectory(at:d,withIntermediateDirectories:true)}
        defer{try? fm.removeItem(at:tmp)}
        let jpg1=jpg.appendingPathComponent("pair.JpG"),jpg2=jpg.appendingPathComponent("image.jpeg")
        let icon=URL(fileURLWithPath:"../docs/RawLens.png")
        let source=CGImageSourceCreateWithURL(icon as CFURL,nil)!
        let out=CGImageDestinationCreateWithURL(jpg1 as CFURL,"public.jpeg" as CFString,1,nil)!
        CGImageDestinationAddImageFromSource(out,source,0,nil)
        precondition(CGImageDestinationFinalize(out))
        try fm.copyItem(at:jpg1,to:jpg2)
        let plain=try FolderFiles(jpg)
        let tally=try FolderFiles(jpg,marks:[jpg1.path:Mark(stars:0,keep:true)])
        precondition(tally.kept==1 && tally.remaining==[false:1])
        precondition(plain.images.count==2 && plain.images.allSatisfy{$0.isJPEG})
        try RatingExport.write(jpg1,stars:3,to:mix)
        let jpeg=mix.appendingPathComponent(jpg1.lastPathComponent)
        let sample=dir.appendingPathComponent("fixtures/测试 01.dng")
        let raw=mix.appendingPathComponent("pair.dng")
        try fm.copyItem(at:sample,to:raw)
        let native=try Data(contentsOf:raw)
        let sidecar=mix.appendingPathComponent("pair.XMP")
        func packet(_ rating:Int) -> Data {
            Data("""
                <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
                <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"><xmp:Rating>\(rating)</xmp:Rating></rdf:Description>
                </rdf:RDF></x:xmpmeta>
                """.utf8)
        }
        let memo=CameraMetadataCache()
        try packet(1).write(to:sidecar)
        precondition(memo.read(raw,sidecar:sidecar).stars==1)
        try packet(5).write(to:sidecar)
        precondition(memo.read(raw,sidecar:sidecar).stars==5)
        try fm.createSymbolicLink(at:mix.appendingPathComponent("symlink.jpg"),withDestinationURL:jpeg)
        let pairs=try FolderFiles(mix)
        precondition(pairs.images.count==2 && pairs.scopes==[.mixed,.raw,.jpeg])
        precondition(pairs.sidecars[raw]==sidecar && pairs.sidecars[jpeg]==nil)
        precondition(FileRating.read(jpeg).stars==3 && FileRating.read(raw,sidecar:sidecar).stars==5)
        precondition(FileRating.read(jpg1).stars==0)
        let local=tmp.appendingPathComponent("marks.tsv")
        try "0\t1\t\(raw.path)\n".write(to:local,atomically:true,encoding:.utf8)
        let s=Session(marks:Marks(file:local))
        s.opts.prefetch=false
        s.open(jpg)
        done{!s.busy && !s.scanning && s.current != nil}
        precondition(s.list.count==2 && !s.raw && s.current?.image != nil)
        s.open(jpeg)
        done{!s.busy && !s.scanning && s.current != nil}
        precondition(s.url==jpeg && s.list.count==2 && s.mark.stars==3 && !s.raw && s.bulkCount==1)
        precondition(s.photoshopSource()==jpeg)
        s.toggleGrid()
        precondition(s.photoshopSource(raw)==raw && s.url==jpeg)
        precondition(s.photoshopSource(sidecar)==nil && s.photoshopSource(jpg1)==nil)
        s.busy=true
        precondition(s.photoshopSource(raw)==nil)
        s.busy=false
        let request=Session.finderPreviewRequest(raw)
        precondition(request.iconMode && request.size.width*request.scale==512)
        precondition(request.representationTypes == .thumbnail && request.minimumDimension>0)
        s.openTile(raw)
        precondition(s.photoshopSource()==raw)
        precondition(s.url==raw && s.raw && s.mark==Mark(stars:5,keep:true) && s.bulkCount==0)
        done{s.current != nil}
        let before=s.current!
        let cachedDefaults=UserDefaults.standard.data(forKey:"options")
        defer {UserDefaults.standard.set(cachedDefaults,forKey:"options")}
        for ev in [0.19,-0.33,0.47,0.75,-0.28] {
            s.change{$0.ev=ev}
            precondition(s.current===before && s.quick==nil && s.url==raw)
        }
        done{!s.adjusting}
        precondition(s.current?.rendered.ev == -0.28 && s.current?.image != nil && s.mark.stars==5)
        precondition(s.current?.hist != before.hist)
        s.change{$0.ev=0.42}
        s.toggleGrid();s.openTile(jpeg)
        done{s.current?.url==jpeg}
        RunLoop.current.run(until:Date().addingTimeInterval(0.12))
        precondition(s.current?.url==jpeg && !s.adjusting)
        s.toggleGrid();s.openTile(raw)
        done{s.current?.url==raw}
        print("PASS exposure keeps the visible frame, last input wins, navigation cancels pending changes")
        s.edit()
        precondition(!s.mark.keep && !s.marks.overridden(raw) && s.bulkCount==1)
        s.edit(5)
        precondition(s.mark.stars==0)
        let saved=Marks(file:local)
        saved.merge([raw:FileRating.read(raw,sidecar:sidecar)])
        precondition(saved[raw].stars==0 && saved.overridden(raw))
        s.restoreRating(raw)
        precondition(s.mark.stars==5 && !s.marks.overridden(raw))
        s.edit(4,photo:jpeg)
        precondition(s.marks[jpeg].stars==4 && s.mark.stars==5)
        s.refilter(.best)
        precondition(s.list.count==2)
        s.edit(1,photo:raw)
        precondition(s.url==jpeg && !s.raw && s.list.count==1)
        s.refilter(.all);s.setScope(.raw)
        precondition(s.list==[raw] && s.raw)
        s.setScope(.jpeg);precondition(s.list==[jpeg] && !s.raw)
        s.setScope(.mixed);precondition(s.list.count==2)
        s.closeFolder()
        s.open(mix);done{!s.busy && !s.scanning}
        precondition(s.marks[jpeg].stars==4 && s.marks[raw].stars==1)
        s.closeFolder()
        try RatingExport.write(jpeg,stars:0,to:export)
        try RatingExport.write(raw,stars:2,to:export)
        let result=try FolderFiles(export)
        for file in result.images{
            let rating=FileRating.read(file,sidecar:result.sidecars[file])
            precondition(file.isJPEG ? rating.embedded==0:rating.sidecar==2)
        }
        let unchanged=try Data(contentsOf:raw)==native && Data(contentsOf:sidecar)==packet(5)
        precondition(unchanged && FileRating.read(jpeg).stars==3)
        do{try RatingExport.write(raw,stars:4,to:export);fatalError("overwrote file")}catch{}
        try packet(-1).write(to:sidecar)
        precondition(FileRating.read(raw,sidecar:sidecar).stars==0)
        try Data("invalid".utf8).write(to:sidecar)
        precondition(FileRating.read(jpeg,sidecar:sidecar).stars==3)
        let tiff=tmp.appendingPathComponent("sample.tif")
        try Data([73,73,42,0,8,0,0,0,1,0,70,71,3,0,1,0,0,0,4,0,0,0,0,0,0,0]).write(to:tiff)
        precondition(FileRating.exifRating(tiff)==4)
        print("PASS JPG-only and mixed browsing, rating sources, overrides, export, restore, filters, cleanup scope")
    }
}
