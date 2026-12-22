import SwiftUI
import UniformTypeIdentifiers

private let accent = Color(red:0.38,green:0.83,blue:0.76)
private let base = Color(white:0.113)
private let raised = Color(white:0.15)

struct Histogram: View {
    let bins:[UInt32]
    var body:some View {
        Canvas { ctx,size in
            guard bins.count==1024 else{return}
            let peak = sqrt(Double(max(1,bins.prefix(768).sorted()[759])))
            for i in 1...3 {
                let x=size.width*Double(i)/4
                ctx.fill(Path(CGRect(x:x,y:0,width:1,height:size.height)),with:.color(.white.opacity(0.12)))
            }
            ctx.blendMode = .plusLighter
            for (i,color) in [Color.red,.green,.blue,.white].enumerated(){
                var p=Path();p.move(to:CGPoint(x:0,y:size.height))
                for j in 0..<256 {
                    let val=Double(bins[256*i+j])
                    p.addLine(to:CGPoint(x:size.width*Double(j)/255,y:size.height*(1-min(1,sqrt(val)/peak))))
                }
                p.addLine(to:CGPoint(x:size.width,y:size.height));p.closeSubpath()
                ctx.fill(p,with:.color(color.opacity(i==3 ? 0.12:0.53)))
            }
        }.frame(height:102).background(Color.black.opacity(0.36)).cornerRadius(6)
    }
}

struct Inspector:View {
    @ObservedObject var s:Session
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:13){
                Text(s.url?.lastPathComponent ?? "照片信息").font(.headline).lineLimit(2).textSelection(.enabled)
                if let f=s.current,let image=f.image {
                    Text("\(image.width.formatted(.number.grouping(.never))) × \(image.height.formatted(.number.grouping(.never)))")
                        .font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary)
                    if s.opts.histogram {Histogram(bins:f.hist)}
                    HStack{Text(f.engine).foregroundStyle(accent);Spacer();Text(String(format:"%.0f ms",f.ms)).monospacedDigit()}.font(.caption)
                    if f.gain>0 {
                        Button {s.lockGain()} label:{
                            HStack{
                                Image(systemName:s.opts.lock==0 ? "lock.open":"lock.fill")
                                Text(s.opts.lock==0 ? "AgX 自动增益":"AgX 增益已锁定")
                                Spacer();Text(String(format:"%.2f×",f.gain)).monospacedDigit()
                            }.padding(8).background(raised,in:RoundedRectangle(cornerRadius:6))
                        }.buttonStyle(.plain).help("锁定或释放增益  L")
                    }
                    Divider()
                    ForEach(Array(f.rows.enumerated()),id:\.offset) { _,row in
                        HStack(alignment:.firstTextBaseline,spacing:8){
                            Text(row[0]).foregroundStyle(.secondary).frame(width:66,alignment:.leading)
                            Text(row[1]).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }.font(.system(size:12))
                    }
                }else if s.url != nil && s.current==nil { Text("正在读取拍摄信息…").foregroundStyle(.secondary) }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
        }.frame(width:250).background(base)
    }
}

