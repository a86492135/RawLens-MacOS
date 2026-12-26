import SwiftUI
import UniformTypeIdentifiers

let accent = Color(red:0.12,green:0.47,blue:0.97)
let base = Color(red:0.064,green:0.075,blue:0.098)
private let raised = Color(white:0.14)

private func ease(_ duration:Double)->Animation? {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil :
        .timingCurve(0.19,0.78,0.22,1,duration:duration)
}
private let pageTransition=AnyTransition.opacity.combined(with:.scale(scale:0.987))

final class Cell:ObservableObject {
    @Published var photo:NSImage?
    let id=UUID()
}
struct Thumb:View,Equatable {
    let url:URL
    let pipe:Pipeline
    let selected:Bool
    let mark:Mark
    var tile=false
    @StateObject private var cell=Cell()
    static func == (lhs:Thumb,rhs:Thumb)->Bool {
        lhs.url==rhs.url && lhs.pipe===rhs.pipe && lhs.tile==rhs.tile &&
        lhs.selected==rhs.selected && lhs.mark==rhs.mark
    }
    private func load(){
        pipe.subscribe(url,tile:tile,client:cell.id){ [weak cell] image in cell?.photo=image }
    }
    var body:some View {
        Group{
            ZStack{
                if let photo=cell.photo {
                    Image(nsImage:photo).resizable().aspectRatio(contentMode:tile ? .fit:.fill)
                }
                else {Image(systemName:"photo").foregroundStyle(.secondary)}
            }.frame(maxWidth:tile ? .infinity:100,maxHeight:tile ? .infinity:65)
                .frame(width:tile ? nil:100,height:tile ? nil:65).clipped().background(Color.black.opacity(0.36))
                .overlay(alignment:.topLeading){
                    if mark.keep{Image(systemName:"checkmark.circle.fill").foregroundStyle(.black,accent).padding(4)}
                }
                .overlay(alignment:.bottomLeading){
                    if !tile && mark.stars>0{
                        Text(String(repeating:"★",count:mark.stars)).font(.system(size:11,weight:.semibold))
                            .foregroundStyle(.yellow).padding(.horizontal,5).padding(.vertical,2)
                            .background(.black.opacity(0.77),in:Capsule()).padding(4)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius:10))
        }.padding(3)
            .background(selected ? accent:.clear,in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).stroke(selected ? Color.white:.clear,lineWidth:2))
            .scaleEffect(selected || tile ? 1:0.94)
            .shadow(color:selected ? accent.opacity(0.54):.clear,radius:5)
            .animation(ease(0.21),value:selected)
            .onAppear{load()}.onDisappear{pipe.unsubscribe(url,client:cell.id);cell.photo=nil}
    }
}

