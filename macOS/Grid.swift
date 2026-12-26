// RawLens for macOS, GPL-3.0-only.
import SwiftUI

struct FolderGrid:View {
    @ObservedObject var s:Session
    var body:some View {
        GridBridge(session:s).background(base)
            .overlay{if s.list.isEmpty {Text(s.scanning ? "正在读取评分…":"没有符合条件的照片").foregroundStyle(.secondary)}}
    }
}

private struct GridBridge:NSViewRepresentable {
    @ObservedObject var session:Session
    func makeNSView(context:Context)->GridScroll {GridScroll(session)}
    func updateNSView(_ view:GridScroll,context:Context){view.refresh()}
    static func dismantleNSView(_ view:GridScroll,coordinator:()){view.stop()}
}

private final class GridDocument:NSView { override var isFlipped:Bool {true} }

// A fixed pitch lets the clip view jump directly to any row. Reuse the same
// buttons across jumps and never instantiate controls for the rest of the list.
private final class GridScroll:NSScrollView {
    private let s:Session,canvas=GridDocument(),workers=OperationQueue()
    private var layoutInfo:GridLayout?
    private var cells=[Int:GridTile](),pool=[GridTile]()
    private var showing=0..<0,revision = -1,lastSize=0
    private var settled:Timer?,tick:Timer?
    private var warming:BlockOperation?
    private var stopped=false
    init(_ session:Session) {
        s=session
        super.init(frame:.zero)
        workers.qualityOfService = .userInitiated
        drawsBackground=false;hasVerticalScroller=true;scrollerStyle = .legacy
        hasHorizontalScroller=false;automaticallyAdjustsContentInsets=false
        documentView=canvas
        contentView.postsBoundsChangedNotifications=true
        NotificationCenter.default.addObserver(self,selector:#selector(moved),name:NSView.boundsDidChangeNotification,object:contentView)
    }
    required init?(coder:NSCoder){fatalError()}
    override func layout(){
        super.layout()
        if layoutInfo?.width != contentView.bounds.width || lastSize != s.tileSize {
            refresh()
        }else{updateRows()}
    }
    func refresh(){
        guard !stopped,s.grid,contentView.bounds.width>48,contentView.bounds.height>0 else{return}
        let info=GridLayout(width:contentView.bounds.width,minimum:s.tileSize,count:s.list.count)
        let center=layoutInfo==nil || lastSize != s.tileSize
        let changed=revision != s.listRevision
        if layoutInfo != info || changed || center {
            revision=s.listRevision;layoutInfo=info;lastSize=s.tileSize
            canvas.setFrameSize(NSSize(width:info.width,height:info.height))
            // Item zero is a valid anchor too. Never keep a pixel offset from
            // the old grid after changing the column count with the size picker.
            let y=center ? info.frame(s.index).midY-contentView.bounds.height/2 : contentView.bounds.minY
            contentView.scroll(to:NSPoint(x:0,y:max(0,min(y,info.height-contentView.bounds.height))))
            reflectScrolledClipView(contentView)
            updateRows(force:true)
        }else{
            for cell in cells.values {cell.updateMark()}
        }
        if !s.opts.prefetch || s.busy {warming?.cancel();warming=nil}
    }
    @objc private func moved(){
        // Scroller tracking runs in NSEventTrackingRunLoopMode. Avoid building
        // every transient row if multiple events arrive within one frame.
        guard !stopped,tick==nil else{return}
        let t=Timer(timeInterval:1/120,repeats:false){[weak self] _ in
            self?.tick=nil;self?.updateRows()
        }
        tick=t;RunLoop.main.add(t,forMode:.common)
    }
    private func updateRows(force:Bool=false) {
        guard !stopped,s.grid,revision==s.listRevision,let info=layoutInfo,info.count==s.list.count else{return}
        let viewport=contentView.bounds,visible=info.range(viewport)
        guard force || visible != showing else{return}
        showing=visible
        let active=info.range(viewport,extra:1)
        for (i,cell) in cells where !active.contains(i) || cell.url != s.list[i] {
            cell.recycle();pool.append(cell);cells[i]=nil
        }
        workers.maxConcurrentOperationCount=s.pipe.thumbs.maxConcurrentOperationCount
        func bind(_ i:Int) {
            let cell:GridTile
            if let prior=cells[i]{cell=prior}
            else if let reused=pool.popLast(){cell=reused}
            else{cell=GridTile(s);canvas.addSubview(cell)}
            cells[i]=cell
            let rect=info.frame(i)
            if cell.frame != rect {cell.frame=rect;cell.needsDisplay=true}
            cell.bind(s.list[i],visible:visible.contains(i),queue:workers)
        }
        for i in visible {bind(i)}
        for i in active where !visible.contains(i) {bind(i)}
        settled?.invalidate()
        let t=Timer(timeInterval:0.085,repeats:false){[weak self] _ in self?.refine()}
        settled=t;RunLoop.main.add(t,forMode:.common)
    }
    private func refine(){
        guard !stopped,s.grid,!s.busy,revision==s.listRevision else{return}
        for i in showing {cells[i]?.refine()}
        // Only speculate on cheap camera JPEGs, one low priority reader.
        // Capped at one cache budget so large folders don't evict themselves.
        guard warming==nil,s.opts.prefetch,s.pipe.gridImages.totalCostLimit>32*1024*1024 else{return}
        let images=s.pipe.gridImages,files=s.list
        guard !files.isEmpty else{return}
        let start=showing.upperBound,op=BlockOperation()
        op.qualityOfService = .utility;op.queuePriority = .veryLow
        op.addExecutionBlock { [weak op] in
            for step in 0..<min(1300,files.count) {
                guard op?.isCancelled==false,images.totalCostLimit>32*1024*1024 else{return}
                let file=files[(start+step)%files.count]
                guard file.pathExtension.lowercased()=="arw",images.object(forKey:file as NSURL)==nil else{continue}
                autoreleasepool {
                    if let cg=gridPreview(file,speculative:true),op?.isCancelled==false {
                        images.setObject(cg,forKey:file as NSURL,cost:cg.height*cg.bytesPerRow)
                    }
                }
            }
        }
        warming=op;workers.addOperation(op)
    }
    func stop(){
        stopped=true;tick?.invalidate();settled?.invalidate()
        workers.cancelAllOperations()
        for cell in cells.values {cell.recycle()}
    }
}

// One accessible control per photo. A thumbnail update invalidates only this
// tile, without creating a new SwiftUI tree or relaying out neighbouring rows.
private final class GridTile:NSButton {
    private let s:Session,id=UUID()
    private(set) var url:URL?
    private var job:BlockOperation?,picture:NSImage?,mark=Mark(),selected=false,refining=false
    private var caption=""
    override var isFlipped:Bool {true}
    private var imageRect:NSRect {NSRect(x:0,y:0,width:bounds.width,height:bounds.height-45)}
    private var keepRect:NSRect {NSRect(x:4,y:4,width:24,height:24)}
    init(_ session:Session){
        s=session
        super.init(frame:.zero)
        isBordered=false;title="";target=self;action=#selector(openPhoto)
        setAccessibilityCustomActions((1...5).map { i in
            NSAccessibilityCustomAction(name:"\(i) 星"){[weak self] in self?.rate(i);return true}
        } + [NSAccessibilityCustomAction(name:"切换保留"){[weak self] in self?.toggleKeep();return true}])
    }
    required init?(coder:NSCoder){fatalError()}
    func recycle(){
        if refining,let url {s.pipe.unsubscribe(url,client:id)}
        job?.cancel();job=nil;picture=nil;url=nil;isHidden=true;refining=false
    }
    func bind(_ file:URL,visible:Bool,queue:OperationQueue) {
        if file==url {
            job?.queuePriority=visible ? .veryHigh:.low
            updateMark();return
        }
        url=file;isHidden=false;caption=file.lastPathComponent
        setAccessibilityLabel(caption)
        updateMark(force:true)
        let key=file as NSURL
        if let cached=s.pipe.small.object(forKey:key){picture=cached;return}
        let images=s.pipe.gridImages
        if let cg=images.object(forKey:key){picture=NSImage(cgImage:cg,size:.zero);return}
        let op=BlockOperation()
        op.queuePriority=visible ? .veryHigh:.low
        job=op
        op.addExecutionBlock { [weak self,weak op] in
            guard op?.isCancelled==false,let cg=autoreleasepool(invoking:{gridPreview(file)}),op?.isCancelled==false else{return}
            RunLoop.main.perform(inModes:[.common]) {
                guard let self,let op,self.job===op,self.url==file else{return}
                self.job=nil
                images.setObject(cg,forKey:key,cost:cg.height*cg.bytesPerRow)
                self.picture=NSImage(cgImage:cg,size:.zero);self.needsDisplay=true
            }
        }
        queue.addOperation(op)
    }
    func refine(){
        guard !refining,let file=url else{return}
        refining=true
        s.pipe.subscribe(file,tile:true,client:id){[weak self] result in
            guard let self,self.url==file else{return}
            self.job?.cancel();self.job=nil
            self.picture=result;self.needsDisplay=true
        }
    }
    func updateMark(force:Bool=false){
        guard let url else{return}
        let next=s.marks[url],current=url==s.url
        guard force || mark != next || selected != current else{return}
        mark=next;selected=current;needsDisplay=true
        setAccessibilityValue("\(mark.stars) 星，"+(mark.keep ? "已保留":"未保留"))
    }
    private static let textStyle:NSParagraphStyle={
        let p=NSMutableParagraphStyle();p.alignment = .center;p.lineBreakMode = .byTruncatingMiddle;return p
    }()
    override func draw(_ dirtyRect:NSRect){
        let rect=imageRect
        let outline=NSBezierPath(roundedRect:rect.insetBy(dx:1,dy:1),xRadius:11,yRadius:11)
        NSGraphicsContext.saveGraphicsState()
        NSColor(white:0.085,alpha:1).setFill();outline.fill();outline.addClip()
        if let picture {
            let size=picture.size,scale=min(rect.width/size.width,rect.height/size.height)
            let w=size.width*scale,h=size.height*scale
            picture.draw(in:NSRect(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h),from:.zero,
                         operation:.copy,fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.medium.rawValue])
        }
        NSGraphicsContext.restoreGraphicsState()
        if selected {NSColor.systemBlue.setStroke();outline.lineWidth=3;outline.stroke()}
        let dot=NSBezierPath(ovalIn:keepRect.insetBy(dx:3,dy:3))
        (mark.keep ? NSColor.systemBlue:NSColor.black.withAlphaComponent(0.45)).setFill();dot.fill()
        NSColor.white.withAlphaComponent(mark.keep ? 1:0.7).setStroke();dot.stroke()
        if mark.keep {drawText("✓",keepRect.offsetBy(dx:0,dy:3),14,.white)}
        drawText(caption,NSRect(x:0,y:rect.maxY+5,width:rect.width,height:16),11,selected ? .white:.secondaryLabelColor)
        for i in 0..<5 {
            let star=NSRect(x:bounds.midX-50+CGFloat(20*i),y:bounds.height-21,width:20,height:20)
            drawText(i<mark.stars ? "★":"☆",star,14,i<mark.stars ? .systemYellow:.tertiaryLabelColor)
        }
    }
    private func drawText(_ text:String,_ rect:NSRect,_ size:CGFloat,_ color:NSColor){
        (text as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:.medium),
            .foregroundColor:color,.paragraphStyle:Self.textStyle])
    }
    override func mouseDown(with event:NSEvent){
        let pt=convert(event.locationInWindow,from:nil)
        guard !s.busy else{return}
        if keepRect.contains(pt){toggleKeep();return}
        if pt.y>=bounds.height-24 {
            let x=pt.x-bounds.midX+50
            if x>=0,x<100 {rate(Int(x/20)+1)}
            return
        }
        super.mouseDown(with:event)
    }
    @objc private func openPhoto(){if let url{s.openTile(url)}}
    @objc private func toggleKeep(){if let url{s.edit(photo:url)}}
    private func rate(_ stars:Int){if let url{s.edit(stars,photo:url)}}
    @objc private func clearStars(){rate(0)}
    @objc private func restore(){if let url{s.restoreRating(url)}}
    @objc private func photoshop(){if let url{s.openPhotoshop(url)}}
    override func menu(for event:NSEvent)->NSMenu? {
        guard let url,!s.busy else{return nil}
        let m=NSMenu();m.autoenablesItems=false
        func add(_ title:String,_ action:Selector,_ enabled:Bool=true){
            let item=m.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target=self;item.isEnabled=enabled
        }
        add("用 Photoshop 打开原片",#selector(photoshop),!s.openingPS)
        m.addItem(.separator())
        add("清除评分",#selector(clearStars))
        add("恢复文件评分",#selector(restore),s.marks.overridden(url))
        add(mark.keep ? "取消保留":"保留",#selector(toggleKeep))
        return m
    }
}