final class Cell:ObservableObject {
    @Published var photo:NSImage?
    var work:BlockOperation?
}
struct Thumb:View {
    let url:URL
    let pipe:Pipeline
    let selected:Bool
    let mark:Mark
    @StateObject private var cell=Cell()
    func load(){
        if let img=pipe.small.object(forKey:url as NSURL){cell.photo=img;return}
        let task=BlockOperation()
        cell.work=task
        task.addExecutionBlock { [weak task] in
            guard task?.isCancelled==false else{return}
            let cg=autoreleasepool{thumbnail(url,edge:290)}
            DispatchQueue.main.async {
                guard task?.isCancelled==false,let cg else{return}
                let img=NSImage(cgImage:cg,size:.zero)
                pipe.small.setObject(img,forKey:url as NSURL,cost:cg.bytesPerRow*cg.height)
                cell.photo=img
            }
        }
        pipe.thumbs.addOperation(task)
    }
    var body:some View {
        VStack(spacing:5){
            ZStack{
                if let photo=cell.photo {Image(nsImage:photo).resizable().scaledToFit()}
                else {Image(systemName:"photo").foregroundStyle(.secondary)}
            }.frame(width:108,height:72).background(Color.black.opacity(0.36))
                .overlay(alignment:.topLeading){
                    if mark.keep{Image(systemName:"checkmark.circle.fill").foregroundStyle(.black,accent).padding(4)}
                }
                .overlay(alignment:.bottomLeading){
                    if mark.stars>0{Text(String(repeating:"★",count:mark.stars)).font(.caption2).foregroundStyle(.yellow).padding(2).background(.black.opacity(0.7))}
                }.cornerRadius(4)
            Text(url.deletingPathExtension().lastPathComponent).font(.system(size:10,design:.monospaced)).lineLimit(1).truncationMode(.middle).frame(width:104)
                .foregroundStyle(selected ? accent:Color.secondary)
        }.padding(4).background(selected ? accent.opacity(0.12):.clear)
            .overlay(RoundedRectangle(cornerRadius:7).stroke(selected ? accent:.clear,lineWidth:1.5))
            .onAppear{load()}.onDisappear{cell.work?.cancel();cell.work=nil;cell.photo=nil}
    }
}

