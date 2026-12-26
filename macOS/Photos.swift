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
        let key=photo.path
        var mark=values[key] ?? Mark()
        if mark.stars==0 && !cleared.contains(key) {mark.stars=ratings[photo]?.stars ?? 0}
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
// Read the camera rendition directly for the strip, grid, and transient view.
// A full RAW render, export or high-resolution fallback still uses the decoder.
private func sonyPreview(_ url:URL,edge:Int,tinyOnly:Bool=false)->CGImage? {
    guard (1...1900).contains(edge) else{return nil}
    return SonyDirectory.read(url) { info,file -> CGImage? in
        guard let region=info.jpeg else{return nil}
        let bytes:Data
        if edge<=160,let tiny=try info.tinyJPEG(file) {
            bytes=tiny
        }else{
            guard !tinyOnly else{return nil}
            try file.seek(toOffset:UInt64(region.lowerBound))
            guard let data=try file.read(upToCount:region.count),data.count==region.count else{return nil}
            bytes=data
        }
        guard bytes.starts(with:[0xff,0xd8,0xff]),
              let src=CGImageSourceCreateWithData(bytes as CFData,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              (min(edge,1500)...8192).contains(max(w,h)),min(w,h)>=min(edge,1500)/4 else{return nil}
        let opts:[CFString:Any] = [kCGImageSourceThumbnailMaxPixelSize:edge,
                                 kCGImageSourceCreateThumbnailFromImageAlways:true,
                                 kCGImageSourceShouldCacheImmediately:true]
        guard let image=CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary) else{return nil}
        if info.orientation==1 {return image}
        let width=info.orientation==3 ? image.width:image.height
        let height=info.orientation==3 ? image.height:image.width
        guard let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                                space:image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return nil}
        ctx.translateBy(x:CGFloat(width)/2,y:CGFloat(height)/2)
        ctx.rotate(by:info.orientation==3 ? .pi : info.orientation==6 ? -.pi/2 : .pi/2)
        ctx.draw(image,in:CGRect(x:-CGFloat(image.width)/2,y:-CGFloat(image.height)/2,width:CGFloat(image.width),height:CGFloat(image.height)))
        return ctx.makeImage()
    }
}

