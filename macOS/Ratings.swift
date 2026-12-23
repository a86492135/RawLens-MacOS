// RawLens for macOS • GPL-3.0-only
import Foundation
import ImageIO

extension URL {
    var isJPEG:Bool { ["jpg","jpeg"].contains(pathExtension.lowercased()) }
}

enum MediaScope:String,CaseIterable {
    case mixed="全部格式", raw="仅 RAW", jpeg="仅 JPG", other="其他图片"
    func accepts(_ u:URL)->Bool {
        switch self {
        case .mixed:return true
        case .raw:return u.isRAW
        case .jpeg:return u.isJPEG
        case .other:return !u.isRAW && !u.isJPEG
        }
    }
}

struct FolderFiles {
    let images:[URL]
    let sidecars:[URL:URL]
    let scopes:[MediaScope]

    init(_ dir:URL) throws {
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.isSymbolicLinkKey]
        let files=try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)
        var photos=[URL](),xmp=[String:[URL]](),rawCount=[String:Int]()
        for f in files {
            let ext=f.pathExtension.lowercased()
            guard ext=="xmp" || rawTypes.contains(ext) || standardTypes.contains(ext) else {continue}
            let meta=try? f.resourceValues(forKeys:keys)
            guard meta?.isRegularFile==true,meta?.isSymbolicLink==false else {continue}
            let stem=f.deletingPathExtension().lastPathComponent.lowercased()
            if ext=="xmp" { xmp[stem,default:[]].append(f);continue }
            if f.isRAW {rawCount[stem,default:0]+=1}
            photos.append(f)
        }
        images=photos.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
        var pairs=[URL:URL]()
        for photo in photos where !xmp.isEmpty {
            let stem=photo.deletingPathExtension().lastPathComponent.lowercased()
            // A shared NAME.xmp belongs to the proprietary RAW, never its JPEG twin.
            if let exact=xmp[photo.lastPathComponent.lowercased()],exact.count==1 {pairs[photo]=exact[0]}
            else if photo.isRAW,rawCount[stem]==1,let shared=xmp[stem],shared.count==1 {pairs[photo]=shared[0]}
        }
        sidecars=pairs
        scopes=MediaScope.allCases.filter{ scope in scope == .mixed || photos.contains(where:scope.accepts) }
    }
}

struct FileRating:Equatable {
    let embedded:Int?
    let sidecar:Int?
    var stars:Int {sidecar ?? embedded ?? 0}
    var origin:String {sidecar != nil ? "XMP":embedded != nil ? "原片":"未评分"}

    private static func readRating(_ meta:CGImageMetadata?)->Int? {
        guard let meta,let text=CGImageMetadataCopyStringValueWithPath(meta,nil,"xmp:Rating" as CFString) as String?,
              let n=Double(text.trimmingCharacters(in:.whitespacesAndNewlines)),n.isFinite,n>=(-1),n<=5 else{return nil}
        return max(0,Int(n.rounded()))
    }
    private static func packet(_ data:Data)->Int? {
        guard !data.isEmpty,data.count<=8*1024*1024 else{return nil}
        return readRating(CGImageMetadataCreateFromXMPData(data as CFData))
    }
    private static func xmp(_ u:URL)->Int? {
        guard let info=try? u.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile==true,info.isSymbolicLink==false,let size=info.fileSize,size<=8*1024*1024,
              let data=try? Data(contentsOf:u) else{return nil}
        return packet(data)
    }
    private static func readEmbedded(_ url:URL)->Int? {
        if url.isRAW,let data=RLRawXMP(url.path),let value=packet(data){return value}
        let options=[kCGImageSourceShouldCache:false] as CFDictionary
        if let source=CGImageSourceCreateWithURL(url as CFURL,options),
           let stars=readRating(CGImageSourceCopyMetadataAtIndex(source,0,options)){return stars}
        return exifRating(url)
    }
    static func read(_ photo:URL,sidecar:URL?=nil)->FileRating {
        FileRating(embedded:readEmbedded(photo),sidecar:sidecar.flatMap(xmp))
    }

