import SwiftUI
import AppKit

final class Viewport: NSView {
    var picture: CGImage? { didSet { needsDisplay=true } }
    var zoom: CGFloat? = nil
    var center = CGPoint(x:0.5,y:0.5)
    var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    var factor: CGFloat {
        if let zoom {return zoom / scale}
        guard let picture else {return 1}
        return min(bounds.width/CGFloat(picture.width),bounds.height/CGFloat(picture.height))
    }
    var region: CGRect {
        guard let picture else {return .zero}
        let w = CGFloat(picture.width)*factor, h = CGFloat(picture.height)*factor
        func origin(_ length:CGFloat,_ size:CGFloat,_ c:CGFloat) -> CGFloat {
            let x = length<size ? (size-length)/2 : min(0,max(size-length,size/2-c*length))
            return (x*scale).rounded()/scale
        }
        return CGRect(x:origin(w,bounds.width,center.x),y:origin(h,bounds.height,center.y),width:w,height:h)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else {return}
        cg.setFillColor(CGColor(gray:0.055,alpha:1)); cg.fill(bounds)
        if let picture {
            cg.interpolationQuality = (zoom ?? 0) >= 1 ? .none : .high
            cg.draw(picture,in:region)
        }
    }
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();needsDisplay=true}
    func setZoom(_ value:CGFloat?, at point:CGPoint?=nil) {
        let rect=region
        let p=point ?? CGPoint(x:bounds.midX,y:bounds.midY)
        zoom=value.map { max(0.015625,min($0,16)) }
        if zoom == nil { center=CGPoint(x:0.5,y:0.5) }
        else if rect.width>0 && rect.height>0 {
            center=CGPoint(x:(p.x-rect.minX)/rect.width+(bounds.midX-p.x)/region.width,
                           y:(p.y-rect.minY)/rect.height+(bounds.midY-p.y)/region.height)
            constrain()
        }
        needsDisplay=true
        changed?(zoom)
    }
    var changed:((CGFloat?)->Void)?
    func constrain() {
        let r=region
        if r.width>0 && r.height>0 {
            center = CGPoint(x:(bounds.midX-r.minX)/r.width,y:(bounds.midY-r.minY)/r.height)
        }
    }
    func step(_ mult:CGFloat,at point:CGPoint?=nil){setZoom(factor*scale*mult,at:point)}
    override func mouseDown(with event:NSEvent){
        if event.clickCount==2 { setZoom(zoom==nil ? 1 : nil,at:convert(event.locationInWindow,from:nil)) }
        else if zoom != nil {NSCursor.closedHand.set()}
    }
    override func mouseUp(with event:NSEvent){ NSCursor.arrow.set() }
    override func mouseDragged(with event:NSEvent){
        let r=region
        guard zoom != nil,r.width>0,r.height>0 else {return}
        center.x -= event.deltaX/r.width;center.y += event.deltaY/r.height
        constrain();needsDisplay=true
    }
    override func magnify(with event:NSEvent){step(1+event.magnification,at:convert(event.locationInWindow,from:nil))}
    override func scrollWheel(with event:NSEvent){
        let delta=event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 0.009 : 0.14)
        step(exp(max(-0.8,min(0.8,delta))),at:convert(event.locationInWindow,from:nil))
    }
}
struct Viewer:NSViewRepresentable {
    let viewport:Viewport
    let image:CGImage?
    func makeNSView(context:Context)->Viewport { viewport.wantsLayer=true;viewport.layerContentsRedrawPolicy = .duringViewResize;return viewport }
    func updateNSView(_ v:Viewport,context:Context){if v.picture !== image {v.picture=image}}
}
