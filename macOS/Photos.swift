// RawLens for macOS • GPL-3.0-only
import AppKit
import ImageIO
import UniformTypeIdentifiers

let rawTypes = Set("cr3 cr2 crw arw srf sr2 nef nrw raf rw2 raw rwl orf pef dng 3fr fff iiq mos mrw x3f erf kdc dcr srw rwz mef gpr ari".split(separator:" ").map(String.init))
let standardTypes = Set(["jpg","jpeg","heic","heif","png","tiff","tif"])
extension URL {
    var supportsRawRecovery:Bool { isRAW }
    var isRAW: Bool { rawTypes.contains(pathExtension.lowercased()) }
}

struct Options: Codable, Equatable {
    var metal = true, demosaic = true, sharpen = true, embedded = false
    var dcp = false, xtrans = false, noise = false
    var quality: Int32 = 11
    var prefetch = true, histogram = true, key = "q"
    var lock: Int32 = 0
    static let defaultEV = 0.60
    // Older versions stored manual overrides in thirds. Keep their exact
    // value until the user chooses a new exposure or restores defaults.
    private var exposureThirds:Int32?
    private var exposureEV:Double?
    var ev:Double {
        get { min(1,max(-1,exposureEV ?? exposureThirds.map{Double($0)/3} ?? Self.defaultEV)) }
        set {
            exposureThirds=nil
            exposureEV=min(1,max(-1,newValue))
        }
    }
    static func parseExposure(_ text:String)->Double? {
        var value=text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if value.hasSuffix("ev") {value.removeLast(2)}
        value=value.trimmingCharacters(in:.whitespaces)
            .replacingOccurrences(of:"−",with:"-").replacingOccurrences(of:",",with:".")
        guard value.allSatisfy({"+-.0123456789".contains($0)}),
              let n=Double(value),n.isFinite,(-1...1).contains(n) else {return nil}
        return (n*100).rounded()/100
    }
    func canReExpose(as other:Options)->Bool {
        var copy=self
        copy.histogram=other.histogram;copy.prefetch=other.prefetch;copy.key=other.key
        copy.exposureEV=other.exposureEV;copy.exposureThirds=other.exposureThirds
        return copy==other
    }
    mutating func stepExposure(_ direction:Int){
        // The first step from a legacy third lands on the next tenth.
        let cents=(ev*100).rounded()
        if abs(cents-ev*100)>0.00001 {
            ev=((ev*10).rounded(direction>0 ? .down:.up)+Double(direction))/10
        } else {
            ev=(cents+Double(direction)*10)/100
        }
    }
    static func evText(_ value:Double)->String{
        value==0 ? "0 EV":String(format:"%+.2f EV",value)
    }
    var evPresets:[Double] {
        let stops:[Double]=[-1,-2.0/3,-1.0/3,0,1.0/3,Self.defaultEV,2.0/3,1]
        return stops.contains(ev) ? stops : (stops+[ev]).sorted()
    }
    var preferSystemRaw:Bool?
    var systemRaw:Bool {
        get {preferSystemRaw == true}
        set {preferSystemRaw = newValue}
    }
    var disableLuma:Bool?
    var luma:Bool {
        get {disableLuma != true}
        set {disableLuma = !newValue}
    }
    var disableChroma:Bool?
    var chroma:Bool {
        get {disableChroma != true}
        set {disableChroma = !newValue}
    }
    var settings: RLSettings {
        RLSettings(metal: metal, demosaic: demosaic, sharpen: sharpen, embedded: embedded,
                   dcp: dcp, xtrans: xtrans, noise: noise, quality: quality, tone: 1, locked: lock, disableChroma: !chroma, exposureEV: ev, luma: luma, preferSystem: systemRaw)
    }
    static func read() -> Options {
        guard let data = UserDefaults.standard.data(forKey:"options"),
              var result = try? JSONDecoder().decode(Self.self,from:data) else { return Self() }
        result.lock = 0
        return result
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self),forKey:"options") }
}

struct Mark: Equatable {
    var stars = 0
    var keep = false
}

