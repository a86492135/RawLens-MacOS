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
    let kept:Int
    let remaining:[Bool:Int]

    init(_ dir:URL,marks:[String:Mark]=[:]) throws {
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.isSymbolicLinkKey]
        let files=try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)
        // Retain the sort keys once. URL component decoding and mark lookups
        // must finish on the directory worker before publishing one snapshot.
        var photos=[(file:URL,name:String,raw:Bool)](),xmp=[String:[URL]]()
        var kinds:Set<MediaScope>=[.mixed],saved=0,unmarked=[Bool:Int]()
        for f in files {
            let ext=f.pathExtension.lowercased()
            let raw=rawTypes.contains(ext)
            guard ext=="xmp" || raw || standardTypes.contains(ext) else {continue}
            let meta=try? f.resourceValues(forKeys:keys)
            guard meta?.isRegularFile==true,meta?.isSymbolicLink==false else {continue}
            let name=f.lastPathComponent
            if ext=="xmp" {
                xmp[(name as NSString).deletingPathExtension.lowercased(),default:[]].append(f)
                continue
            }
            kinds.insert(raw ? .raw:(ext=="jpg" || ext=="jpeg" ? .jpeg:.other))
            if !marks.isEmpty && marks[f.path]?.keep==true {saved+=1}
            else {unmarked[raw,default:0]+=1}
            photos.append((f,name,raw))
        }
        kept=saved;remaining=unmarked
        images=photos.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}.map(\.file)
        scopes=MediaScope.allCases.filter{kinds.contains($0)}
        guard !xmp.isEmpty else{sidecars=[:];return}
        var counts=[String:Int](),pairs=[URL:URL]()
        func stem(_ name:String)->String{(name as NSString).deletingPathExtension.lowercased()}
        for p in photos where p.raw {counts[stem(p.name),default:0]+=1}
        for p in photos {
            // A shared NAME.xmp belongs to the proprietary RAW, never its JPEG twin.
            if let exact=xmp[p.name.lowercased()],exact.count==1 {pairs[p.file]=exact[0]}
            else if p.raw {
                let key=stem(p.name)
                if counts[key]==1,let shared=xmp[key],shared.count==1 {pairs[p.file]=shared[0]}
            }
        }
        sidecars=pairs
    }
}

// Only trust the primary TIFF directory of a little-endian Sony ARW. No
// recursive IFD traversal, mapped sensor data, or ratings from a JPEG's EXIF.
// Unsupported layouts and truncated reads return to the normal decoder.
struct SonyDirectory {
    let xmp:Data?
    let jpeg:Range<Int>?
    private let nextIFD:Int
    // The second directory in many Sony files holds a separate 160px JPEG.
    // Read a single bounded window. Never follow nested offsets or decode RAW here.
    func tinyJPEG(_ file:FileHandle) throws -> Data? {
        guard (8...1_048_576).contains(nextIFD) else{return nil}
        try file.seek(toOffset:UInt64(nextIFD))
        guard let data=try file.read(upToCount:16_384),data.count>=6 else{return nil}
        func u16(_ i:Int)->Int {Int(data[i]) | Int(data[i+1])<<8}
        func u32(_ i:Int)->Int {u16(i) | u16(i+2)<<16}
        let n=u16(0),end=2+n*12
        guard n<=64,end+4<=data.count else{return nil}
        var compression=0,start=0,length=0
        for p in stride(from:2,to:end,by:12) where u32(p+4)==1 {
            switch (u16(p),u16(p+2)) {
            case (0x103,3):compression=u16(p+8)
            case (0x201,4):start=u32(p+8)-nextIFD
            case (0x202,4):length=u32(p+8)
            default:break
            }
        }
        guard compression==6,start>=end+4,length>=4,start+length<=data.count,
              data[start...].starts(with:[255,216,255]) else{return nil}
        return data.subdata(in:start..<start+length)
    }
    let orientation:Int
    let focus:[CGRect]?

