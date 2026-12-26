import AppKit
import SwiftUI
import QuickLookThumbnailing

enum Filter:String,CaseIterable {case all="全部照片",kept="已保留",unkept="未保留",rated="已评分",best="四星及以上"}

final class Session:ObservableObject {
    let marks:Marks
    let pipe=Pipeline(),view=Viewport()
    private let ratingsQueue=OperationQueue()
    private let metadata=CameraMetadataCache()
    private var scanID=0
    private var sidecars=[URL:URL]()
    private(set) var scopes=[MediaScope]()
    @Published var scope=MediaScope.mixed
    @Published var scanning=false
    private var bulkCounts=[Bool:Int]()
    var bulkCount:Int {bulkCounts[raw,default:0]}
    var bulkType:String {raw ? "RAW":scope == .jpeg ? "JPG":"常规图片"}
    init(marks:Marks=Marks()) {
        self.marks=marks
        view.requestDetail={ [weak self] in
            guard let self,!self.grid,!self.adjusting,self.current==nil,let url=self.url else{return}
            self.cancelRedraw()
            self.requestPhotos(url,neighbours:false)
        }
        ratingsQueue.maxConcurrentOperationCount=ProcessInfo.processInfo.activeProcessorCount>=8 ? 4:3
        ratingsQueue.qualityOfService = .utility
    }
    @Published var opts=Options.read()
    @Published var folder:URL?
    private(set) var listRevision=0
    @Published var list=[URL]() {didSet{listRevision &+= 1}}
    // Publish the URL index, current RAW and camera preview atomically.
    // A cache hit must never expose a transient blank or the last photo's AF.
    private struct Selection {
        var index:Int
        var current:Photo?
        var quick:CGImage?
    }
    @Published private var selection=Selection(index:0)
    var index:Int {selection.index}
    var current:Photo? {selection.current}
    var quick:CGImage? {selection.quick}
    @Published private(set) var adjusting=false
    private var redraw:DispatchWorkItem?
    private func cancelRedraw(){
        redraw?.cancel();redraw=nil
        if adjusting {adjusting=false}
    }
    @Published var filter=Filter.all
    @Published var grid=false
    @Published private(set) var showFocus=UserDefaults.standard.object(forKey:"showCameraFocus") as? Bool ?? true
    var focusAreas:[CGRect] {
        guard let url else{return []}
        if let areas=marks.ratings[url]?.focus {return areas}
        guard current?.url==url else{return []}
        return current?.focusAreas ?? []
    }
    var focusStatus:String {
        let count=focusAreas.count
        if count>0 {return count==1 ? "相机对焦点":"相机对焦点 · \(count)"}
        if let url,marks.ratings[url]==nil && scanning {return "正在读取对焦信息…"}
        return "无可用的对焦点记录"
    }
    func toggleFocus(){
        guard !grid,url != nil else{return}
        showFocus.toggle()
        UserDefaults.standard.set(showFocus,forKey:"showCameraFocus")
    }
    func inspectFocus(){
        guard !grid,url != nil else{return}
        guard let region=focusAreas.first else{toast(focusStatus);return}
        if !showFocus {toggleFocus()}
        view.inspectFocus(region)
    }
    @Published var tileSize=168
    private(set) var catalog=[URL]()
    @Published var info=true; @Published var busy=false
    @Published var count=0
    @Published private(set) var keptInFolder=0
    @Published private(set) var copyStatus:String?
    var cardFiles:[URL] {catalog.filter{marks.values[$0.path]?.keep==true}}
    @Published var folderVersion=0
    @Published var note=""
    @Published var dropping=false
    @Published var recent=UserDefaults.standard.stringArray(forKey:"recent") ?? []
    var all=[URL]()
    var token=0
    var messageID=0
    var url:URL? {list.indices.contains(index) ? list[index] : nil}
    var mark:Mark {url.map{marks[$0]} ?? Mark()}
    var raw:Bool {url?.isRAW ?? false}
    var showWindow:(()->Void)?
    func alert(_ title:String,_ text:String){
        let a=NSAlert();a.messageText=title;a.informativeText=text;a.addButton(withTitle:"好");a.runModal()
    }
    func toast(_ value:String){
        messageID+=1;let id=messageID
        note=value
        DispatchQueue.main.asyncAfter(deadline:.now()+1.6){if id==self.messageID {self.note=""}}
    }
    func forgetRecent(){
        recent=[]
        UserDefaults.standard.removeObject(forKey:"recent")
    }
    func closeFolder(){
        guard !busy else{return}
        cancelFinderPreviews();cancelRedraw();token+=1;pipe.clear();view.show(nil);view.setZoom(nil,animated:false);selection=Selection(index:0)
        stopRatings();scopes=[];sidecars=[:];bulkCounts=[:];scope = .mixed
        grid=false;catalog=[];folder=nil;list=[];all=[];count=0;keptInFolder=0;opts.lock=0
    }
    func choose(){choose(at:folder)}
    func choose(at location:URL?){
        guard !busy else{return}
        let p=NSOpenPanel()
        p.canChooseDirectories=true;p.canChooseFiles=true;p.allowsMultipleSelection=false
        p.prompt="打开";p.message="选择一个照片文件夹，或选中一张照片以浏览同目录的所有照片。"
        p.directoryURL=location
        if p.runModal() == .OK,let u=p.url { open(u) }
    }
    func open(_ item:URL) {
        guard !busy else {return}
        showWindow?()
        var isDir:ObjCBool=false
        let source=item.standardizedFileURL
        guard FileManager.default.fileExists(atPath:source.path,isDirectory:&isDir) else {alert("无法打开",source.path);return}
        let dir = isDir.boolValue ? source : source.deletingLastPathComponent()
        let selected:URL? = isDir.boolValue ? nil : source
        if let selected,!selected.isRAW && !standardTypes.contains(selected.pathExtension.lowercased()) {
            alert("不支持此文件","请选择 RAW、JPEG、HEIC、TIFF 或 PNG 照片。");return
        }
        busy=true
        let saved=marks.values
        DispatchQueue.global(qos:.userInitiated).async{
            do{
                let files=try FolderFiles(dir,marks:saved)
                let images=files.images
                let initial=selected.flatMap{path -> Int? in
                    let filename=path.lastPathComponent
                    return images.firstIndex{$0.lastPathComponent==filename}
                } ?? 0
                DispatchQueue.main.async{
                    self.busy=false
                    guard !images.isEmpty else {self.alert("没有找到照片","请选择含有 RAW 或常规图片的文件夹。仅读取当前目录。");return}
                    self.cancelFinderPreviews();self.pipe.clear();self.view.setZoom(nil,animated:false);self.opts.lock=0
                    self.stopRatings()
                    self.grid=false;self.lastMove=0;self.direction=1;self.frameCost=0;self.catalog=images;self.scope = .mixed
                    self.scopes=files.scopes;self.sidecars=files.sidecars
                    self.folderVersion+=1;self.folder=dir;self.all=images;self.filter = .all;self.list=images
                    self.count=files.kept;self.keptInFolder=files.kept;self.bulkCounts=files.remaining
                    self.recent=Array(([dir.path]+self.recent.filter{$0 != dir.path}).prefix(4))
                    UserDefaults.standard.set(self.recent,forKey:"recent")
                    self.select(initial)
                    self.scanRatings()
                }
            }catch{DispatchQueue.main.async{self.busy=false;self.alert("无法读取文件夹",error.localizedDescription)}}
        }
    }
    func toggleGrid(){
        guard !busy,folder != nil else{return}
        grid.toggle()
        if grid {
            cancelRedraw();token+=1;pipe.stopPreviews();pipe.cancelExcept()
        }else{resumeViewer(index)}
    }
    private func resumeViewer(_ n:Int){
        lastMove=0
        if n==index,let url,current?.url==url,current?.rendered==opts,current?.image != nil {
            if opts.prefetch && current?.previewOnly==false {requestPhotos(url);prepareWindow()}
        }else{select(n)}
    }
    func openTile(_ item:URL){
        guard grid,!busy,let n=list.firstIndex(of:item) else{return}
        grid=false
        if item != url {view.setZoom(nil,animated:false)}
        resumeViewer(n)
    }
    func setScope(_ type:MediaScope){
        guard !busy,scope != type else{return}
        let old=url
        scope=type
        all=type == .mixed ? catalog : catalog.filter(type.accepts)
        recount();folderVersion+=1
        refilter(filter,stay:old)
    }
    private func recount(){
        var kept=0,remaining=[Bool:Int]()
        for file in all {
            if marks.values[file.path]?.keep==true {kept+=1}
            else {remaining[file.isRAW,default:0]+=1}
        }
        bulkCounts=remaining
        if kept != count {count=kept}
    }
    private var outstanding=0
    private var needsRatingUpdate=false
    private var lastRatingUpdate=0.0
    private var selectedRead:BlockOperation?
    private func stopRatings(){
        scanID+=1;ratingsQueue.cancelAllOperations();selectedRead=nil
        outstanding=0;needsRatingUpdate=false;lastRatingUpdate=0
        scanning=false;marks.resetRatings()
    }
    // Keep just a few readers alive, regardless of folder size. Contiguous
    // ranges avoid turning each file into a queued operation and UI update.
    private func scanRatings(){
        let links=sidecars,id=scanID,photos=catalog,reader=metadata
        outstanding=photos.count
        scanning = !photos.isEmpty
        let lanes=min(ratingsQueue.maxConcurrentOperationCount-1,max(1,(photos.count+63)/64))
        for lane in 0..<lanes {
            let start=lane*photos.count/lanes,end=(lane+1)*photos.count/lanes
            let op=BlockOperation()
            op.addExecutionBlock { [weak self,weak op] in
                var batch=[URL:FileRating]()
                var last=ProcessInfo.processInfo.systemUptime
                for i in start..<end {
                    guard op?.isCancelled==false else{return}
                    let key=photos[i]
                    batch[key]=autoreleasepool{reader.read(key,sidecar:links[key])}
                    let now=ProcessInfo.processInfo.systemUptime
                    if i+1==end || batch.count>=80 || now-last>0.15 {
                        let ready=batch
                        batch.removeAll();last=now
                        DispatchQueue.main.async {
                            guard let self,id==self.scanID else{return}
                            self.outstanding-=ready.count
                            self.applyRatings(ready,final:self.outstanding==0)
                        }
                    }
                }
            }
            ratingsQueue.addOperation(op)
        }
    }
    private func applyRatings(_ batch:[URL:FileRating],final:Bool=false) {
        marks.merge(batch)
        let visibleChange=url.map{batch[$0] != nil} ?? false
        if visibleChange && !final {objectWillChange.send()}
        if final {scanning=false}
        needsRatingUpdate = needsRatingUpdate || batch.values.contains{$0.stars>0}
        let now=ProcessInfo.processInfo.systemUptime
        guard final || (needsRatingUpdate && now-lastRatingUpdate>=0.14) else{return}
        if needsRatingUpdate {
            if filter == .rated || filter == .best {refilter(filter)}
            if !visibleChange && !final {objectWillChange.send()}
        }
        needsRatingUpdate=false;lastRatingUpdate=now
    }
    private func readSelected(_ file:URL){
        selectedRead?.cancel();selectedRead=nil
        guard marks.ratings[file]==nil else{return}
        let id=scanID,link=sidecars[file],reader=metadata
        let work=BlockOperation()
        selectedRead=work
        work.queuePriority = .veryHigh
        work.addExecutionBlock { [weak self,weak work] in
            guard work?.isCancelled==false else{return}
            let result=autoreleasepool{reader.read(file,sidecar:link)}
            DispatchQueue.main.async {
                guard let self,id==self.scanID,let work,self.selectedRead===work else{return}
                self.selectedRead=nil
                guard self.marks.ratings[file]==nil else{return}
                self.applyRatings([file:result])
            }
        }
        ratingsQueue.addOperation(work)
    }
    private var direction=1
    private var frameCost=0
    private func requestPhotos(_ url:URL,source:Photo?=nil,neighbours:Bool=true){
        var urls=[url]
        if neighbours && opts.prefetch {
            for step in pipe.offsets(frameCost:frameCost) {
                let i=index+direction*step
                if list.indices.contains(i){urls.append(list[i])}
            }
        }
        pipe.load(urls,options:opts,source:source) { [weak self] key,result in
            guard let self,key==self.url else{return}
            self.pipe.finished(key)
            if self.adjusting {
                self.adjusting=false
                if result.image==nil || result.previewOnly {
                    self.toast("本次显影失败  已保留上次画面")
                    if let previous=self.current?.rendered,previous.canReExpose(as:self.opts) {
                        self.opts.ev=previous.ev;self.opts.save()
                    }
                    return
                }
            }
            if self.current !== result {
                self.frameCost=result.cost
                self.selection=Selection(index:self.index,current:result)
            }
        }
    }
    private func refresh(){
        cancelRedraw()
        pipe.clear(resetThumbs:false)
        guard let url,let current,current.url==url,current.image != nil else {select(index);return}
        // Retain both the canvas and the inspector until a complete replacement
        // exists. Never reset zoom or let obsolete work update a different photo.
        token+=1
        let id=token
        adjusting=true
        let task=DispatchWorkItem { [weak self] in
            guard let self,self.token==id,self.url==url else{return}
            self.requestPhotos(url,source:self.current,neighbours:false)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.23){ [weak self] in
                guard let self,self.token==id,self.url==url,self.opts.prefetch,
                      self.adjusting || self.current?.rendered.ev==self.opts.ev else{return}
                self.requestPhotos(url)
            }
        }
        redraw=task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.03,execute:task)
    }
    private var lastMove=0.0
    func select(_ n:Int){
        cancelRedraw()
        view.cancelInspection()
        token+=1;let id=token
        if n != index {direction=n>index ? 1 : -1}
        let target=max(0,min(list.count-1,n))
        guard !grid,list.indices.contains(target) else {
            selection=Selection(index:target)
            pipe.stopPreviews();pipe.cancelExcept()
            return
        }
        let url=list[target],key=url as NSURL
        let hit=pipe.cache.object(forKey:key)
        var preview:CGImage?
        if let hit {frameCost=hit.cost}
        else {
            preview=pipe.cachedPreview(url) ?? pipe.small.object(forKey:key)?.cgImage(forProposedRect:nil,context:nil,hints:nil)
        }
        selection=Selection(index:target,current:hit,quick:preview)
        let now=ProcessInfo.processInfo.systemUptime
        let rapid=now-lastMove<0.155
        lastMove=now
        readSelected(url)
        // Instant hits and already running prefetches can be promoted. Avoid
        // unpacking every intervening 50 MP frame while a key is held down.
        if rapid {
            pipe.cancelExcept(url)
            let task=DispatchWorkItem { [weak self] in
                guard let self,self.token==id,!self.grid,self.url==url else{return}
                self.requestPhotos(url)
            }
            redraw=task
            DispatchQueue.main.asyncAfter(deadline:.now()+0.075,execute:task)
        }else{requestPhotos(url)}
        prepareWindow(rapid:rapid)
    }
    private func prepareWindow(rapid:Bool=false){
        let id=token
        pipe.planPreviews(list,index:index,direction:direction,rapid:rapid,enabled:opts.prefetch,
                          needsImage:current==nil){ [weak self] preview in
            guard let self,self.token==id,self.current==nil,!self.grid else{return}
            if self.quick !== preview {self.selection.quick=preview}
        }
    }
    func move(_ offset:Int){if list.indices.contains(index+offset){select(index+offset)}}
    func refilter(_ f:Filter,stay:URL?=nil){
        let old=stay ?? url
        if filter != f {filter=f}
        let visible=f == .all ? all : all.filter{ key in
            switch f {
            case .all:return true
            case .kept:return marks[key].keep
            case .unkept:return !marks[key].keep
            case .rated:return marks[key].stars>0
            case .best:return marks[key].stars>=4
            }
        }
        let next=old.flatMap{visible.firstIndex(of:$0)} ?? max(0,min(index,visible.count-1))
        let same=visible.indices.contains(next) && visible[next]==old && url==old
        if list != visible {list=visible}
        if same {
            if next != index {selection.index=next}
            if !grid {prepareWindow()}
        }else{select(next)}
    }
    func edit(_ stars:Int?=nil,photo:URL?=nil){
        guard let file=photo ?? url,!busy else{return}
        var next=marks[file]
        if let stars {next.stars = next.stars==stars ? 0:stars} else {next.keep.toggle()}
        do {
            try marks.set(next,for:file,ratingEdited:stars != nil)
            if stars==nil {
                keptInFolder += next.keep ? 1 : -1
                count += next.keep ? 1 : -1
                bulkCounts[file.isRAW,default:0] += next.keep ? -1:1
            }
            objectWillChange.send()
            if filter != .all {refilter(filter)}
        }catch{alert("标记未保存",marks.failure ?? error.localizedDescription)}
    }
    func restoreRating(_ file:URL) {
        guard !busy else{return}
        do {
            try marks.restore(file)
            objectWillChange.send()
            if filter != .all {refilter(filter)}
        }catch{alert("标记未保存",marks.failure ?? error.localizedDescription)}
    }
    func exportRatings(){
        guard !busy,!scanning else{toast("请等待读取星级完成");return}
        let jobs=list.compactMap{ photo -> (URL,Int)? in
            let n=marks[photo].stars
            return n>0 || marks.overridden(photo) ? (photo,n):nil
        }
        guard !jobs.isEmpty else{toast("当前列表没有可导出的评分");return}
        let p=NSOpenPanel()
        p.canChooseDirectories=true;p.canChooseFiles=false;p.canCreateDirectories=true;p.prompt="导出副本"
        p.message="将当前列表中已评分或已清星的 \(jobs.count) 张照片导出到新文件夹。JPG 副本内嵌星级，其他格式附评分 XMP。原片不变，已有的调色旁车不会复制。"
        guard p.runModal() == .OK,let parent=p.url else{return}
        let target=parent.appendingPathComponent("RawLens 评分 "+String(UUID().uuidString.prefix(6)),isDirectory:true)
        busy=true
        DispatchQueue.global(qos:.utility).async{
            var done=0,reason=""
            do {
                try FileManager.default.createDirectory(at:target,withIntermediateDirectories:false)
                for (photo,n) in jobs {
                    do {try autoreleasepool{try RatingExport.write(photo,stars:n,to:target)};done+=1}
                    catch {if reason.isEmpty{reason=photo.lastPathComponent+"  "+error.localizedDescription}}
                }
            } catch {reason=error.localizedDescription}
            let total=done,issue=reason
            DispatchQueue.main.async{
                self.busy=false
                self.alert("已导出 \(total) / \(jobs.count) 张评分副本",target.path+(issue.isEmpty ? "":"\n"+issue))
            }
        }
    }
    func change(_ modify:(inout Options)->Void){
        var o=opts;modify(&o)
        if !o.demosaic {o.lock=0}
        var decodedWith=opts
        decodedWith.histogram=o.histogram
        decodedWith.prefetch=o.prefetch
        decodedWith.key=o.key
        let reload=decodedWith != o && folder != nil
        let refreshPrefetch=opts.prefetch != o.prefetch
        o.save();opts=o
        if reload && grid {pipe.clear(resetThumbs:false);selection=Selection(index:index)}
        else if reload {refresh()}
        else if refreshPrefetch,!grid,let url,!adjusting {requestPhotos(url);prepareWindow()}
    }
    func lockGain(){
        if opts.lock != 0 {change{$0.lock=0};return}
        guard let f=current,f.image != nil,f.gain>0 else {toast("请先等待 AgX 显影完成");return}
        change{$0.lock=Int32((f.gain*1024).rounded())}
    }
    func trash(bulk:Bool){
        guard !busy,!grid,let url else{return}
        if bulk && scanning {toast("请等待读取星级完成后再清理");return}
        if bulk && (filter != .all || marks.failure != nil) {toast("请先切换到全部照片并确认标记可读");return}
        let targets=bulk ? all.filter{$0.isRAW==raw && !marks[$0].keep} : [url]
        guard !targets.isEmpty else {toast("没有未保留的照片");return}
        let rated=targets.filter{marks[$0].stars>0}.count
        let a=NSAlert();a.alertStyle = .warning
        a.messageText=bulk ? "将 \(targets.count) 张未保留的照片移到废纸篓？":"将「\(url.lastPathComponent)」移到废纸篓？"
        a.informativeText=(bulk ? "\(folder?.path ?? "")\n仅 \(bulkType)，其中 \(rated) 张已评分。星级和保留标记相互独立。\n" : (mark.keep ? "这张照片已标记为保留。\n":""))+"只移动照片本身，不处理同名旁车文件。无法移到废纸篓时将跳过。"
        let cancel=a.addButton(withTitle:"取消");cancel.keyEquivalent="\r"
        let move=a.addButton(withTitle:"移到废纸篓");move.hasDestructiveAction=true
        if bulk {
            a.showsSuppressionButton=true
            a.suppressionButton?.title="我已核对数量，确认清理全部未保留照片"
        }
        guard a.runModal() == .alertSecondButtonReturn else{return}
        if bulk && a.suppressionButton?.state != .on {toast("未勾选确认，操作已取消");return}
        busy=true
        DispatchQueue.global(qos:.userInitiated).async{
            var moved=Set<URL>(),failure=""
            for key in targets {
                do {
                    try FileManager.default.trashItem(at:key,resultingItemURL:nil)
                    moved.insert(key)
                } catch {failure=error.localizedDescription;break}
            }
            let removed=moved,reason=failure
            DispatchQueue.main.async{
                self.busy=false; self.pipe.clear(resetThumbs:false)
                self.catalog.removeAll{removed.contains($0)}
                self.keptInFolder=self.cardFiles.count
                self.all.removeAll{removed.contains($0)}
                self.scopes=MediaScope.allCases.filter{type in type == .mixed || self.catalog.contains(where:type.accepts)}
                if self.all.isEmpty {self.scope = .mixed;self.all=self.catalog}
                self.recount()
                self.refilter(self.filter)
                if removed.isEmpty && self.current==nil {self.select(self.index)}
                if !reason.isEmpty {self.alert("操作已停止","已移动 \(removed.count) 张，其余未处理。\n"+reason)}
                else {self.toast("已将 \(removed.count) 张照片移到废纸篓")}
            }
        }
    }
    private func copyCard(){
        guard !busy,let source=folder else{return}
        let files=cardFiles
        guard !files.isEmpty else{toast("请先点击照片左上角的圆圈保留照片");return}
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=false
        panel.prompt="选择文件夹"
        panel.message="选择保存位置，下一步将新建文件夹，拷贝当前目录中全部 \(files.count) 张已保留的原片。"
        guard panel.runModal() == .OK,let url=panel.url else{return}
        let parent:URL
        do {parent=try CardCopy.destination(url,source:source)}
        catch{alert("请更换保存位置",error.localizedDescription);return}
        let input=NSTextField(frame:NSRect(x:0,y:0,width:340,height:26))
        input.placeholderString="输入新文件夹名称"
        input.setAccessibilityLabel("新文件夹名称")
        let prompt=NSAlert()
        prompt.messageText="新建拷卡文件夹"
        prompt.accessoryView=input
        prompt.addButton(withTitle:"新建并拷卡");prompt.addButton(withTitle:"取消")
        prompt.window.initialFirstResponder=input
        prompt.informativeText="保存到 \(parent.path)\n仅复制 \(files.count) 张已保留的原片，包含筛选隐藏的照片。"
        while true {
            guard prompt.runModal() == .alertFirstButtonReturn else{return}
            do {_=try CardCopy.target(in:parent,name:input.stringValue);break}
            catch{prompt.informativeText=error.localizedDescription}
        }
        let name=input.stringValue
        busy=true;copyStatus="正在拷卡  0 / \(files.count)"
        DispatchQueue.global(qos:.userInitiated).async{
            let result=Result {
                var last=0.0
                return try CardCopy.run(files,source:source,parent:parent,name:name){done in
                    let now=ProcessInfo.processInfo.systemUptime
                    guard now-last>=0.1 || done==files.count else{return}
                    last=now
                    DispatchQueue.main.async {self.copyStatus="正在拷卡  \(done) / \(files.count)"}
                }
            }
            DispatchQueue.main.async {
                self.copyStatus=nil;self.busy=false
                switch result {
                case .success(let path):
                    let panel=NSAlert();panel.messageText="拷卡完成，共 \(files.count) 张"
                    panel.informativeText=path.path
                    panel.addButton(withTitle:"完成");panel.addButton(withTitle:"在访达中打开")
                    if panel.runModal() == .alertSecondButtonReturn {NSWorkspace.shared.open(path)}
                case .failure(let error):self.alert("拷卡已停止",error.localizedDescription)
                }
            }
        }
    }
    func copyKept(){
        if grid {copyCard();return}
        let files=all.filter{marks[$0].keep}
        guard !files.isEmpty,!busy else{return}
        let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;p.canCreateDirectories=false;p.prompt="复制到这里"
        if p.runModal() != .OK {return}
        guard let url=p.url,let folder else{return}
        let target:URL
        do {target=try CardCopy.destination(url,source:folder)}
        catch{alert("请更换保存位置",error.localizedDescription);return}
        busy=true
        DispatchQueue.global(qos:.utility).async{
            var n=0,first=""
            for file in files {
                do {try FileManager.default.copyItem(at:file,to:target.appendingPathComponent(file.lastPathComponent));n+=1}
                catch {if first.isEmpty{first=error.localizedDescription}}
            }
            let total=n,issue=first
            DispatchQueue.main.async{
                self.busy=false
                self.alert("已复制 \(total) / \(files.count) 张",issue.isEmpty ? target.path : "同名文件不会覆盖。\n"+issue)
            }
        }
    }
    // Hand off exactly one original. A context-menu target can differ from the active tile.
    @Published private(set) var openingPS=false
    func photoshopSource(_ tile:URL?=nil)->URL? {
        guard !busy,!openingPS,let source=tile ?? url,
              tile == nil || list.contains(source),
              source.isFileURL,source.isRAW || standardTypes.contains(source.pathExtension.lowercased()),
              (try? source.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true,
              FileManager.default.isReadableFile(atPath:source.path) else {return nil}
        return source
    }
    func openPhotoshop(_ tile:URL?=nil) {
        guard !busy,!openingPS else{return}
        guard let source=photoshopSource(tile) else{toast("请选择一张可读取的照片");return}
        let ws=NSWorkspace.shared
        guard let app=ws.urlForApplication(withBundleIdentifier:"com.adobe.Photoshop") else{
            alert("未找到 Photoshop","请先安装并启动一次 Adobe Photoshop，然后再试。")
            return
        }
        openingPS=true
        let config=NSWorkspace.OpenConfiguration()
        config.activates=true
        ws.open([source],withApplicationAt:app,configuration:config){ [weak self] running,error in
            DispatchQueue.main.async{
                guard let self else{return}
                self.openingPS=false
                if let error {self.alert("Photoshop 无法打开原片",error.localizedDescription)}
                else if running == nil {self.toast("请检查 Photoshop 是否可以启动")}
            }
        }
    }

    // Quick Look owns the system cache. Never install custom icons, write .DS_Store
    // or change Finder preferences. Keep at most one request in flight.
    private var finderRequest:QLThumbnailGenerator.Request?
    var requestingPreviews:Bool {finderRequest != nil}
    func cancelFinderPreviews(){
        if let request=finderRequest {
            finderRequest=nil
            QLThumbnailGenerator.shared.cancel(request)
        }
    }
    static func finderPreviewRequest(_ url:URL)->QLThumbnailGenerator.Request {
        let request=QLThumbnailGenerator.Request(fileAt:url,size:CGSize(width:256,height:256),
                                                 scale:2,representationTypes:.thumbnail)
        request.iconMode=true
        request.minimumDimension=64
        return request
    }
    func finderPreviews(){
        if finderRequest != nil {cancelFinderPreviews();toast("已停止请求缩略图");return}
        guard !busy,!list.isEmpty else{toast("请先打开照片文件夹");return}
        let files=list
        let panel=NSAlert()
        panel.messageText="请求高清缩略图"
        panel.informativeText="通过系统快速查看为当前列表中的 \(files.count) 张照片请求高清缩略图。不会改动原片或访达设置。再次选择本菜单可停止。\n\n如果整个文件夹的图标都偏小，请在访达按 ⌘1 再按 ⌘J，调整「图标大小」并勾选「显示图标预览」。"
        panel.addButton(withTitle:"开始")
        panel.addButton(withTitle:"取消")
        guard panel.runModal() == .alertFirstButtonReturn,list==files else{return}
        toast("正在请求 \(files.count) 张高清缩略图")
        requestNext(files,0,0)
    }
    private func requestNext(_ files:[URL],_ index:Int,_ succeeded:Int){
        guard index<files.count else{
            finderRequest=nil
            toast("系统已返回 \(succeeded) / \(files.count) 张高清缩略图")
            return
        }
        let request=Self.finderPreviewRequest(files[index])
        finderRequest=request
        QLThumbnailGenerator.shared.generateBestRepresentation(for:request){ [weak self,weak request] result,_ in
            let valid=result?.type == .thumbnail
            DispatchQueue.main.async{
                guard let self,let request,self.finderRequest === request else{return}
                self.requestNext(files,index+1,succeeded+(valid ? 1:0))
            }
        }
    }
    func reveal(){if !grid,let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }}
    func handle(_ e:NSEvent)->Bool {
        if busy || !e.modifierFlags.intersection([.command,.control,.option]).isEmpty {return false}
        if grid {
            if e.keyCode==53 || e.keyCode==36 { toggleGrid();return true }
            if e.charactersIgnoringModifiers=="o" {choose();return true}
            return false
        }
        switch e.keyCode {
        case 123,126,116:move(-1)
        case 124,125,121:move(1)
        case 115:select(0)
        case 119:select(list.count-1)
        case 51,117:if !e.isARepeat{trash(bulk:false)}
        default:
            let key=e.charactersIgnoringModifiers?.lowercased() ?? ""
            if e.isARepeat && !["+","=","-"].contains(key){return true}
            if key == opts.key || key==" "{edit();return true}
            if let n=Int(key),(0...5).contains(n){edit(n);return true}
            switch key {
            case "o":choose()
            case "z":view.setZoom(1)
            case "f":view.setZoom(nil)
            case "+","=":view.step(1.25)
            case "-":view.step(0.8)
            case "s","n":change{$0.sharpen.toggle()}
            case "d":change{$0.demosaic.toggle()}
            case "l":lockGain()
            case "c":change{$0.embedded.toggle()}
            case "x":change{$0.xtrans.toggle()}
            case "p":change{$0.dcp.toggle()}
            case "i":info.toggle()
            default:return false
            }
        }
        return true
    }
}
