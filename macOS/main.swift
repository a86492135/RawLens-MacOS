import AppKit
import SwiftUI
import Combine

class Delegate:NSObject,NSApplicationDelegate,NSMenuItemValidation {
    var window:NSWindow!
    let s=Session()
    var monitor:Any?
    var incoming:URL?
    var observer:AnyCancellable?
    func applicationWillFinishLaunching(_ notification:Notification){
        // Compile on a worker while AppKit constructs the window and menus.
        // Bring up ImageIO on a worker, not on the first photo's preview queue.
        DispatchQueue.global(qos:.utility).async {
            _ = CGImageSourceCopyTypeIdentifiers()
            if let icon=Bundle.main.url(forResource:"RawLens",withExtension:"icns") {
                _ = thumbnail(icon,edge:32)
            }
        }
        if s.opts.metal {
            DispatchQueue.global(qos:.userInitiated).async { _ = RLMetalStatus() }
        }
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        let w=NSWindow(contentRect:NSRect(x:0,y:0,width:1220,height:780),styleMask:[.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window=w
        w.title="RawLens";w.titlebarAppearsTransparent=true;w.titleVisibility = .hidden;w.titlebarSeparatorStyle = .none
        w.appearance=NSAppearance(named:.darkAqua)
        w.backgroundColor=NSColor(white:0.113,alpha:1)
        w.isReleasedWhenClosed=false
        w.contentView=NSHostingView(rootView:Workbench(s:s))
        w.minSize=NSSize(width:880,height:560)
        if let screen=NSScreen.main?.visibleFrame {
            w.setContentSize(NSSize(width:min(1260,screen.width*0.93),height:min(830,screen.height*0.90)))
        }
        w.center();w.setFrameAutosaveName("RawLensDesktop")
        s.showWindow={ [weak self] in self?.show() }
        observer=s.objectWillChange.receive(on:DispatchQueue.main).sink { [weak self] in
            guard let self else{return}
            let name=self.s.url?.lastPathComponent ?? self.s.folder?.lastPathComponent
            let title=name.map{$0+"  —  RawLens"} ?? "RawLens"
            if w.title != title {w.title=title}
        }
        menus()
        UpdateController.shared.start()
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.flagsChanged]){ [weak self] e in
            guard let self,e.window==self.window,self.window.isKeyWindow,self.window.attachedSheet==nil,NSApp.modalWindow==nil else{return e}
            if e.type == .flagsChanged {self.s.view.modifierChanged();return e}
            // Digits, +/- and Delete belong to the field editor while typing.
            if let editor=self.window.firstResponder as? NSTextView,editor.isEditable {return e}
            return self.s.handle(e) ? nil:e
        }
        show()
        if let failure=s.marks.failure{s.alert("标记读取失败",failure)}
        if let incoming{s.open(incoming)}
        else if CommandLine.arguments.count>1,CommandLine.arguments[1].hasPrefix("/") {
            s.open(URL(fileURLWithPath:CommandLine.arguments[1]))
        }
    }
    func show(){window?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func application(_ sender:NSApplication,open urls:[URL]){
        guard let first=urls.first else{return}
        if window==nil {incoming=first}else{s.open(first)}
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if s.busy {
            let a=NSAlert();a.messageText="正在处理文件，确定退出吗？";a.informativeText="退出会中断当前操作。"
            a.addButton(withTitle:"继续等待");a.addButton(withTitle:"退出")
            if a.runModal() != .alertSecondButtonReturn {return .terminateCancel}
        }
        return .terminateNow
    }
    func menus(){
        let bar=NSMenu()
        func menu(_ name:String)->NSMenu{
            let m=NSMenu(title:name);let item=NSMenuItem();bar.addItem(item);item.submenu=m;return m
        }
        let a=menu("RawLens")
        a.addItem(withTitle:"关于 RawLens",action:#selector(about),keyEquivalent:"").target=self
        a.addItem(withTitle:"检查更新…",action:#selector(checkUpdates),keyEquivalent:"").target=self
        a.addItem(.separator())
        a.addItem(withTitle:"隐藏 RawLens",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        a.addItem(withTitle:"退出 RawLens",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let f=menu("文件")
        f.addItem(withTitle:"打开照片或文件夹…",action:#selector(choose),keyEquivalent:"o").target=self
        let ps=f.addItem(withTitle:"用 Photoshop 打开原片",action:#selector(photoshop),keyEquivalent:"p")
        ps.target=self
        ps.keyEquivalentModifierMask=[.command,.shift]
        f.addItem(withTitle:"请求访达高清缩略图…",action:#selector(finderPreviews),keyEquivalent:"").target=self
        f.addItem(withTitle:"在访达中显示",action:#selector(reveal),keyEquivalent:"r").target=self
        f.addItem(withTitle:"复制已保留的原片…",action:#selector(exportPhotos),keyEquivalent:"e").target=self
        f.addItem(withTitle:"导出评分副本…",action:#selector(exportRatings),keyEquivalent:"").target=self
        f.addItem(withTitle:"关闭文件夹",action:#selector(closeFolder),keyEquivalent:"").target=self
        f.addItem(withTitle:"清除最近记录",action:#selector(clearRecent),keyEquivalent:"").target=self
        f.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit=menu("编辑")
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let v=menu("显示")
        v.addItem(withTitle:"切换网格与单张",action:#selector(grid),keyEquivalent:"2").target=self
        v.addItem(withTitle:"适应窗口",action:#selector(fit),keyEquivalent:"0").target=self
        v.addItem(withTitle:"实际像素",action:#selector(actual),keyEquivalent:"1").target=self
        v.addItem(withTitle:"显示相机对焦点",action:#selector(focus),keyEquivalent:"j").target=self
        let inspect=v.addItem(withTitle:"放大到对焦点",action:#selector(inspectFocus),keyEquivalent:"j")
        inspect.target=self;inspect.keyEquivalentModifierMask=[.command,.shift]
        v.addItem(withTitle:"显示或隐藏信息",action:#selector(toggle),keyEquivalent:"i").target=self
        v.addItem(withTitle:"进入全屏幕",action:#selector(NSWindow.toggleFullScreen(_:)),keyEquivalent:"f").keyEquivalentModifierMask=[.command,.control]
        let help=menu("帮助")
        help.addItem(withTitle:"选片快捷键",action:#selector(keys),keyEquivalent:"?").target=self
        help.addItem(withTitle:"Metal 设备与状态",action:#selector(device),keyEquivalent:"").target=self
        NSApp.mainMenu=bar
    }
    @MainActor @objc func checkUpdates(){UpdateController.shared.check()}
    @objc func device(){s.alert("Metal",RLMetalStatus())}
    @objc func clearRecent(){s.forgetRecent()}
    @objc func closeFolder(){s.closeFolder()}
    @objc func choose(){s.choose()}
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        if item.action == #selector(exportPhotos) {
            item.title=s.grid ? "一键拷卡…":"复制已保留的原片…"
            return !s.busy && (s.grid ? s.keptInFolder:s.count)>0
        }
        if item.action == #selector(focus) {
            item.state=s.showFocus ? .on:.off
            return s.url != nil && !s.grid
        }
        if item.action == #selector(inspectFocus) {return !s.grid && !s.focusAreas.isEmpty}
        if item.action == #selector(photoshop) {return s.url != nil && !s.openingPS && !s.busy}
        if item.action == #selector(finderPreviews) {
            item.title=s.requestingPreviews ? "停止请求访达缩略图":"请求访达高清缩略图…"
            return s.requestingPreviews || (!s.list.isEmpty && !s.busy)
        }
        return true
    }
    @objc func photoshop(){s.openPhotoshop()}
    @objc func finderPreviews(){s.finderPreviews()}
    @objc func reveal(){s.reveal()}
    @objc func exportRatings(){if s.folder != nil{s.exportRatings()}}
    @objc func exportPhotos(){s.copyKept()}
    @objc func grid(){s.toggleGrid()}
    @objc func focus(){s.toggleFocus()}
    @objc func inspectFocus(){s.inspectFocus()}
    @objc func fit(){if !s.grid{s.view.setZoom(nil)}}
    @objc func actual(){if !s.grid{s.view.setZoom(1)}}
    @objc func toggle(){if !s.grid{s.info.toggle()}}
    private lazy var aboutWindow = AboutPanel()
    @objc func about(){aboutWindow.makeKeyAndOrderFront(nil)}
    @objc func keys(){s.alert("选片快捷键","O　打开文件夹或照片\n← / →　上一张 / 下一张\nZ / F　实际像素 / 适应窗口\n⌘J　显示或隐藏对焦点\n⇧⌘J　放大到对焦点\n单击直达 100%，再单击或右键适应窗口\n⌘2　切换网格与单张，Esc 返回单张\n滚轮或捏合缩放，放大后拖动平移\n\(s.opts.key.uppercased()) / 空格　切换保留\n1–5　评分，再按一次或按 0 清除\nDelete　移到废纸篓（需确认）\n⇧⌘P　用 Photoshop 打开原片\n⌘E　网格中一键拷卡，单张中复制已保留的原片\nI　切换信息面板\nL　锁定或释放 AgX 增益\nS / D　锐化 / 去马赛克\nC / P　相机矩阵 / DCP\n\n点左上角圆圈保留，点网格下方星星评分。\n在星级菜单可恢复文件评分。星级和保留彼此独立。")}
}
let app=NSApplication.shared
let delegate=Delegate()
app.delegate=delegate
app.setActivationPolicy(.regular)
app.run()