    init?(_ bytes:Data) {
        guard bytes.count>=8,bytes.starts(with:[0x49,0x49,42,0]) else{return nil}
        func u16(_ i:Int)->Int { Int(bytes[bytes.startIndex+i]) | Int(bytes[bytes.startIndex+i+1])<<8 }
        func u32(_ i:Int)->Int { u16(i) | u16(i+2)<<16 }
        let start=u32(4)
        guard start>=8,start+2<=bytes.count else{return nil}
        let count=u16(start),end=start+2+12*count
        guard count<=512,end+4<=bytes.count else{return nil}
        var sony=false,compression=0,rotation=0,offset=0,length=0,packet:Data?
        for p in stride(from:start+2,to:end,by:12) {
            let size=u32(p+4),value=u32(p+8)
            switch (u16(p),u16(p+2),size) {
            case (0x10f,2,5) where value>=end+4 && value+5<=bytes.count:
                sony=bytes.dropFirst(value).starts(with:[83,79,78,89,0])
            case (0x103,3,1):compression=u16(p+8)
            case (0x112,3,1):rotation=u16(p+8)
            case (0x201,4,1):offset=value
            case (0x202,4,1):length=value
            case (0x2bc,1,5...) where value>=end+4 && value+size<=bytes.count:
                packet=Data(bytes.dropFirst(value).prefix(size))
            default:break
            }
        }
        guard sony else{return nil}
        // Read only the Sony maker-note entries inside this bounded header.
        // A zero frame status means the camera recorded no active rectangle.
        func entry(_ directory:Int,_ tag:Int,_ type:Int,_ size:Int?=nil)->Int? {
            guard directory>=8,directory+2<=bytes.count else{return nil}
            let count=u16(directory),end=directory+2+12*count
            guard count<=512,end<=bytes.count else{return nil}
            for p in stride(from:directory+2,to:end,by:12) where u16(p)==tag && u16(p+2)==type {
                guard size==nil || u32(p+4)==size else{return nil}
                return u32(p+8)
            }
            return nil
        }
        func region()->[CGRect]? {
            guard let exif=entry(start,0x8769,4,1),
                  let maker=entry(exif,0x927c,7),
                  let location=entry(maker,0x2027,3,4),location>=8,location+8<=bytes.count,
                  let frame=entry(maker,0x2037,7,6),frame>=8,frame+6<=bytes.count else{return nil}
            let w=u16(location),h=u16(location+2),x=u16(location+4),y=u16(location+6)
            let fw=u16(frame),fh=u16(frame+2)
            guard u16(frame+4) != 0,w>0,h>0,x<w,y<h,(x>0 || y>0),
                  fw>0,fw<=w,fh>0,fh<=h else{return []}
            var cx=CGFloat(x)/CGFloat(w),cy=CGFloat(y)/CGFloat(h)
            var width=CGFloat(fw)/CGFloat(w),height=CGFloat(fh)/CGFloat(h)
            switch rotation {
            case 1:break
            case 3:cx=1-cx;cy=1-cy
            case 6:(cx,cy)=(1-cy,cx);swap(&width,&height)
            case 8:(cx,cy)=(cy,1-cx);swap(&width,&height)
            default:return nil
            }
            return [CGRect(x:cx-width/2,y:cy-height/2,width:width,height:height)]
        }
        nextIFD=u32(end)
        focus=region()
        xmp=packet
        orientation=rotation
        if compression==6,[1,3,6,8].contains(rotation),offset>=end+4,(4...4_194_304).contains(length) {
            jpeg=offset..<(offset+length)
        }else{jpeg=nil}
    }
    static func read<T>(_ url:URL,using block:(SonyDirectory,FileHandle)throws->T?) -> T? {
        guard url.pathExtension.lowercased()=="arw",let handle=try? FileHandle(forReadingFrom:url) else{return nil}
        defer{try? handle.close()}
        guard let bytes=try? handle.read(upToCount:8192),let info=SonyDirectory(bytes) else{return nil}
        return try? block(info,handle)
    }
}