func gridPreview(_ url:URL,speculative:Bool=false)->CGImage? {
    if let image=sonyPreview(url,edge:160,tinyOnly:speculative){return image}
    // Do not launch a full sensor decode for a row the user may scroll past.
    return speculative ? nil : embeddedThumbnail(url,edge:160,embeddedOnly:url.isRAW)
}
func thumbnail(_ url:URL,edge:Int) -> CGImage? {
    if let cg=sonyPreview(url,edge:edge){return cg}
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
    private(set) var fitImage:CGImage?
    private(set) var focusAreas=[CGRect]()
    private(set) var previewOnly=false, systemRaw=false
    var rows = [[String]](), hist = [UInt32]()
    var engine = "", error = ""
    var ms = 0.0, gain: Float = 0
    let url:URL
    let rendered:Options
    private(set) var frame:RLFrame?
    var cost:Int { (image?.bytesPerRow ?? 0) * (image?.height ?? 0) + Int(frame?.linearCost ?? 0) + (fitImage?.bytesPerRow ?? 0)*(fitImage?.height ?? 0) }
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
                image=decoded;fitImage=f.fitImage
                focusAreas=f.focusAreas.map(\.rectValue)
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
    // Dropping an evicted Metal frame can release several hundred MB.
    // Keep the last cache reference off the main run loop.
    deinit {
        if Thread.isMainThread, cost >= 16_000_000 {
            let storage=(frame,image,fitImage)
            DispatchQueue.global(qos:.utility).async {withExtendedLifetime(storage) {}}
        }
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
    let gridImages=NSCache<NSURL,CGImage>()
    let cache = NSCache<NSURL,Photo>(), small = NSCache<NSURL,NSImage>()
    // Main-thread subscriptions. A cell can disappear during a mode change
    // without cancelling a second cell's request for the same photo.
    private final class ThumbnailJob {
        let op=BlockOperation()
        let edge:Int
        var clients=[UUID:(NSImage)->Void]()
        init(_ edge:Int){self.edge=edge}
    }
    private var thumbnails=[URL:ThumbnailJob]()
    func subscribe(_ url:URL,tile:Bool,client:UUID,show:@escaping(NSImage)->Void) {
        let key=url as NSURL
        if let image=small.object(forKey:key) {
            show(image)
            if !tile || max(image.size.width,image.size.height)>=320 {return}
        }
        let edge=tile ? 464:290
        if let current=thumbnails[url],current.edge>=edge {
            current.clients[client]=show
            return
        }
        let job=ThumbnailJob(edge)
        if let previous=thumbnails[url] {
            previous.op.cancel()
            job.clients=previous.clients
        }
        job.clients[client]=show
        thumbnails[url]=job
        let rendition=cachedPreview(url)
        job.op.addExecutionBlock { [weak self,weak job] in
            guard job?.op.isCancelled==false else{return}
            let cg=autoreleasepool{rendition.flatMap{resized($0,edge:edge)} ?? thumbnail(url,edge:edge)}
            guard job?.op.isCancelled==false else{return}
            DispatchQueue.main.async {
                guard let self,let job,self.thumbnails[url]===job else{return}
                self.thumbnails[url]=nil
                guard let cg else{return}
                let image=NSImage(cgImage:cg,size:.zero)
                self.small.setObject(image,forKey:key,cost:cg.bytesPerRow*cg.height)
                for show in job.clients.values {show(image)}
            }
        }
        thumbs.addOperation(job.op)
    }
    func unsubscribe(_ url:URL,client:UUID){
        guard let job=thumbnails[url] else{return}
        job.clients[client]=nil
        if job.clients.isEmpty {
            thumbnails[url]=nil
            job.op.cancel()
        }
    }
    // Previews are camera renditions, independent of the RAW controls.
    // Keep one main-thread owner per URL, including across reversals.
    private let renditions=NSCache<NSURL,CGImage>()
    private var previewJobs=[URL:BlockOperation]()
    private var wantedPreview:URL?
    private var deliver:((CGImage)->Void)?
    func cachedPreview(_ url:URL)->CGImage? { renditions.object(forKey:url as NSURL) }
    func stopPreviews(){
        wantedPreview=nil;deliver=nil
        previewJobs.values.forEach{$0.cancel()}
        previewJobs.removeAll()
    }
    func finished(_ url:URL) {
        if wantedPreview==url {wantedPreview=nil;deliver=nil}
        previewJobs.removeValue(forKey:url)?.cancel()
    }
    func planPreviews(_ list:[URL],index:Int,direction:Int,rapid:Bool,enabled:Bool,
                      needsImage:Bool,show:@escaping(CGImage)->Void){
        guard list.indices.contains(index) else{stopPreviews();return}
        let current=list[index]
        wantedPreview=needsImage ? current:nil
        deliver=needsImage ? show:nil
        var targets=needsImage ? [current]:[]
        if enabled && !constrained && hardware.thermalState.rawValue<ProcessInfo.ThermalState.serious.rawValue {
            let order=rapid ? [1,2,3,-1,4,5,-2]:[1,-1,2,3]
            for distance in order.prefix(wide ? order.count:3) {
                let offset=index+distance*direction
                if list.indices.contains(offset) {targets.append(list[offset])}
            }
        }
        let missing=targets.filter{cachedPreview($0)==nil && cache.object(forKey:$0 as NSURL)==nil}
        for (url,op) in previewJobs where !missing.contains(url) {
            op.cancel();previewJobs[url]=nil
        }
        if needsImage,let hit=cachedPreview(current){show(hit);deliver=nil;wantedPreview=nil}
        for (place,url) in missing.enumerated(){
            let priority:Operation.QueuePriority=url==current ? .veryHigh:(place<2 ? .normal:.low)
            if let op=previewJobs[url] {op.queuePriority=priority;continue}
            let op=BlockOperation()
            op.queuePriority=priority
            previewJobs[url]=op
            op.addExecutionBlock { [weak self,weak op] in
                guard op?.isCancelled==false else{return}
                let result=autoreleasepool {thumbnail(url,edge:1900)}
                guard op?.isCancelled==false else{return}
                DispatchQueue.main.async {
                    guard let self,let op,self.previewJobs[url]===op else{return}
                    self.previewJobs[url]=nil
                    guard let result else{return}
                    self.renditions.setObject(result,forKey:url as NSURL,cost:result.bytesPerRow*result.height)
                    if self.wantedPreview==url {
                        let callback=self.deliver
                        self.deliver=nil;self.wantedPreview=nil
                        callback?(result)
                    }
                }
            }
            preview.addOperation(op)
        }
    }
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
        preview.maxConcurrentOperationCount = limited ? 1:(wide ? 3:2)
        renditions.totalCostLimit = limited ? 18_000_000:min(160_000_000,Int(hardware.physicalMemory/110))
        renditions.countLimit = limited ? 2:18
        gridImages.totalCostLimit = limited ? 12*1024*1024:112*1024*1024
        small.totalCostLimit = limited ? 24*1024*1024:96*1024*1024
        cache.totalCostLimit = limited ? 300_000_000 : min(Int(hardware.physicalMemory/10),2_500_000_000)
    }
    func offsets(frameCost:Int)->[Int] {
        tune()
        if full.maxConcurrentOperationCount==1 {return []}
        // Do not launch a burst of unknown-size RAW decodes on folder entry.
        // The cheaper preview window covers fast motion and reverse navigation.
        let cost=frameCost>0 ? frameCost:600_000_000
        let available=max(0,cache.totalCostLimit/cost-1)
        return Array([1,-1,2].prefix(min(available,wide && frameCost>0 ? 2:1)))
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
                self.gridImages.removeAllObjects();self.cache.removeAllObjects();self.small.removeAllObjects();self.renditions.removeAllObjects()
                for (url,op) in self.previewJobs where url != self.wantedPreview {
                    op.cancel();self.previewJobs[url]=nil
                }
                for (key,job) in self.pending where job.op.queuePriority != .veryHigh {
                    job.cancel();self.pending[key]=nil
                }
            }
        }
        monitor.resume()
        full.qualityOfService = .userInitiated
        thumbs.qualityOfService = .utility
        preview.qualityOfService = .userInitiated
        cache.countLimit = 8
    }
    deinit {pressure?.cancel()}
    func clear(resetThumbs:Bool=true) {
        version+=1
        pending.values.forEach{$0.cancel()}
        full.cancelAllOperations();stopPreviews()
        if resetThumbs {gridImages.removeAllObjects();renditions.removeAllObjects();thumbs.cancelAllOperations();thumbnails.removeAll();small.removeAllObjects()}
        cache.removeAllObjects();pending.removeAll()
    }
    func cancelExcept(_ url:URL?=nil){
        for (key,job) in pending {
            if key==url {job.op.queuePriority = .veryHigh}
            else {job.cancel();pending[key]=nil}
        }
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
            // Only one speculative full image can be in flight. Promote it
            // directly if it becomes the active frame.
            if i>1,let previous=pending[urls[i-1]] {op.addDependency(previous.op)}
            let prior=i==0 ? source:nil
            op.queuePriority = i==0 ? .veryHigh : (i==1 ? .normal:.low)
            op.addExecutionBlock { [weak self,weak op] in
                guard op?.isCancelled == false else {return}
                let result = autoreleasepool { Photo(url,options,request:request,source:prior) }
                guard op?.isCancelled==false else{return}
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
