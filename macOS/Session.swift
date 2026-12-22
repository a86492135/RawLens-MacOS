import AppKit
import SwiftUI

enum Filter:String,CaseIterable {case all="全部照片",kept="已保留",unkept="未保留",rated="已评分",best="四星及以上"}

final class Session:ObservableObject {
    let marks=Marks(), pipe=Pipeline(), view=Viewport()
    @Published var opts=Options.read()
    @Published var folder:URL?
    @Published var list=[URL]()
    @Published var index=0
    @Published var current:Photo?
    @Published var quick:CGImage?
    @Published var filter=Filter.all
    @Published var grid=false
    @Published var tileSize=168
    private(set) var catalog=[URL]()
    @Published var info=true; @Published var busy=false
    @Published var count=0
    @Published var folderVersion=0
    @Published var note=""
    @Published var dropping=false
    @Published var recent=UserDefaults.standard.stringArray(forKey:"recent") ?? []
    var all=[URL]()
    var token=0
    var messageID=0
    var url:URL? {list.indices.contains(index) ? list[index] : nil}
    var mark:Mark {url.map{marks[$0]} ?? Mark()}
    var raw:Bool {all.first?.isRAW ?? true}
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
        token+=1;pipe.clear();view.show(nil);view.setZoom(nil,animated:false);current=nil;quick=nil
        grid=false;catalog=[];folder=nil;list=[];all=[];count=0;index=0;opts.lock=0
    }
    func choose(){choose(at:folder)}
    func choose(at location:URL?){
        guard !busy else{return}
        let p=NSOpenPanel()
        p.canChooseDirectories=true;p.canChooseFiles=true;p.allowsMultipleSelection=false
        p.prompt="打开";p.message="选择一个照片文件夹，或选中一张照片以浏览同目录的同类文件。"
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
        DispatchQueue.global(qos:.userInitiated).async{
            do{
                let keys:[URLResourceKey]=[.isRegularFileKey,.isSymbolicLinkKey]
                let files=try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:keys,options:.skipsHiddenFiles)
                let catalog=files.filter { f in
                    guard f.isRAW || standardTypes.contains(f.pathExtension.lowercased()) else{return false}
                    let meta=try? f.resourceValues(forKeys:Set(keys))
                    return meta?.isRegularFile==true && meta?.isSymbolicLink==false
                }.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
                let raw=selected?.isRAW ?? catalog.contains{$0.isRAW}
                let images=catalog.filter{$0.isRAW == raw}
                DispatchQueue.main.async{
                    self.busy=false
                    guard !images.isEmpty else {self.alert("没有找到照片","请选择含有 RAW 或常规图片的文件夹。仅读取当前目录。");return}
                    self.pipe.clear();self.view.setZoom(nil,animated:false);self.opts.lock=0
                    self.grid=false;self.catalog=catalog
                    self.folderVersion+=1;self.folder=dir;self.all=images;self.filter = .all;self.list=images
                    self.count=images.reduce(0){$0+(self.marks[$1].keep ? 1 : 0)}
                    self.recent=Array(([dir.path]+self.recent.filter{$0 != dir.path}).prefix(4))
                    UserDefaults.standard.set(self.recent,forKey:"recent")
                    self.select(selected.flatMap { path in images.firstIndex{$0.lastPathComponent==path.lastPathComponent} } ?? 0)
                    if raw && catalog.count>images.count {self.toast("单张模式浏览 RAW，切换到网格可查看全部照片")}
                }
            }catch{DispatchQueue.main.async{self.busy=false;self.alert("无法读取文件夹",error.localizedDescription)}}
        }
    }
    func toggleGrid(){
        guard !busy,folder != nil else{return}
        grid.toggle()
    }
    func openTile(_ item:URL){
        guard grid,!busy else{return}
        grid=false
        guard item != url else{return}
        view.setZoom(nil,animated:false)
        // Keep single-image export and removal scoped to the active family.
        if item.isRAW != raw {
            all=catalog.filter{$0.isRAW==item.isRAW}
            count=all.reduce(0){$0+(marks[$1].keep ? 1:0)}
            folderVersion+=1
            opts.lock=0
        }else if let n=list.firstIndex(of:item){select(n);return}
        refilter(.all,stay:item)
    }
    private var direction=1
    func select(_ n:Int){
        view.cancelInspection()
        token+=1;let id=token
        current=nil;quick=nil;pipe.preview.cancelAllOperations()
        if n != index {direction=n>index ? 1 : -1}
        index=max(0,min(list.count-1,n))
        guard let url else {pipe.load([],options:opts){_,_ in};return}
        var urls=[url]
        if opts.prefetch {
            for i in [index+direction,index-direction] where list.indices.contains(i){ urls.append(list[i]) }
        }
        pipe.load(urls,options:opts) { [weak self] key,result in
            guard let self,key==self.url else{return}
            self.pipe.preview.cancelAllOperations()
            self.current=result;self.quick=nil
        }
        if current==nil {
            // A cached filmstrip image is already available during most fast scrubs.
            if let small=pipe.small.object(forKey:url as NSURL){
                quick=small.cgImage(forProposedRect:nil,context:nil,hints:nil)
            }
            let work=BlockOperation()
            work.addExecutionBlock { [weak self,weak work] in
                guard work?.isCancelled==false else{return}
                let preview=autoreleasepool {thumbnail(url,edge:1900)}
                guard work?.isCancelled==false,let preview else{return}
                DispatchQueue.main.async {if let self,id==self.token,self.current==nil {self.quick=preview}}
            }
            pipe.preview.addOperation(work)
        }
    }
    func move(_ offset:Int){if list.indices.contains(index+offset){select(index+offset)}}
    func refilter(_ f:Filter,stay:URL?=nil){
        let old=stay ?? url
        filter=f
        list=all.filter{ key in
            switch f {
            case .all:return true
            case .kept:return marks[key].keep
            case .unkept:return !marks[key].keep
            case .rated:return marks[key].stars>0
            case .best:return marks[key].stars>=4
            }
        }
        select(old.flatMap{list.firstIndex(of:$0)} ?? min(index,list.count-1))
    }
    func edit(_ stars:Int?=nil){
        guard let url,!busy else{return}
        var next=mark
        if let stars {next.stars = next.stars==stars ? 0 : stars} else {next.keep.toggle()}
        do {
            try marks.set(next,for:url)
            if stars==nil {count += next.keep ? 1 : -1}
            objectWillChange.send()
            if filter != .all {refilter(filter)}
        }catch{alert("标记未保存",marks.failure ?? error.localizedDescription)}
    }
    func change(_ modify:(inout Options)->Void){
        var o=opts;modify(&o)
        if !o.demosaic {o.lock=0}
        var decodedWith=opts
        decodedWith.histogram=o.histogram
        decodedWith.prefetch=o.prefetch
        decodedWith.key=o.key
        let reload=decodedWith != o && raw
        let refreshPrefetch=opts.prefetch != o.prefetch
        o.save();opts=o
        if reload {pipe.clear(resetThumbs:false);select(index)}
        else if refreshPrefetch {select(index)}
    }
    func lockGain(){
        if opts.lock != 0 {change{$0.lock=0};return}
        guard let f=current,f.image != nil,f.gain>0 else {toast("请先等待 AgX 显影完成");return}
        change{$0.lock=Int32((f.gain*1024).rounded())}
    }
    func trash(bulk:Bool){
        guard !busy,!grid,let url else{return}
        if bulk && (filter != .all || marks.failure != nil) {toast("请先切换到全部照片并确认标记可读");return}
        let targets=bulk ? all.filter{!marks[$0].keep} : [url]
        guard !targets.isEmpty else {toast("没有未保留的照片");return}
        let rated=targets.filter{marks[$0].stars>0}.count
        let a=NSAlert();a.alertStyle = .warning
        a.messageText=bulk ? "将 \(targets.count) 张未保留的照片移到废纸篓？":"将「\(url.lastPathComponent)」移到废纸篓？"
        a.informativeText=(bulk ? "\(folder?.path ?? "")\n\(raw ? "仅 RAW":"仅常规图片")，其中 \(rated) 张已评分。星级和保留标记相互独立。\n" : (mark.keep ? "这张照片已标记为保留。\n":""))+"只移动照片本身，不处理同名旁车文件。无法移到废纸篓时将跳过。"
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
                self.all.removeAll{removed.contains($0)}
                self.count=self.all.filter{self.marks[$0].keep}.count
                self.refilter(self.filter)
                if !reason.isEmpty {self.alert("操作已停止","已移动 \(removed.count) 张，其余未处理。\n"+reason)}
                else {self.toast("已将 \(removed.count) 张照片移到废纸篓")}
            }
        }
    }
    func copyKept(){
        guard !grid else{return}
        let files=all.filter{marks[$0].keep}
        guard !files.isEmpty,!busy else{return}
        let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;p.canCreateDirectories=true;p.prompt="复制到这里"
        if p.runModal() != .OK {return}
        guard let target=p.url else{return}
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