struct FileRating:Equatable {
    let embedded:Int?
    let sidecar:Int?
    var focus:[CGRect]?=nil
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
    fileprivate static func xmp(_ u:URL)->Int? {
        guard let info=try? u.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile==true,info.isSymbolicLink==false,let size=info.fileSize,size<=8*1024*1024,
              let data=try? Data(contentsOf:u) else{return nil}
        return packet(data)
    }
    private static func readEmbedded(_ url:URL,focus:inout [CGRect]?)->Int? {
        if let value=SonyDirectory.read(url,using:{ info,_ -> Int? in
            focus=info.focus
            guard let data=info.xmp else{return nil}
            // Some Sony xpackets use single quotes that ImageIO rejects.
            if data.starts(with:Data("<?xpacket begin='".utf8)),!data.contains(34),
               let xml=String(data:data,encoding:.utf8),
               let rating=packet(Data(xml.replacingOccurrences(of:"'",with:"\"").utf8)) {return rating}
            return packet(data)
        }) {return value}
        if url.isRAW,let meta=RLReadMetadata(url.path) {
            if focus==nil && !meta.focusAreas.isEmpty {focus=meta.focusAreas.map(\.rectValue)}
            if let data=meta.packet,let value=packet(data){return value}
        }
        let options=[kCGImageSourceShouldCache:false] as CFDictionary
        if let source=CGImageSourceCreateWithURL(url as CFURL,options),
           let stars=readRating(CGImageSourceCopyMetadataAtIndex(source,0,options)){return stars}
        return exifRating(url)
    }
    static func read(_ photo:URL,sidecar:URL?=nil)->FileRating {
        var focus:[CGRect]?
        let rating=readEmbedded(photo,focus:&focus)
        return FileRating(embedded:rating,sidecar:sidecar.flatMap(xmp),focus:focus)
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

// A bounded, process-local index for reopening a folder. Never memoize local
// overrides or a sidecar: editing an XMP must be visible on the next open.
final class CameraMetadataCache {
    private struct Stamp:Equatable {
        let device:dev_t,inode:ino_t,bytes:off_t
        let modified:Int,nanos:Int,changed:Int,changeNanos:Int
        init?(_ url:URL) {
            var file=stat()
            guard url.withUnsafeFileSystemRepresentation({path in
                guard let path else{return false}
                return lstat(path,&file)==0 && file.st_mode & S_IFMT == S_IFREG
            }) else{return nil}
            device=file.st_dev;inode=file.st_ino;bytes=file.st_size
            modified=file.st_mtimespec.tv_sec;nanos=file.st_mtimespec.tv_nsec
            changed=file.st_ctimespec.tv_sec;changeNanos=file.st_ctimespec.tv_nsec
        }
    }
    private final class Entry {
        let stamp:Stamp,rating:FileRating
        init(_ stamp:Stamp,_ rating:FileRating){self.stamp=stamp;self.rating=rating}
    }
    private let cache=NSCache<NSURL,Entry>()
    init(){cache.countLimit=6000;cache.totalCostLimit=12*1024*1024}
    func read(_ url:URL,sidecar:URL?)->FileRating {
        guard let stamp=Stamp(url) else{return FileRating.read(url,sidecar:sidecar)}
        let key=url as NSURL
        let info:FileRating
        if let hit=cache.object(forKey:key),hit.stamp==stamp {
            info=hit.rating
        }else{
            info=FileRating.read(url)
            cache.setObject(Entry(stamp,info),forKey:key,cost:384+(info.focus?.count ?? 0)*32)
        }
        guard let sidecar else{return info}
        return FileRating(embedded:info.embedded,sidecar:FileRating.xmp(sidecar),focus:info.focus)
    }
}
