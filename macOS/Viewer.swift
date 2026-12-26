// RawLens for macOS · Jingtian.W · GPL-3.0-only
import SwiftUI
import AppKit
import QuartzCore

struct FilmstripLayout {
    static let step:CGFloat=113
    let count:Int
    let width:CGFloat
    var total:CGFloat {max(width,CGFloat(count)*Self.step)}
    func centered(on index:Int)->CGFloat {
        min(total-width,max(0,((CGFloat(index)+0.5)*Self.step-width/2).rounded()))
    }
    func visible(at offset:CGFloat)->Range<Int> {
        let x=max(0,min(offset,total-width))
        let start=max(0,Int(floor(x/Self.step))-2)
        let end=min(count,Int(ceil((x+width)/Self.step))+2)
        return start..<end
    }
}

// Zoom is in physical display pixels per image pixel. Keep all geometry
// in view points except at this boundary, including on a second display.
struct PhotoGeometry {
    var size:CGSize
    var image:CGSize
    var backing:CGFloat
    var fit:CGFloat {min(size.width/image.width,size.height/image.height)*backing}
    var inspectionZoom:CGFloat {fit>=1 ? fit*2 : 1}
    // During an enlarged burst, a small camera JPEG should cover the same
    // field as the last full frame, including after a change of orientation.
    static func temporarySize(_ pixels:CGSize,reference:CGSize)->CGSize {
        let edge=max(reference.width,reference.height),small=max(pixels.width,pixels.height)
        guard small>0,edge>small else{return pixels}
        let factor=edge/small
        return CGSize(width:(pixels.width*factor).rounded(),height:(pixels.height*factor).rounded())
    }
    func limit(_ requested:CGFloat?)->CGFloat? {
        guard let value=requested, value.isFinite, value>fit+1e-7 else{return nil}
        return min(value,max(16,fit*2))
    }
    func rect(_ zoom:CGFloat?,_ center:CGPoint)->CGRect {
        let k=(limit(zoom) ?? fit)/backing
        func origin(_ n:CGFloat,_ available:CGFloat,_ c:CGFloat)->CGFloat {
            let x=n<=available ? (available-n)/2 : min(0,max(available-n,available/2-c*n))
            return abs(k*backing-1)<1e-7 ? (x*backing).rounded()/backing : x
        }
        let w=image.width*k,h=image.height*k
        return CGRect(x:origin(w,size.width,center.x),y:origin(h,size.height,center.y),width:w,height:h)
    }
    // View space is bottom-up. CGImage crops are in top-down pixels.
    func detailArea(_ r:CGRect,padding:CGFloat=96)->(layer:CGRect,crop:CGRect)? {
        guard r.width>0,r.height>0 else{return nil}
        let visible=CGRect(origin:.zero,size:size).intersection(r)
        guard !visible.isEmpty else{return nil}
        let k=image.width/r.width
        let region=CGRect(x:(visible.minX-r.minX)*k,y:(visible.minY-r.minY)*k,
                          width:visible.width*k,height:visible.height*k)
            .insetBy(dx:-padding,dy:-padding).integral.intersection(CGRect(origin:.zero,size:image))
        return (region,CGRect(x:region.minX,y:image.height-region.maxY,width:region.width,height:region.height))
    }
    func focusRect(_ region:CGRect,scale:CGFloat)->CGRect{
        // Focus metadata is top-down. Overlay paths are in photo-layer pixels.
        let marker=20/max(scale,0.0001)
        let w=region.width==0 ? marker:region.width*image.width
        let h=region.height==0 ? marker:region.height*image.height
        return CGRect(x:region.midX*image.width-w/2,y:(1-region.midY)*image.height-h/2,
                      width:w,height:h).intersection(CGRect(origin:.zero,size:image))
    }
    func anchor(from old:CGRect,at point:CGPoint,to zoom:CGFloat?)->CGPoint{
        guard zoom != nil,old.width>0,old.height>0 else{return CGPoint(x:0.5,y:0.5)}
        let p=CGPoint(x:min(old.maxX,max(point.x,old.minX)),y:min(old.maxY,max(point.y,old.minY)))
        let next=rect(zoom,.zero)
        let c=CGPoint(x:(p.x-old.minX)/old.width+(size.width/2-p.x)/next.width,
                      y:(p.y-old.minY)/old.height+(size.height/2-p.y)/next.height)
        return constrained(zoom,c)
    }
    func constrained(_ zoom:CGFloat?,_ c:CGPoint)->CGPoint{
        let r=rect(zoom,c)
        return CGPoint(x:(size.width/2-r.minX)/r.width,y:(size.height/2-r.minY)/r.height)
    }
}