final class Marks {
    private(set) var values = [String:Mark]()
    private var cleared=Set<String>()
    private(set) var ratings=[URL:FileRating]()
    private let url: URL
    private(set) var failure: String?
    init(file: URL = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("RawLens/rawlens_tags.tsv")) {
        url = file
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            guard FileManager.default.fileExists(atPath:file.path) else { return }
            for row in try String(contentsOf:file,encoding:.utf8).split(whereSeparator: \.isNewline) {
                if row.hasPrefix("#clear\t") {
                    cleared.insert(String(row.dropFirst(7))); continue
                }
                if row.hasPrefix("#") { continue }
                let s = row.split(separator:"\t",maxSplits:2)
                guard s.count == 3, let star = Int(s[0]), (0...5).contains(star), ["0","1"].contains(s[1]) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                values[String(s[2])] = Mark(stars:star,keep:s[1]=="1")
            }
        } catch { failure = "无法读取标记，已停用写入和批量清理。\n\(file.path)\n\(error.localizedDescription)" }
    }
    func resetRatings(){ratings.removeAll()}
    func merge(_ batch:[URL:FileRating]) {ratings.merge(batch){_,new in new}}
    func overridden(_ photo:URL)->Bool {(values[photo.path]?.stars ?? 0)>0 || cleared.contains(photo.path)}
    subscript(_ photo: URL) -> Mark {
        var mark=values[photo.path] ?? Mark()
        if mark.stars==0 && !cleared.contains(photo.path) {mark.stars=ratings[photo]?.stars ?? 0}
        return mark
    }
    func set(_ mark: Mark, for photo: URL, ratingEdited:Bool=true) throws {
        try save(photo,keep:mark.keep,stars:ratingEdited ? mark.stars:values[photo.path]?.stars ?? 0,
                 explicitZero:ratingEdited ? mark.stars==0:cleared.contains(photo.path))
    }
    func restore(_ photo:URL) throws {
        try save(photo,keep:self[photo].keep,stars:0,explicitZero:false)
    }
    private func save(_ photo:URL,keep:Bool,stars:Int,explicitZero:Bool) throws {
        guard failure==nil,(0...5).contains(stars),!photo.path.contains(where:\.isNewline) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var updated=values,zero=cleared
        let local=Mark(stars:stars,keep:keep)
        updated[photo.path]=local==Mark() ? nil:local
        if explicitZero {zero.insert(photo.path)} else {zero.remove(photo.path)}
        var text=""
        for (path,m) in updated {text += "\(m.stars)\t\(m.keep ? 1 : 0)\t\(path)\n"}
        // A local zero deliberately hides the original rating. Older builds skip comments.
        for path in zero {text += "#clear\t\(path)\n"}
        try text.write(to:url,atomically:true,encoding:.utf8)
        values=updated;cleared=zero
    }
}

func resized(_ cg:CGImage,edge:Int)->CGImage? {
    let k=min(1,Double(edge)/Double(max(cg.width,cg.height)))
    let w=max(1,Int(Double(cg.width)*k)),h=max(1,Int(Double(cg.height)*k))
    guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return nil}
    ctx.interpolationQuality = .high
    ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
    return ctx.makeImage()
}
func thumbnail(_ url:URL,edge:Int) -> CGImage? {
    if let cg=embeddedThumbnail(url,edge:edge){ return cg }
    guard url.isRAW,edge<=464,let reduced=RLReduced(url.path) else{return nil}
    return resized(reduced,edge:edge)
}
func embeddedThumbnail(_ url:URL, edge:Int, embeddedOnly:Bool=false) -> CGImage? {
    var flip:Int32 = 0
    let jpeg = url.isRAW ? RLPreview(url.path,&flip,url.supportsRawRecovery && !embeddedOnly ? Int32(clamping:edge):0) : nil
    let src = jpeg.flatMap { CGImageSourceCreateWithData($0 as CFData,nil) } ?? CGImageSourceCreateWithURL(url as CFURL,nil)
    guard let src else { return nil }
    if embeddedOnly && jpeg == nil {
        // Never promote an unrelated JPEG renamed with a RAW extension.
        guard let type=CGImageSourceGetType(src) as String?,
              UTType(type)?.conforms(to:.rawImage)==true || ["com.nikon.raw-image","com.canon.cr3-raw-image"].contains(type) else {return nil}
    }
    let params: [CFString:Any] = [kCGImageSourceThumbnailMaxPixelSize:edge,
        kCGImageSourceCreateThumbnailWithTransform:jpeg == nil,
        kCGImageSourceCreateThumbnailFromImageAlways:jpeg != nil || !url.isRAW,
        kCGImageSourceCreateThumbnailFromImageIfAbsent:!embeddedOnly,
        kCGImageSourceShouldCacheImmediately:true]
    guard let image = CGImageSourceCreateThumbnailAtIndex(src,0,params as CFDictionary) else { return nil }
    guard jpeg != nil, flip>0,flip<8 else {return image}
    let ci = CIImage(cgImage:image).oriented(forExifOrientation:[1,2,4,3,5,8,6,7][Int(flip)])
    return ciContext.createCGImage(ci,from:ci.extent)
}
private let ciContext = CIContext(options:[.cacheIntermediates:false])