// Keep the scroll extent for the entire folder, but give SwiftUI only the
// cells in and just beyond the clip. Selection no longer walks all the IDs.
private struct VisibleStrip:View {
    struct Item:Equatable,Identifiable {
        let id:URL
        let index:Int
        let selected:Bool
        let mark:Mark
    }
    let items:[Item]
    let session:Session
    var body:some View {
        HStack(spacing:0) {
            ForEach(items){ item in
                Button {
                    guard session.list.indices.contains(item.index),
                          session.list[item.index]==item.id else{return}
                    session.select(item.index)
                } label:{
                    Thumb(url:item.id,pipe:session.pipe,selected:item.selected,mark:item.mark).equatable()
                }.buttonStyle(.plain).frame(width:FilmstripLayout.step,height:78)
                    .help(item.id.lastPathComponent).accessibilityLabel(item.id.lastPathComponent)
            }
        }
    }
}
private final class StripScroller:NSScrollView {
    private let track=NSView()
    private var host:NSHostingView<VisibleStrip>?
    private weak var session:Session?
    private var selected:Int?
    private var lastWidth:CGFloat=0
    private var syncing=false
    override init(frame:NSRect){
        super.init(frame:frame)
        drawsBackground=false
        hasVerticalScroller=false
        hasHorizontalScroller=false
        verticalScrollElasticity = .none
        documentView=track
        contentView.postsBoundsChangedNotifications=true
        NotificationCenter.default.addObserver(self,selector:#selector(updateCells),
            name:NSView.boundsDidChangeNotification,object:contentView)
    }
    required init?(coder:NSCoder){fatalError()}
    override func layout(){super.layout();sync()}
    func sync(_ model:Session?=nil){
        if let model {session=model}
        guard let session,!syncing,contentSize.width>0 else{return}
        syncing=true
        defer {syncing=false;updateCells()}
        let width=contentSize.width
        let layout=FilmstripLayout(count:session.list.count,width:width)
        let size=NSSize(width:layout.total,height:contentSize.height)
        let resized=track.frame.size.width != size.width || lastWidth != width
        if track.frame.size != size {track.setFrameSize(size)}
        if resized || selected != session.index {
            let x=layout.centered(on:session.index)
            contentView.scroll(to:NSPoint(x:x,y:0))
            reflectScrolledClipView(contentView)
            selected=session.index
        }
        lastWidth=width
    }
    @objc private func updateCells(){
        guard !syncing,let session,contentSize.width>0 else{return}
        let layout=FilmstripLayout(count:session.list.count,width:contentSize.width)
        let range=layout.visible(at:contentView.bounds.minX)
        let items=range.map{ i in
            let url=session.list[i]
            return VisibleStrip.Item(id:url,index:i,selected:i==session.index,mark:session.marks[url])
        }
        if let host {
            if host.rootView.items != items {host.rootView=VisibleStrip(items:items,session:session)}
        }else{
            let view=NSHostingView(rootView:VisibleStrip(items:items,session:session))
            view.sizingOptions=[]
            track.addSubview(view)
            host=view
        }
        let step=FilmstripLayout.step
        let frame=NSRect(x:CGFloat(range.lowerBound)*step,y:0,width:CGFloat(range.count)*step,height:78)
        if host?.frame != frame {host?.frame=frame}
    }
}
private struct Filmstrip:NSViewRepresentable {
    @ObservedObject var session:Session
    func makeNSView(context:Context)->StripScroller {StripScroller(frame:.zero)}
    func updateNSView(_ scroll:StripScroller,context:Context){scroll.sync(session)}
}
struct Strip:View {
    @ObservedObject var s:Session
    var body:some View {
        HStack(spacing:10){
            VStack(alignment:.leading,spacing:4){
                Text(s.filter.rawValue).font(.caption).foregroundStyle(.secondary)
                Text("\(s.list.count) 张").font(.headline)
                Text("保留 \(s.count)").font(.caption).foregroundStyle(.secondary)
            }.padding(.leading,14).fixedSize()
            Divider().frame(height:54)
            Filmstrip(session:s).frame(maxWidth:.infinity).frame(height:78)
        }.padding(.trailing,10).frame(height:92)
        .background(.ultraThinMaterial)
        .background(GlassLight()).clipShape(RoundedRectangle(cornerRadius:21,style:.continuous))
        .panel(21).padding(.horizontal,16).padding(.vertical,8)
    }
}

struct RatingMenu:View {
    @ObservedObject var s:Session
    var body:some View {
        Menu {
            if let u=s.url {
                let saved=s.marks.ratings[u]
                if let n=saved?.embedded {Text("原片  \(n) 星")}
                if let n=saved?.sidecar {Text("XMP  \(n) 星")}
                Button("清除评分   0"){s.edit(0)}
                Button("恢复文件评分"){s.restoreRating(u)}.disabled(!s.marks.overridden(u))
                Divider()
            }
            Button("导出评分副本…"){s.exportRatings()}.disabled(s.scanning || s.list.isEmpty)
        } label: {
            let u=s.url
            Text(u.map{s.marks.overridden($0) ? "本机":s.marks.ratings[$0]?.origin ?? "评分"} ?? "评分")
                .font(.system(size:11,weight:.medium))
        }.menuStyle(.borderlessButton).fixedSize()
            .help("评分来源和导出 · 本机评分优先，其次是 XMP 和原片")
    }
}

struct PhotoshopButton:View {
    @ObservedObject var s:Session
    var body:some View {
        Button { s.openPhotoshop() } label:{
            HStack(spacing:5) {
                Text("Ps").font(.system(size:12,weight:.bold)).foregroundStyle(Color(red:0.25,green:0.76,blue:1))
                    .frame(width:22,height:22).background(Color(red:0,green:0.11,blue:0.23),in:RoundedRectangle(cornerRadius:5))
                Text("导入 PS").font(.system(size:12,weight:.medium))
            }.fixedSize().padding(.trailing,9).padding(.leading,3).padding(.vertical,3)
                .background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(s.busy || s.url==nil || s.openingPS)
            .accessibilityLabel("导入 PS").help("用 Photoshop 打开当前原片  ⇧⌘P")
    }
}
struct Workbench:View {
    @ObservedObject var s:Session