final class Viewport:NSView {
    private let photoLayer=CALayer()
    private let detailLayer=CALayer()
    private let ring=CAShapeLayer(),outline=CAShapeLayer()
    private var regions=[CGRect]()
    private var markerScale:CGFloat=0
    private var pendingFocus:CGPoint?
    private var proxy:CGImage?
    private var displayed:CGImage?
    private var detailWork:BlockOperation?
    private var detailID:UInt=0
    private var requestedArea:CGRect?
    private let detailQueue=OperationQueue()
    var requestDetail:(()->Void)?
    private var lastFile:URL?
    private var lastSwap:CFTimeInterval=0
    private(set) var picture:CGImage?
    private var preview=false
    private var previewRatio:CGFloat?
    private var fullSize=CGSize.zero
    private var canvas=CGSize.zero
    private var pendingInspection:CGPoint?
    func cancelInspection(){
        pendingInspection=nil;pendingFocus=nil;previewRatio=nil;cancelDetail()
        photoLayer.removeAllAnimations()
    }
    private(set) var zoom:CGFloat?
    private var center=CGPoint(x:0.5,y:0.5)
    weak var readout:NSTextField? { didSet { updateLabel() } }
    private var geometry:PhotoGeometry? {
        guard picture != nil,canvas.width>0,canvas.height>0,bounds.width>0,bounds.height>0 else{return nil}
        return PhotoGeometry(size:bounds.size,image:canvas,backing:window?.backingScaleFactor ?? 2)
    }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        if #available(macOS 14.0,*) { clipsToBounds=true }
        layer?.masksToBounds=true
        layer?.backgroundColor=CGColor(gray:0.043,alpha:1)
        photoLayer.anchorPoint = .zero
        photoLayer.minificationFilter = .trilinear
        photoLayer.magnificationFilter = .linear
        layer?.addSublayer(photoLayer)
        detailLayer.minificationFilter = .linear
        detailLayer.magnificationFilter = .linear
        photoLayer.addSublayer(detailLayer)
        detailQueue.maxConcurrentOperationCount=1
        detailQueue.qualityOfService = .userInitiated
        outline.strokeColor=CGColor(gray:0,alpha:0.86)
        ring.strokeColor=CGColor(red:1,green:0.29,blue:0.18,alpha:1)
        for shape in [outline,ring] {
            shape.fillColor=nil
            shape.lineJoin = .round
            photoLayer.addSublayer(shape)
        }
        setAccessibilityRole(.image)
        setAccessibilityLabel("照片预览")
    }
    required init?(coder:NSCoder){fatalError()}
    func show(_ image:CGImage?,preview:Bool=false,file:URL?=nil,proxy:CGImage?=nil,focus:[CGRect]=[]){
        if regions != focus {regions=focus;markerScale=0}
        if picture === image && self.preview==preview && file==lastFile && self.proxy===proxy {
            if markerScale==0 && (!focus.isEmpty || ring.path != nil) {position()}
            return
        }
        self.proxy=proxy;markerScale=0
        let now=CACurrentMediaTime()
        let changed=lastFile != file
        let dissolve=changed && focus.isEmpty && image != nil && picture != nil && zoom == nil &&
            now-lastSwap>0.11 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if changed {lastSwap=now}
        lastFile=file
        photoLayer.removeAnimation(forKey:"inspection")
        if changed || image == nil {photoLayer.removeAnimation(forKey:"photo")}
        cancelDetail()
        picture=image;self.preview=preview
        if let image {
            let pixels=CGSize(width:image.width,height:image.height)
            if !preview {fullSize=pixels}
            canvas=preview && zoom != nil ? PhotoGeometry.temporarySize(pixels,reference:fullSize):pixels
        }else{
            canvas = .zero
            if file==nil {fullSize = .zero}
        }
        // A gesture on a thumbnail must keep its field of view when the
        // full-resolution image arrives, even if the two pixel sizes differ.
        if let ratio=previewRatio,let g=geometry {zoom=g.limit(g.fit*ratio)}
        if !preview || image==nil {previewRatio=nil}
        CATransaction.begin();CATransaction.setDisableActions(true)
        detailLayer.contents=nil
        if dissolve {
            let fade=CATransition()
            fade.type = .fade;fade.duration=0.145
            fade.timingFunction=CAMediaTimingFunction(controlPoints:0.19,0.72,0.25,1)
            photoLayer.add(fade,forKey:"photo")
        }
        if image != nil {
            photoLayer.bounds=CGRect(origin:.zero,size:canvas)
        }else{
            displayed=nil;photoLayer.contents=nil;outline.path=nil;ring.path=nil
        }
        position()
        CATransaction.commit()
        if !preview,let target=pendingFocus,geometry != nil {inspect(target)}
        else if !preview,let p=pendingInspection,let g=geometry {
            pendingInspection=nil
            setZoom(g.inspectionZoom,at:p)
        }
        window?.invalidateCursorRects(for:self)
    }
    override func layout(){super.layout();position()}
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();position()}
    override func viewDidMoveToWindow(){super.viewDidMoveToWindow();position()}
    private func updateLabel(){
        guard let readout else{return}
        let text=geometry.map{String(format:"%.0f%%",($0.limit(zoom) ?? $0.fit)*100)} ?? "—"
        if readout.stringValue != text {readout.stringValue=text}
    }
    // No draw(_:), re-decoding, or observable session updates during gestures.
    private func position(animated:Bool=false){
        guard let g=geometry else{updateLabel();return}
        if !preview {
            zoom=g.limit(zoom)
            center=g.constrained(zoom,center)
        }
        let r=g.rect(zoom,center)
        let k=r.width/g.image.width
        CATransaction.begin();CATransaction.setDisableActions(true)
        let previous=animated ? (photoLayer.presentation() ?? photoLayer) : photoLayer
        let fromPosition=previous.position,fromTransform=previous.transform
        layer?.masksToBounds=true
        photoLayer.position=r.origin
        photoLayer.setAffineTransform(CGAffineTransform(scaleX:k,y:k))
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Identical timing keeps the focus point fixed throughout the move.
            let pan=CABasicAnimation(keyPath:"position")
            pan.fromValue=NSValue(point:fromPosition);pan.toValue=NSValue(point:r.origin)
            let scale=CABasicAnimation(keyPath:"transform")
            scale.fromValue=NSValue(caTransform3D:fromTransform)
            scale.toValue=NSValue(caTransform3D:photoLayer.transform)
            let group=CAAnimationGroup()
            group.duration=0.235
            pan.duration=group.duration;scale.duration=group.duration
            group.animations=[pan,scale]
            group.timingFunction=CAMediaTimingFunction(controlPoints:0.20,0.72,0.24,1)
            photoLayer.add(group,forKey:"inspection")
        }
        // Keep a lightweight base texture in motion. Resolve only the visible
        // pixels once the gesture settles. Work never blocks the main thread.
        refreshFocus(scale:k,geometry:g)
        let density=k*g.backing
        let proxyUsable=proxy.map{g.fit<=CGFloat($0.width)/g.image.width} ?? false
        let detail=(proxyUsable && !preview && zoom != nil && max(g.image.width,g.image.height)>4096 &&
            density>0.50) ? g.detailArea(r,padding:192):nil
        let huge=detail.map{$0.crop.width*$0.crop.height>18_000_000} ?? false
        let base=(proxyUsable && !huge) ? proxy:picture
        if displayed !== base {
            displayed=base
            photoLayer.contents=base
        }
        if !huge,let area=detail,let picture {
            let viewport=area.layer.insetBy(dx:min(128,area.layer.width/4),dy:min(128,area.layer.height/4))
            if detailLayer.contents != nil && detailLayer.frame.contains(viewport) {
                cancelDetail()
            }else if requestedArea != area.layer {
                cancelDetail()
                let ticket=detailID
                requestedArea=area.layer
                let job=BlockOperation()
                job.addExecutionBlock { [weak self,weak job] in
                    guard job?.isCancelled==false else{return}
                    let crop=autoreleasepool{picture.cropping(to:area.crop)}
                    guard job?.isCancelled==false else{return}
                    DispatchQueue.main.async {
                        guard let self,self.detailID==ticket,self.picture===picture else{return}
                        self.detailWork=nil;self.requestedArea=nil
                        guard let crop else{return}
                        CATransaction.begin();CATransaction.setDisableActions(true)
                        self.detailLayer.frame=area.layer
                        self.detailLayer.contents=crop
                        CATransaction.commit()
                    }
                }
                detailWork=job
                DispatchQueue.main.asyncAfter(deadline:.now()+(animated ? 0.14:0.026)){ [weak self,weak job] in
                    guard let self,let job,self.detailID==ticket,!job.isCancelled else{return}
                    self.detailQueue.addOperation(job)
                }
            }
        }else{cancelDetail();detailLayer.contents=nil}
        CATransaction.commit()
        updateLabel()
    }
    private func cancelDetail(){
        detailID &+= 1
        detailWork?.cancel();detailWork=nil;requestedArea=nil
    }
    private func refreshFocus(scale:CGFloat,geometry:PhotoGeometry){
        guard !regions.isEmpty else{
            if ring.path != nil {ring.path=nil;outline.path=nil}
            return
        }
        guard scale>0,markerScale != scale else{return}
        markerScale=scale
        let path=CGMutablePath()
        for region in regions {
            let rect=geometry.focusRect(region,scale:scale)
            if !rect.isEmpty {path.addRect(rect)}
        }
        for shape in [outline,ring] {
            shape.frame=photoLayer.bounds
            shape.path=path
            shape.lineWidth=(shape===ring ? 1.7:3.6)/scale
        }
    }
    func inspectFocus(_ region:CGRect){
        let target=CGPoint(x:region.midX,y:1-region.midY)
        if preview || geometry==nil {
            // Start panning immediately on an available camera rendition.
            // Resolve the exact 1:1 geometry when sensor pixels arrive.
            if preview,geometry != nil {inspect(target)}
            pendingFocus=target
            requestDetail?()
        }else{inspect(target)}
    }
    private func inspect(_ target:CGPoint) {
        guard let g=geometry else{return}
        pendingFocus=nil;pendingInspection=nil;previewRatio=nil
        zoom=g.inspectionZoom
        center=g.constrained(zoom,target)
        position(animated:true)
        modifierChanged()
    }
    func toggleZoom(at point:CGPoint?=nil){
        if zoom != nil || pendingInspection != nil || pendingFocus != nil {setZoom(nil);return}
        guard let g=geometry,!preview else{
            pendingInspection=point ?? CGPoint(x:bounds.midX,y:bounds.midY)
            requestDetail?()
            return
        }
        setZoom(g.inspectionZoom,at:point)
    }
    func setZoom(_ value:CGFloat?,at point:CGPoint?=nil,animated:Bool=true){
        pendingInspection=nil;pendingFocus=nil
        if !animated {photoLayer.removeAnimation(forKey:"inspection")}
        let wasFit=zoom==nil
        guard let g=geometry else {zoom=value;center=CGPoint(x:0.5,y:0.5);return}
        previewRatio=nil
        let old=g.rect(zoom,center)
        zoom=g.limit(value)
        center=g.anchor(from:old,at:point ?? CGPoint(x:bounds.midX,y:bounds.midY),to:zoom)
        position(animated:animated)
        if wasFit != (zoom==nil) {modifierChanged()}
    }
    func step(_ mult:CGFloat,at point:CGPoint?=nil,animated:Bool=true){
        guard let g=geometry,mult.isFinite,mult>0 else{return}
        let next=(g.limit(zoom) ?? g.fit)*mult
        if zoom==nil && next<=g.fit {return}
        setZoom(next,at:point,animated:animated)
        if preview {previewRatio=zoom.map{$0/g.fit}}
    }
    private static func lens(_ out:Bool)->NSCursor {
        if #available(macOS 15.0,*) {return out ? .zoomOut : .zoomIn}
        let img=NSImage(size:NSSize(width:26,height:26),flipped:false){ _ in
            let path=NSBezierPath(ovalIn:NSRect(x:3,y:7,width:16,height:16))
            path.move(to:NSPoint(x:17,y:9));path.line(to:NSPoint(x:24,y:2))
            path.move(to:NSPoint(x:7,y:15));path.line(to:NSPoint(x:15,y:15))
            if !out{path.move(to:NSPoint(x:11,y:11));path.line(to:NSPoint(x:11,y:19))}
            NSColor.white.setStroke();path.lineWidth=4;path.stroke();NSColor.black.setStroke();path.lineWidth=2;path.stroke()
            return true
        }
        return NSCursor(image:img,hotSpot:NSPoint(x:11,y:11))
    }
    private static let plus=lens(false),minus=lens(true)
    private var cursor:NSCursor{zoom != nil || NSEvent.modifierFlags.contains(.option) ? Self.minus:Self.plus}
    override func resetCursorRects(){
        super.resetCursorRects()
        if picture != nil {addCursorRect(visibleRect,cursor:cursor)}
    }
    private var tracking:NSTrackingArea?
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let tracking{removeTrackingArea(tracking)}
        let t=NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInKeyWindow,.cursorUpdate,.mouseEnteredAndExited,.mouseMoved],owner:self)
        addTrackingArea(t);tracking=t
    }
    override func cursorUpdate(with event:NSEvent){if picture != nil {cursor.set()}}
    override func mouseEntered(with event:NSEvent){if picture != nil {cursor.set()}}
    override func mouseMoved(with event:NSEvent){if picture != nil && NSCursor.current != cursor {cursor.set()}}
    override func mouseExited(with event:NSEvent){NSCursor.arrow.set()}
    func modifierChanged(){
        if let win=window, picture != nil,visibleRect.contains(convert(win.mouseLocationOutsideOfEventStream,from:nil)){
            win.invalidateCursorRects(for:self);cursor.set()
        }
    }
    private var start=CGPoint.zero,previous=CGPoint.zero,dragged=false
    private func local(_ event:NSEvent)->CGPoint{convert(event.locationInWindow,from:nil)}
    override func mouseDown(with event:NSEvent){
        start=local(event);previous=start;dragged=false
    }
    override func mouseUp(with event:NSEvent){
        let p=local(event)
        defer{if bounds.contains(p){cursor.set()}else{NSCursor.arrow.set()}}
        guard !dragged,bounds.contains(p),event.clickCount==1 else{return}
        if event.modifierFlags.contains(.option){setZoom(nil)}
        else {toggleZoom(at:p)}
    }
    override func rightMouseDown(with event:NSEvent){Self.minus.set();setZoom(nil)}
    override func rightMouseUp(with event:NSEvent){cursor.set()}
    override func mouseDragged(with event:NSEvent){
        let p=local(event)
        if !dragged && hypot(p.x-start.x,p.y-start.y)<3{return}
        dragged=true
        guard let g=geometry,zoom != nil else{return}
        NSCursor.closedHand.set()
        pendingFocus=nil;pendingInspection=nil
        let r=g.rect(zoom,center)
        center.x-=(p.x-previous.x)/r.width;center.y-=(p.y-previous.y)/r.height
        previous=p;photoLayer.removeAnimation(forKey:"inspection");position()
    }
    override func magnify(with event:NSEvent){step(max(0.05,1+event.magnification),at:local(event),animated:false)}
    override func smartMagnify(with event:NSEvent){toggleZoom(at:local(event))}
    override func scrollWheel(with event:NSEvent){
        guard event.scrollingDeltaY != 0 else{return}
        let delta=event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 0.006 : 0.14)
        step(exp(max(-0.6,min(0.6,delta))),at:local(event),animated:!event.hasPreciseScrollingDeltas)
    }
}
struct ZoomReadout:NSViewRepresentable {
    let viewport:Viewport
    func makeNSView(context:Context)->NSTextField{
        let v=NSTextField(labelWithString:"—")
        v.alignment = .center;v.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
        v.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        viewport.readout=v;return v
    }
    func updateNSView(_ v:NSTextField,context:Context){}
}
struct Viewer:NSViewRepresentable {
    let viewport:Viewport
    let image:CGImage?
    let preview:Bool
    let file:URL?
    let proxy:CGImage?
    let focus:[CGRect]
    func makeNSView(context:Context)->Viewport { viewport }
    func updateNSView(_ v:Viewport,context:Context){v.show(image,preview:preview,file:file,proxy:proxy,focus:focus)}
}

// Fixed geometry permits O(1) jumps between arbitrary rows, including via the scroller.
struct GridLayout:Equatable {
    let width:CGFloat,columns:Int,cell:CGFloat,pitch:CGFloat,count:Int
    init(width:CGFloat,minimum:Int,count:Int) {
        self.width=width;self.count=count
        columns=max(1,Int((width-24)/CGFloat(minimum+12)))
        cell=max(1,floor((width-24)/CGFloat(columns))-12)
        pitch=round(cell/1.5)+62
    }
    var height:CGFloat {36+CGFloat((count+columns-1)/columns)*pitch}
    func frame(_ index:Int)->CGRect {
        CGRect(x:18+CGFloat(index%columns)*(cell+12),y:18+CGFloat(index/columns)*pitch,width:cell,height:pitch-17)
    }
    func range(_ visible:CGRect,extra:Int=0)->Range<Int> {
        let first=max(0,Int(floor((visible.minY-18)/pitch))-extra)
        let last=max(first,Int(ceil((visible.maxY-18)/pitch))+extra)
        return min(first*columns,count)..<min(last*columns,count)
    }
}