final class Photo {
    var image: CGImage?
    private(set) var previewOnly=false, systemRaw=false
    var rows = [[String]](), hist = [UInt32]()
    var engine = "", error = ""
    var ms = 0.0, gain: Float = 0
    let url:URL
    let rendered:Options
    private(set) var frame:RLFrame?
    var cost:Int { (image?.bytesPerRow ?? 0) * (image?.height ?? 0) + Int(frame?.linearCost ?? 0) }
    init(_ url: URL, _ options:Options, request:RLRequest=RLRequest(),source:Photo?=nil) {
        self.url=url;rendered=options
        let start = Date()
        if url.isRAW {
            var adjusted:RLFrame?
            if let source,source.url==url,source.rendered.canReExpose(as:options),let previous=source.frame {
                adjusted=request.adjust(previous,exposure:options.ev)
            }
            guard !request.isCancelled else {error="cancelled";return}
            let f = adjusted ?? request.decode(url.path,settings:options.settings)
            guard !request.isCancelled else {error="cancelled";return}
            if let decoded=f.image {
                image=decoded
                if f.linearCost>0 {frame=f}
                rows=f.rows
                systemRaw=f.systemRaw
                if systemRaw && !rows.contains(where:{$0.first=="相机"}) {
                    if let src=CGImageSourceCreateWithURL(url as CFURL,nil),
                       let info=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [String:Any] {
                        addMetadata(info,url)
                    }
                }
                engine=f.engine
                ms=f.ms
                gain=options.demosaic ? f.gain : 0
                hist=f.bins.withUnsafeBytes {Array($0.bindMemory(to:UInt32.self))}
                return
            }
            error=f.error
            guard url.supportsRawRecovery,
                  let preview=embeddedThumbnail(url,edge:12000,embeddedOnly:true),
                  !request.isCancelled else {return}
            // A camera preview is usable for culling but is not sensor data.
            previewOnly=true
            engine="相机内嵌预览"
            image=preview
            if let src=CGImageSourceCreateWithURL(url as CFURL,nil),
               let info=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [String:Any] {
                addMetadata(info,url)
            }
            sampleHistogram(preview)
            ms = -start.timeIntervalSinceNow*1000
            return
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
              let info = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [String:Any],
              let w = info["PixelWidth"] as? Int, let h = info["PixelHeight"] as? Int,
              w>0,h>0, Double(w)*Double(h)<200_000_000,
              let full = thumbnail(url,edge:max(w,h)) else {error="无法读取图片";return}
        image = full
        engine = "ImageIO · "+url.pathExtension.uppercased()
        addMetadata(info,url)
        sampleHistogram(full)
        ms = -start.timeIntervalSinceNow*1000
    }
    private func addMetadata(_ info:[String:Any],_ url:URL) {
        let exif = info["{Exif}"] as? [String:Any] ?? [:]
        let tiff = info["{TIFF}"] as? [String:Any] ?? [:]
        for (k,v) in [("相机",tiff["Model"]),("镜头",exif["LensModel"]),("拍摄时间",exif["DateTimeOriginal"]),("ISO",(exif["ISOSpeedRatings"] as? [Int])?.first)] {
            if let v { rows.append([k,String(describing:v)]) }
        }
        if let x=exif["FocalLength"] as? Double,x>0 {rows.append(["焦距",String(format:"%.4g mm",x)])}
        if let x=exif["FNumber"] as? Double,x>0 {rows.append(["光圈",String(format:"f/%.3g",x)])}
        if let x=exif["ExposureTime"] as? Double,x>0 {
            rows.append(["快门",x<0.5 ? String(format:"1/%.0f s",1/x) : String(format:"%.3g s",x)])
        }
        if let n=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize {
            rows.append(["大小",ByteCountFormatter.string(fromByteCount:Int64(n),countStyle:.file)])
        }
    }
    private func sampleHistogram(_ full:CGImage) {
        if let ctx = CGContext(data:nil,width:512,height:512,bitsPerComponent:8,bytesPerRow:2048,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),let ptr=ctx.data {
            ctx.draw(full,in:CGRect(x:0,y:0,width:512,height:512))
            hist=Array(repeating:0,count:1024)
            let bytes = ptr.assumingMemoryBound(to:UInt8.self)
            for i in stride(from:0,to:512*2048,by:4) {
                let r=Int(bytes[i]),g=Int(bytes[i+1]),b=Int(bytes[i+2])
                hist[r]+=1;hist[256+g]+=1;hist[512+b]+=1;hist[768+((r*77+g*150+b*29)>>8)]+=1
            }
        }
    }
}

final class Pipeline {
    let full = OperationQueue(), preview = OperationQueue(), thumbs = OperationQueue()
    let cache = NSCache<NSURL,Photo>(), small = NSCache<NSURL,NSImage>()
    private struct Job {
        let op:BlockOperation
        let request:RLRequest
        func cancel(){request.cancel();op.cancel()}
    }
    private var pending = [URL:Job]()
    var version = 0
    private let hardware=ProcessInfo.processInfo
    private var pressure:DispatchSourceMemoryPressure?
    private var constrained=false
    private var wide:Bool {
        !constrained && hardware.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue &&
        hardware.activeProcessorCount>=8 && hardware.physicalMemory>=15*1024*1024*1024
    }
    private func tune(){
        let limited=constrained || hardware.thermalState.rawValue>=ProcessInfo.ThermalState.serious.rawValue
        full.maxConcurrentOperationCount = limited ? 1 : (wide ? 3:2)
        thumbs.maxConcurrentOperationCount = limited ? 1 : min(5,max(2,hardware.activeProcessorCount/2))
        cache.totalCostLimit = limited ? 300_000_000 : min(Int(hardware.physicalMemory/10),2_500_000_000)
    }
    func offsets(frameCost:Int)->[Int] {
        tune()
        if full.maxConcurrentOperationCount==1 {return []}
        let count=cache.totalCostLimit/max(240_000_000,frameCost)
        return Array([1,-1,2,3].prefix(min(wide ? 4:2,max(0,count-1))))
    }
    init(){
        tune()
        let monitor=DispatchSource.makeMemoryPressureSource(eventMask:[.normal,.warning,.critical],queue:.main)
        pressure=monitor
        monitor.setEventHandler { [weak self] in
            guard let self,let flags=self.pressure?.data else{return}
            self.constrained = !flags.intersection([.warning,.critical]).isEmpty
            self.tune()
            if self.constrained {
                self.cache.removeAllObjects();self.small.removeAllObjects()
                for (key,job) in self.pending where job.op.queuePriority != .veryHigh {
                    job.cancel();self.pending[key]=nil
                }
            }
        }
        monitor.resume()
        full.qualityOfService = .userInitiated
        thumbs.qualityOfService = .utility
        preview.maxConcurrentOperationCount = 2
        preview.qualityOfService = .userInitiated
        cache.countLimit = 8
        small.totalCostLimit = 96*1024*1024
    }
    deinit {pressure?.cancel()}
    func clear(resetThumbs:Bool=true) {
        version+=1
        pending.values.forEach{$0.cancel()}
        full.cancelAllOperations(); preview.cancelAllOperations()
        if resetThumbs {thumbs.cancelAllOperations();small.removeAllObjects()}
        cache.removeAllObjects();pending.removeAll()
    }
    func load(_ urls:[URL],options:Options,source:Photo?=nil,done:@escaping(URL,Photo)->Void){
        for (key,job) in pending where !urls.contains(key) {
            job.cancel()
            pending[key]=nil
        }
        let id = version
        // Let one directional neighbour unpack while the foreground frame
        // develops on larger Macs. Delay the rest until the foreground finishes.
        var foreground:BlockOperation?
        var unpacked:BlockOperation?
        for (i,url) in urls.enumerated() {
            if let existing = cache.object(forKey:url as NSURL){if i==0{done(url,existing)};continue}
            if let job=pending[url] {
                if i==0 {foreground=job.op}
                job.op.queuePriority = i==0 ? .veryHigh : .low
                continue
            }
            let request=RLRequest()
            let op=BlockOperation()
            if i==0 {
                foreground=op
                if wide && url.isRAW && options.metal && urls.count>1 {
                    // The first neighbour can begin when the GPU takes over.
                    // On an unsupported file, cancellation or a system decode,
                    // release the dependency on completion instead.
                    let phase=BlockOperation {}
                    unpacked=phase
                    request.onUnpacked={phase.start()}
                    op.completionBlock={if !phase.isFinished {phase.start()}}
                }
            }else if let foreground {
                op.addDependency(i==1 ? unpacked ?? foreground:foreground)
            }
            let prior=i==0 ? source:nil
            op.queuePriority = i==0 ? .veryHigh : (i==1 ? .normal:.low)
            op.addExecutionBlock { [weak self,weak op] in
                guard op?.isCancelled == false else {return}
                let result = autoreleasepool { Photo(url,options,request:request,source:prior) }
                DispatchQueue.main.async {
                    guard let self,self.version==id,let op,!op.isCancelled,self.pending[url]?.op===op else{return}
                    self.pending[url]=nil
                    if result.image != nil && !result.previewOnly {self.cache.setObject(result,forKey:url as NSURL,cost:result.cost)}
                    done(url,result)
                }
            }
            pending[url]=Job(op:op,request:request);full.addOperation(op)
        }
    }
}