    // Windows Rating and RatingPercent can exist without XMP. Inspect IFD0
    // only, never treating a thumbnail's Exif block as the parent rating.
    static func exifRating(_ url:URL)->Int? {
        guard let h=try? FileHandle(forReadingFrom:url) else{return nil}
        defer {try? h.close()}
        guard let d=try? h.read(upToCount:128*1024), d.count>=10 else{return nil}
        var base=0,limit=d.count
        if d[0]==255 && d[1]==216 {
            var i=2
            while i+4<=d.count && d[i]==255 {
                let type=d[i+1]
                if type==218 || type==217 {return nil}
                if type==255 {i+=1;continue}
                let len=Int(d[i+2])*256+Int(d[i+3])
                if len<2 || i+2+len>d.count {return nil}
                if type==225 && len>=16 && d[i+4..<i+10].elementsEqual([69,120,105,102,0,0]) {
                    base=i+10;limit=i+2+len;break
                }
                i+=2+len
            }
        }
        guard base+8<=limit else{return nil}
        let little=d[base]==73 && d[base+1]==73
        guard little || (d[base]==77 && d[base+1]==77) else{return nil}
        func word(_ at:Int)->Int {
            little ? Int(d[at])+256*Int(d[at+1]) : 256*Int(d[at])+Int(d[at+1])
        }
        func number(_ at:Int)->Int {
            little ? word(at)+65536*word(at+2) : 65536*word(at)+word(at+2)
        }
        guard word(base+2)==42 else{return nil}
        let dir=base+number(base+4)
        guard dir>=base+8,dir+2<=limit else{return nil}
        let count=word(dir)
        guard dir+2+count*12<=limit else{return nil}
        var percent:Int?
        for index in 0..<count {
            let at=dir+2+index*12
            guard number(at+4)==1,word(at+2)==3 || word(at+2)==4 else{continue}
            let v=word(at+2)==3 ? word(at+8):number(at+8)
            if word(at)==0x4746,v<=5 {return v}
            if word(at)==0x4749,v<=100 {percent=v}
        }
        return percent.map { v in [1,13,38,63,88].filter{v >= $0}.count }
    }
}

// Export only into a new directory. The master, its XMP and existing exports
// are never overwritten. JPEG copying passes compressed data through ImageIO.
enum RatingExport {
    static func write(_ photo:URL,stars:Int,to directory:URL) throws {
        let target=directory.appendingPathComponent(photo.lastPathComponent)
        guard (0...5).contains(stars), !FileManager.default.fileExists(atPath:target.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        let metadata=CGImageMetadataCreateMutable()
        guard CGImageMetadataSetValueWithPath(metadata,nil,"xmp:Rating" as CFString,String(stars) as CFString) else{
            throw CocoaError(.fileWriteUnknown)
        }
        if photo.isJPEG {
            guard let src=CGImageSourceCreateWithURL(photo as CFURL,nil),
                  CGImageSourceGetType(src) as String? == "public.jpeg",
                  CGImageSourceGetCount(src)==1 else{throw CocoaError(.fileReadUnsupportedScheme)}
            let data=NSMutableData()
            guard let dst=CGImageDestinationCreateWithData(data,"public.jpeg" as CFString,1,nil) else{
                throw CocoaError(.fileWriteUnknown)
            }
            let params:[CFString:Any]=[kCGImageDestinationMetadata:metadata,kCGImageDestinationMergeMetadata:true]
            var error:Unmanaged<CFError>?
            guard CGImageDestinationCopyImageSource(dst,src,params as CFDictionary,&error) else{
                if let error { throw error.takeRetainedValue() }
                throw CocoaError(.fileWriteUnknown)
            }
            try (data as Data).write(to:target,options:.withoutOverwriting)
            guard FileRating.read(target).embedded==stars else{
                try? FileManager.default.removeItem(at:target)
                throw CocoaError(.fileWriteUnknown)
            }
        } else {
            let sidecar=target.deletingPathExtension().appendingPathExtension("xmp")
            guard let packet=CGImageMetadataCreateXMPData(metadata,nil) as Data? else{throw CocoaError(.fileWriteUnknown)}
            try packet.write(to:sidecar,options:.withoutOverwriting)
            do {try FileManager.default.copyItem(at:photo,to:target)}
            catch { try? FileManager.default.removeItem(at:sidecar); throw error }
        }
    }
}