struct Strip:View {
    @ObservedObject var s:Session
    var body:some View {
        ScrollViewReader{ proxy in
            ScrollView(.horizontal,showsIndicators:false){
                LazyHStack(spacing:7){
                    ForEach(s.list.indices,id:\.self){ i in
                        let u=s.list[i]
                        Button {s.select(i)} label:{Thumb(url:u,pipe:s.pipe,selected:i==s.index,mark:s.marks[u]).id(u)}
                            .buttonStyle(.plain).id(i).help(u.lastPathComponent)
                    }
                }.padding(.horizontal,12)
            }.frame(height:114).background(base)
            .onChange(of:s.url){_ in proxy.scrollTo(s.index,anchor:.center)}
            .onAppear { if s.index>0 { DispatchQueue.main.async{proxy.scrollTo(s.index,anchor:.center)} } }
        }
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
            option("小波降噪（CPU）",\.noise)
            Divider()
            option("优先嵌入矩阵   C",\.embedded)
            option("优先 Adobe Standard DCP   P",\.dcp).disabled(!s.opts.agx)
            Button(s.opts.lock==0 ? "锁定 AgX 增益   L":"释放增益   L"){s.lockGain()}.disabled(!s.opts.agx)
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
    var welcome:some View {
        VStack(spacing:17){
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:94,height:94)
            Text("RawLens").font(.system(size:34,weight:.semibold,design:.rounded))
            Text("拖入照片或文件夹，开始选片").font(.title3).foregroundStyle(.secondary)
            Button{ s.choose() } label:{Label("打开照片文件夹",systemImage:"folder").padding(.horizontal,13).padding(.vertical,4)}
                .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black).controlSize(.large)
            Text("CR3   ·   ARW   ·   NEF   ·   RAF   ·   DNG   ·   JPEG").font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary)
            if !s.recent.isEmpty {
                Divider().frame(width:300).padding(.top,8)
                ForEach(s.recent,id:\.self){path in
                    Button{ s.open(URL(fileURLWithPath:path)) }label:{
                        HStack{Image(systemName:"clock");Text(URL(fileURLWithPath:path).lastPathComponent).lineLimit(1);Spacer();Image(systemName:"arrow.up.right")}
                            .frame(width:280)
                    }.buttonStyle(.plain).foregroundStyle(.secondary).help(path)
                }
                Button("清除最近记录"){s.forgetRecent()}.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(white:0.085))
    }
    var top:some View {
        HStack(spacing:13){
            icon("打开照片或文件夹  ⌘O","folder",s.choose)
            Text(s.folder?.lastPathComponent ?? "").lineLimit(1).truncationMode(.middle).font(.headline).help(s.folder?.path ?? "")
            Picker("",selection:Binding(get:{s.filter},set:{s.refilter($0)})){
                ForEach(Filter.allCases,id:\.self){f in Text(f.rawValue).tag(f)}
            }.labelsHidden().frame(width:113)
            Spacer()
            if s.raw {
                Picker("",selection:Binding(get:{s.opts.agx},set:{b in s.change{$0.agx=b}})){
                    Text("AgX").tag(true);Text("RawLens").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width:148).help("切换色调映射  T")
            }
            Divider().frame(height:20)
            icon("缩小  −","minus.magnifyingglass"){s.view.step(0.8)}
            Button(s.zoom.map{String(format:"%.0f%%",$0*100)} ?? "适应"){s.view.setZoom(s.zoom==nil ? 1:nil)}.frame(width:59).help("实际像素 Z / 适应窗口 F")
            icon("放大  +","plus.magnifyingglass"){s.view.step(1.25)}
            settings
            icon("照片信息  I","sidebar.right"){s.info.toggle()}.foregroundStyle(s.info ? accent:.primary)
        }.padding(.horizontal,16).frame(height:47).background(base)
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
            Button {s.edit()} label:{
                Label(s.mark.keep ? "已保留":"保留",systemImage:s.mark.keep ? "checkmark.circle.fill":"circle").frame(width:78,height:21)
            }.foregroundStyle(s.mark.keep ? accent:.primary).help("保留  \(s.opts.key.uppercased()) / 空格")
            Spacer()
            Text("已保留 \(s.count) 张").foregroundStyle(accent)
            icon("在访达中显示","folder.badge.magnifyingglass",s.reveal)
            icon("复制已保留的原片","square.and.arrow.up",s.copyKept).disabled(s.count==0)
            Menu{
                Button("当前照片移到废纸篓…"){s.trash(bulk:false)}
                Divider()
                Button("清理未保留的 \(s.all.count-s.count) 张…"){s.trash(bulk:true)}.disabled(s.filter != .all || s.count==s.all.count)
            }label:{Image(systemName:"trash").font(.system(size:15))}.menuStyle(.borderlessButton).fixedSize()
        }.padding(.horizontal,16).frame(height:46).background(raised).disabled(s.url==nil)
    }
    var stage:some View {
        ZStack{
            Viewer(viewport:s.view,image:s.current?.image ?? s.quick)
            if s.url==nil {
                VStack {Text("没有符合条件的照片");Button("显示全部"){s.refilter(.all)}}
            }else if let f=s.current {
                if f.image==nil {
                    VStack(spacing:14){
                        Image(systemName:"exclamationmark.triangle").font(.largeTitle)
                        Text(f.error);Button("重新读取"){s.select(s.index)}
                    }
                }
            }else{
                HStack{ProgressView().controlSize(.small);Text(s.quick==nil ? "正在读取…":"预览 · 正在解码全尺寸…")}
                    .padding(10).background(.black.opacity(0.7),in:Capsule()).frame(maxHeight:.infinity,alignment:.bottom).padding()
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var body:some View{
        ZStack{
            if s.folder==nil {welcome}
            else {
                VStack(spacing:0){
                    top
                    HStack(spacing:0){stage;if s.info{Inspector(s:s)}}
                    actions;Strip(s:s).id(s.folderVersion)
                }
            }
            if !s.note.isEmpty{Text(s.note).padding(12).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)}
            if s.busy {Color.black.opacity(0.4);ProgressView("正在处理…").padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))}
        }
        .overlay(RoundedRectangle(cornerRadius:10).stroke(s.dropping ? accent:.clear,lineWidth:3))
        .onDrop(of:[UTType.fileURL],isTargeted:$s.dropping){providers in
            guard let first=providers.first else{return false}
            _=first.loadObject(ofClass:URL.self){url,_ in if let url {DispatchQueue.main.async{s.open(url)}}}
            return true
        }.preferredColorScheme(.dark)
    }
}