    func icon(_ title:String,_ name:String,_ action:@escaping()->Void)->some View{
        Button(action:action){ Image(systemName:name).font(.system(size:15,weight:.medium)).frame(width:25,height:28).contentShape(Rectangle()) }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
    func option(_ title:String,_ key:WritableKeyPath<Options,Bool>)->some View{
        Button{ s.change{$0[keyPath:key].toggle()} } label:{
            if s.opts[keyPath:key] {Label(title,systemImage:"checkmark")}else{Text(title)}
        }
    }
    var settings:some View {
        Menu{
            option("优先使用系统 RAW",\.systemRaw)
            Divider()
            option("Metal 加速",\.metal)
            option("去马赛克   D",\.demosaic)
            Menu("去马赛克算法"){
                ForEach([11,12,4,3,2,0],id:\.self){i in
                    let name=[11:"Metal 边缘导向 / CPU DHT",12:"AAHD",4:"DCB",3:"AHD",2:"PPG",0:"双线性"][i]!
                    Button((s.opts.quality==Int32(i) ? "✓  ":"")+name){s.change{$0.quality=Int32(i)}}
                }
            }
            option("X-Trans 加速（实验）   X",\.xtrans)
            option("捕获锐化   S",\.sharpen)
            option("抑制亮度噪点",\.luma)
            option("自动彩噪抑制",\.chroma)
            option("小波降噪（CPU）",\.noise)
            Divider()
            Menu("预览曝光  "+Options.evText(s.opts.ev)){
                ForEach(s.opts.evPresets,id:\.self){value in
                    Button((s.opts.ev==value ? "✓  ":"")+Options.evText(value)+(value==Options.defaultEV ? "  默认":"")){
                        s.change{$0.ev=value}
                    }
                }
            }.disabled(!s.opts.demosaic || !s.raw)
            option("优先嵌入矩阵   C",\.embedded)
            option("优先 Adobe Standard DCP   P",\.dcp).disabled(!s.opts.demosaic)
            Button(s.opts.lock==0 ? "锁定 AgX 增益   L":"释放增益   L"){s.lockGain()}.disabled(!s.opts.demosaic)
            Divider()
            option("预取相邻照片",\.prefetch)
            option("显示直方图",\.histogram)
            Menu("保留快捷键"){
                ForEach(Array("qabeg hjkmruvwy6789".filter{$0 != " "}),id:\.self){k in
                    Button((s.opts.key==String(k) ? "✓  ":"")+String(k).uppercased()){s.opts.key=String(k);s.opts.save()}
                }
            }
            Button("解码设备…"){s.alert("Metal",RLMetalStatus())}
            Button("恢复默认设置"){s.change{$0=Options()}}
        }label:{Image(systemName:"slider.horizontal.3").font(.system(size:16))}
        .menuStyle(.borderlessButton).fixedSize().help("显影与浏览设置")
    }
    var top:some View {
        HStack(spacing:9){
            icon("返回首页","house",s.closeFolder)
            icon("打开照片或文件夹  ⌘O","folder",s.choose)
            if s.scopes.count>2 {
                Picker("文件格式",selection:Binding(get:{s.scope},set:{s.setScope($0)})){
                    ForEach(s.scopes,id:\.self){type in Text(type.rawValue).tag(type)}
                }.labelsHidden().frame(width:100).help("混合浏览或按文件格式筛选")
            }
            Picker("筛选照片",selection:Binding(get:{s.filter},set:{s.refilter($0)})){
                ForEach(Filter.allCases,id:\.self){f in Text(f.rawValue).tag(f)}
            }.labelsHidden().frame(width:106)
            Color.clear.frame(width:16,height:16).overlay {
                if s.scanning {ProgressView().controlSize(.small).help("正在后台读取照片星级")}
            }
            if s.grid {
                Text(s.folder?.lastPathComponent ?? "").font(.headline).lineLimit(1).truncationMode(.middle)
                Text("\(s.list.count) 张").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
            }else{
            Spacer(minLength:0)
            VStack(spacing:3){
                Text(s.url?.lastPathComponent ?? "没有照片").font(.headline).lineLimit(1).truncationMode(.middle)
                let size=s.current?.rows.first(where:{$0.first=="大小"})?.last
                Text(["\(s.list.isEmpty ? 0:s.index+1) / \(s.list.count)",s.url?.pathExtension.uppercased(),size].compactMap{$0}.joined(separator:"   ·   "))
                    .monospacedDigit().font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity).help(s.url?.path ?? "")
            }
            Button(action:s.toggleGrid){
                Label(s.grid ? "单张":"网格",systemImage:s.grid ? "rectangle":"square.grid.2x2")
                    .font(.system(size:12,weight:.medium)).frame(width:67,height:27)
                    .background(s.grid ? accent:Color.white.opacity(0.09),in:Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).help(s.grid ? "返回单张  ⌘2 / Esc":"网格预览当前列表  ⌘2")
            if s.grid{
                Button(action:s.copyKept){
                    Label("一键拷卡 · \(s.keptInFolder)",systemImage:"externaldrive.badge.plus")
                        .font(.system(size:12,weight:.semibold)).monospacedDigit().fixedSize()
                }.buttonStyle(.borderedProminent).disabled(s.busy || s.keptInFolder==0)
                    .help("点击照片左上角圆圈保留，拷贝整个文件夹中已保留的原片  ⌘E")
                Picker("缩略图大小",selection:$s.tileSize){
                    Text("小").tag(112);Text("中").tag(168);Text("大").tag(234)
                }.pickerStyle(.segmented).labelsHidden().frame(width:136)
            }else{
            icon("显示或隐藏相机对焦点  ⌘J","viewfinder",s.toggleFocus)
                .foregroundStyle(s.showFocus ? Color.orange:Color.primary)
                .background(s.showFocus ? Color.orange.opacity(0.15):.clear,in:RoundedRectangle(cornerRadius:7))
                .accessibilityValue(s.showFocus ? "已打开":"已关闭").disabled(s.url==nil)
            icon("缩小  −","minus.magnifyingglass"){s.view.step(0.8)}
            Button{ s.view.toggleZoom() }label:{
                ZoomReadout(viewport:s.view).frame(width:54,height:16).allowsHitTesting(false)
                    .padding(4).panel(14).contentShape(Rectangle())
            }.buttonStyle(.plain).help("实际像素 Z / 适应窗口 F")
            icon("放大  +","plus.magnifyingglass"){s.view.step(1.25)}
            icon("适应窗口  F","arrow.down.right.and.arrow.up.left"){s.view.setZoom(nil)}
            Divider().frame(height:20)
            settings
            icon("照片信息  I","sidebar.right"){s.info.toggle()}.foregroundStyle(s.info ? accent:.primary)
            }
        }.padding(.horizontal,15).frame(height:51).background(base)
    }
    func arrow(_ delta:Int)->some View{
        Button{s.move(delta)}label:{
            Image(systemName:delta<0 ? "chevron.left":"chevron.right").font(.system(size:15,weight:.semibold))
                .frame(width:34,height:34).background(.black.opacity(0.48),in:Circle())
                .overlay(Circle().stroke(.white.opacity(0.22))).contentShape(Circle())
        }.buttonStyle(.plain).help(delta<0 ? "上一张":"下一张")
    }
    var actions:some View {
        HStack(spacing:11){
            icon("上一张  ←","chevron.left"){s.move(-1)}.disabled(s.index==0)
            Text("\(s.list.isEmpty ? 0:s.index+1) / \(s.list.count)").monospacedDigit()
            icon("下一张  →","chevron.right"){s.move(1)}.disabled(s.index+1>=s.list.count)
            Divider().frame(height:18)
            HStack(spacing:0){ForEach(1...5,id:\.self){i in
                icon("\(i) 星",i<=s.mark.stars ? "star.fill":"star"){s.edit(i)}.foregroundStyle(i<=s.mark.stars ? Color.yellow:Color.secondary)
            }}
            RatingMenu(s:s)
            Button {s.edit()} label:{
                Label(s.mark.keep ? "已保留":"保留",systemImage:s.mark.keep ? "checkmark.circle.fill":"circle").frame(width:78,height:21)
            }.foregroundStyle(s.mark.keep ? accent:.primary).help("保留  \(s.opts.key.uppercased()) / 空格")
            Spacer()
            ViewThatFits(in:.horizontal) {
                Text("已保留 \(s.count) 张").foregroundStyle(accent).fixedSize()
                EmptyView()
            }
            PhotoshopButton(s:s)
            icon("在访达中显示","folder.badge.magnifyingglass",s.reveal)
            icon("复制已保留的原片","square.and.arrow.up",s.copyKept).disabled(s.count==0)
            Menu{
                Button("当前照片移到废纸篓…"){s.trash(bulk:false)}
                Divider()
                Button("清理未保留的 \(s.bulkType)（\(s.bulkCount) 张）…"){s.trash(bulk:true)}.disabled(s.filter != .all || s.bulkCount==0 || s.scanning || s.marks.failure != nil)
            }label:{Image(systemName:"trash").font(.system(size:15))}.menuStyle(.borderlessButton).fixedSize()
        }.padding(.horizontal,16).frame(height:46).background(raised).disabled(s.url==nil)
    }
    var stage:some View {
        ZStack{
            Viewer(viewport:s.view,image:s.current?.image ?? s.quick,preview:s.current==nil,file:s.url,
                   proxy:s.current?.fitImage,focus:s.showFocus ? s.focusAreas:[])
                .frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                .overlay(alignment:.topLeading) {
                    if s.showFocus,s.url != nil {
                        HStack(spacing:9){
                            Image(systemName:"viewfinder").foregroundStyle(s.focusAreas.isEmpty ? Color.secondary:.orange)
                            Text(s.focusStatus)
                            if !s.focusAreas.isEmpty {
                                Divider().frame(height:13)
                                Button(action:s.inspectFocus){
                                    Label("放大",systemImage:"plus.magnifyingglass")
                                }.buttonStyle(.plain).help("放大到相机记录的首个对焦点  ⇧⌘J")
                            }
                            Button(action:s.toggleFocus){
                                Image(systemName:"xmark").font(.system(size:10,weight:.semibold)).frame(width:16,height:18)
                            }.buttonStyle(.plain).accessibilityLabel("隐藏对焦点")
                        }.font(.system(size:12,weight:.medium))
                            .padding(.horizontal,12).frame(height:33)
                            .background(.black.opacity(0.72),in:Capsule()).padding(14)
                    }
                }
            HStack{
                if s.index>0 {arrow(-1)}
                Spacer()
                if s.index+1<s.list.count {arrow(1)}
            }.padding(.horizontal,12)
            if s.url==nil {
                VStack {Text(s.scanning ? "正在读取评分…":"没有符合条件的照片");Button("显示全部"){s.refilter(.all)}}
            }else if let f=s.current {
                if f.image==nil {
                    VStack(spacing:14){
                        Image(systemName:"exclamationmark.triangle").font(.largeTitle)
                        Text(f.error);Button("重新读取"){s.select(s.index)}
                    }
                } else if f.previewOnly {
                    HStack(spacing:10) {
                        Label(s.opts.demosaic ? "仅显示相机内嵌预览" : "无可用 CFA 数据  ·  相机内嵌预览",
                              systemImage:"exclamationmark.triangle").help(f.error)
                        if s.opts.demosaic {
                            Button("重试显影"){s.select(s.index)}
                        } else {
                            Button("开启显影"){s.change{$0.demosaic=true}}
                        }
                    }.font(.callout).padding(10).background(.black.opacity(0.76),in:Capsule())
                        .frame(maxHeight:.infinity,alignment:.bottom).padding()
                }
            }else{
                HStack{ProgressView().controlSize(.small);Text(s.quick==nil ? "正在读取…":"预览 · 正在解码全尺寸…")}
                    .padding(10).background(.black.opacity(0.7),in:Capsule()).frame(maxHeight:.infinity,alignment:.bottom).padding().allowsHitTesting(false)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
    }
    var body:some View{
        ZStack{
            if s.folder==nil {Home(s:s).transition(pageTransition)}
            else {
                VStack(spacing:0){
                    top
                    if s.grid {FolderGrid(s:s).id(s.folderVersion).transition(.opacity)}
                    else {HStack(spacing:0){
                        VStack(spacing:0){
                            stage
                            if !s.info {actions}
                            Strip(s:s).id(s.folderVersion)
                        }
                        if s.info{Inspector(s:s).transition(.move(edge:.trailing).combined(with:.opacity))}
                    }.transition(pageTransition)}
                }.background(Color(white:0.043))
                    .animation(ease(0.23),value:s.grid)
                    .animation(ease(0.20),value:s.info)
                    .transition(pageTransition)
            }
            if !s.note.isEmpty{Text(s.note).padding(12).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)}
            if s.busy {Color.black.opacity(0.4);ProgressView(s.copyStatus ?? "正在处理…").padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))}
        }
        .animation(ease(0.25),value:s.folder==nil)
        .overlay(RoundedRectangle(cornerRadius:10).stroke(s.dropping ? accent:.clear,lineWidth:3))
        .onDrop(of:[UTType.fileURL],isTargeted:$s.dropping){providers in
            guard let first=providers.first else{return false}
            _=first.loadObject(ofClass:URL.self){url,_ in if let url {DispatchQueue.main.async{s.open(url)}}}
            return true
        }.preferredColorScheme(.dark)
    }
}
