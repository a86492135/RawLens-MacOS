import SwiftUI

// Keep the light on the chrome. The photo canvas stays neutral.
struct GlassLight:View {
    var body:some View {
        ZStack {
            Color(red:0.058,green:0.075,blue:0.112)
            RadialGradient(colors:[Color(red:0.14,green:0.56,blue:0.82).opacity(0.40),.clear],
                           center:.topLeading,startRadius:0,endRadius:415)
            RadialGradient(colors:[Color.indigo.opacity(0.34),.clear],
                           center:UnitPoint(x:1,y:0.78),startRadius:0,endRadius:365)
        }.allowsHitTesting(false)
    }
}
extension View {
    func panel(_ r:CGFloat=15)->some View{
        let shape=RoundedRectangle(cornerRadius:r,style:.continuous)
        let fill=LinearGradient(colors:[.white.opacity(0.112),.white.opacity(0.045),.blue.opacity(0.035)],startPoint:.topLeading,endPoint:.bottomTrailing)
        let rim=LinearGradient(colors:[.white.opacity(0.32),.white.opacity(0.085),.white.opacity(0.17)],startPoint:.topLeading,endPoint:.bottomTrailing)
        return self.background(fill,in:shape).overlay(shape.strokeBorder(rim,lineWidth:0.85).allowsHitTesting(false))
    }
}
struct Histogram:View,Equatable {
    let bins:[UInt32]
    let raw:Bool
    var body:some View {
        VStack(spacing:6){
            Canvas {ctx,size in
                guard bins.count==1024 else{return}
                let peak=max(1.0,Double(bins.prefix(768).sorted()[761]))
                for i in 1...3 {
                    let x=size.width*Double(i)/4
                    ctx.fill(Path(CGRect(x:x,y:0,width:0.6,height:size.height)),with:.color(.white.opacity(0.10)))
                }
                ctx.blendMode = .plusLighter
                for (i,color) in [Color.red,.green,.blue,.white].enumerated(){
                    var line=Path()
                    for j in 0..<256 {
                        let point=CGPoint(x:size.width*Double(j)/255,y:size.height*(1-min(1,sqrt(Double(bins[i*256+j])/peak))))
                        if j==0{line.move(to:point)}else{line.addLine(to:point)}
                    }
                    if i==3 {ctx.stroke(line,with:.color(.white.opacity(0.86)),lineWidth:1)}
                    else{
                        line.addLine(to:CGPoint(x:size.width,y:size.height));line.addLine(to:CGPoint(x:0,y:size.height));line.closeSubpath()
                        ctx.fill(line,with:.color(color.opacity(0.46)))
                    }
                }
            }.frame(height:110).clipped()
            HStack(spacing:4){
                ForEach([Color.red,.green,.blue],id:\.self){c in Circle().fill(c).frame(width:5,height:5)}
                Text("RGB + 亮度");Spacer();Text(raw ? "全尺寸":"采样")
            }.font(.system(size:11)).foregroundStyle(.secondary)
        }.padding(14).panel(18)
    }
}
struct Inspector:View {
    @ObservedObject var s:Session
    func badge(_ text:String,_ color:Color)->some View {
        Text(text).lineLimit(1).font(.system(size:10,weight:.medium)).padding(.horizontal,6).padding(.vertical,3)
            .foregroundStyle(color).background(color.opacity(0.12),in:Capsule()).help(text)
    }
    func value(_ key:String,_ symbol:String,_ data:[String:String])->some View {
        HStack(spacing:12){
            Image(systemName:symbol).frame(width:19).font(.system(size:16)).foregroundStyle(Color(red:0.75,green:0.84,blue:1))
            VStack(alignment:.leading,spacing:5){
                Text(key).font(.system(size:11)).foregroundStyle(.secondary)
                Text(data[key] ?? "—").font(.system(size:15,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.74)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,14).frame(height:62)
    }
    func section(_ text:String)->some View{
        Text(text).font(.system(size:13,weight:.semibold)).foregroundStyle(.white.opacity(0.83)).padding(.top,9).padding(.leading,3)
    }
    func row(_ label:String,_ text:String)->some View{
        HStack(alignment:.firstTextBaseline,spacing:8){
            Text(label).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength:0)
            Text(text).multilineTextAlignment(.trailing).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        }.font(.system(size:13)).padding(.vertical,12)
    }
    @ViewBuilder func info(_ f:Photo,_ image:CGImage)->some View {
        let data=Dictionary(f.rows.filter{$0.count==2}.map{($0[0],$0[1])},uniquingKeysWith:{a,_ in a})
        let skip=["格式","大小","压缩","位深","焦距","光圈","快门","ISO","打开","解包","显影","转换","准备与其他"]
        let extra=f.rows.filter{$0.count==2 && !skip.contains($0[0])}
        let gpu=f.engine.hasPrefix("Metal")
        HStack(spacing:4){
            badge(data["格式"] ?? s.url?.pathExtension.uppercased() ?? "图像",.cyan)
            if let comp=data["压缩"] {badge(comp,.yellow)}
            badge(f.previewOnly ? "内嵌预览" : f.systemRaw ? "系统 RAW" : gpu ? "GPU":(s.raw ? "CPU":"ImageIO"),.mint)
            if let bits=data["位深"]{badge(bits,.white)}
            if let size=data["大小"]{badge(size,.white)}
        }.minimumScaleFactor(0.78)
        if s.opts.histogram {Histogram(bins:f.hist,raw:s.raw && !f.previewOnly).equatable()}
        section("曝光")
        VStack(spacing:0){
            HStack(spacing:0){value("焦距","scope",data);Divider().frame(height:32);value("光圈","camera.aperture",data)}
            Divider().padding(.horizontal,11)
            HStack(spacing:0){value("快门","stopwatch",data);Divider().frame(height:32);value("ISO","cellularbars",data)}
        }.padding(.vertical,3).panel(18)
        section("拍摄参数")
        VStack(spacing:0){
            ForEach(Array(extra.enumerated()),id:\.offset){_,pair in row(pair[0],pair[1]);Divider()}
            row("输出尺寸",String(format:"%d × %d  (%.1f MP)",image.width,image.height,Double(image.width*image.height)/1e6))
            if s.raw{
                ForEach(["压缩","位深"],id:\.self){k in
                    if let v=data[k]{Divider();row(k,v)}
                }
            }
        }.padding(.horizontal,16).panel(18)
        section("显影与预览")
        VStack(spacing:0){
            HStack{
                Text(f.engine).font(.system(size:12,weight:.medium)).foregroundStyle(.mint)
                Spacer()
                let adjustment=f.frame?.adjustmentMs ?? 0
                Text(adjustment>0 ? String(format:"调曝光 %.0f ms",adjustment) : String(format:"总计 %.0f ms",f.ms))
                    .font(.system(size:12)).monospacedDigit()
            }.padding(.vertical,14)
            if f.gain>0{
                Divider()
                Button{ s.lockGain() }label:{
                    HStack{
                        Label("AgX 增益",systemImage:s.opts.lock==0 ? "lock.open":"lock.fill")
                        Spacer()
                        Text(String(format:"%.3f×",f.gain)).monospacedDigit()
                        Text(s.opts.lock==0 ? "自动":"锁定").foregroundStyle(.secondary)
                    }.font(.system(size:13)).padding(.vertical,12).contentShape(Rectangle())
                }.buttonStyle(.plain).help("锁定或释放增益  L")
            }
            if f.gain>0{
                Divider()
                ExposureEditor(s:s)
            }
        }.padding(.horizontal,16).panel(18)
        if f.previewOnly {
            Text("当前仅供选片，未显影 RAW。评分和复制仍作用于原片。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        } else if s.raw {
            section("完整解码耗时")
            VStack(spacing:0){
                ForEach(["打开","解包","显影","转换","准备与其他"],id:\.self){k in
                    if let v=data[k]{row(k,v);Divider()}
                }
                row("总计",String(format:"%.0f ms",f.ms))
            }.monospacedDigit().padding(.horizontal,16).panel(18)
        }
    }
    var body:some View{
        VStack(spacing:0){
            ScrollView {
                VStack(alignment:.leading,spacing:12){
                    Text(s.url?.lastPathComponent ?? "照片信息").font(.system(size:15,weight:.semibold)).lineLimit(2).textSelection(.enabled)
                    if let f=s.current,let image=f.image{info(f,image)}
                    else if s.url != nil && s.current==nil {Text("正在读取拍摄信息…").foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity,alignment:.leading).padding(18)
            }
            Divider()
            VStack(spacing:10){
                HStack(spacing:4){
                    RatingMenu(s:s)
                    ForEach(1...5,id:\.self){i in
                        Button{ s.edit(i) } label:{
                            Image(systemName:i<=s.mark.stars ? "star.fill":"star")
                                .foregroundStyle(i<=s.mark.stars ? Color.yellow:Color.secondary)
                                .frame(width:23,height:22).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("\(i) 星").accessibilityLabel("\(i) 星").accessibilityValue(i<=s.mark.stars ? "已选":"未选")
                    }
                    Spacer()
                    PhotoshopButton(s:s)
                    Button(action:s.copyKept){Image(systemName:"square.and.arrow.up")}.disabled(s.count==0).help("复制已保留的原片  ⌘E")
                    Button(action:s.reveal){Image(systemName:"folder")}.help("在访达中显示  ⌘R")
                }.buttonStyle(.plain)
                Button{ s.trash(bulk:true) }label:{
                    Text("清理未保留的 \(s.bulkType)（\(s.bulkCount) 张）…").font(.system(size:12)).foregroundStyle(.red.opacity(0.93))
                        .frame(maxWidth:.infinity).frame(height:30).panel(16)
                }.disabled(s.filter != .all || s.bulkCount==0 || s.scanning || s.marks.failure != nil)
                HStack(spacing:8){
                    Button{ s.edit() }label:{
                        Label(s.mark.keep ? "已保留":"保留图片  "+s.opts.key.uppercased(),systemImage:s.mark.keep ? "checkmark.circle.fill":"checkmark.circle")
                            .frame(maxWidth:.infinity).frame(height:34).background(s.mark.keep ? Color.teal:accent,in:Capsule())
                    }
                    Button{ s.trash(bulk:false) }label:{
                        Text("删除图片  ⌫").frame(maxWidth:.infinity).frame(height:34).panel(17)
                    }.foregroundStyle(.red)
                }.font(.system(size:12,weight:.semibold))
            }.buttonStyle(.plain).padding(16).background(.thinMaterial).disabled(s.url==nil)
        }.frame(width:342)
        .background(.ultraThinMaterial).background(GlassLight())
        .overlay(alignment:.leading){Divider()}
    }
}


// Keep the editor in place when the visible frame and histogram change.
private struct ExposureEditor:View {
    @ObservedObject var s:Session
    private final class Entry:ObservableObject { @Published var value="" }
    @StateObject private var entry=Entry()
    @FocusState private var focused:Bool

    private var number:String {String(format:"%+.2f",s.opts.ev)}
    private func commit(step:Int=0) {
        let input=focused ? entry.value:number
        let parsed=input==number ? s.opts.ev:Options.parseExposure(input)
        focused=false
        if let parsed {
            var target=s.opts
            if parsed != target.ev {target.ev=parsed}
            if step != 0 {target.stepExposure(step)}
            if target.ev != s.opts.ev {s.change{$0.ev=target.ev}}
        } else {
            s.toast("请输入 −1 到 +1 之间的曝光值")
        }
        entry.value=number
    }
    private func stepButton(_ sign:Int)->some View {
        Button{commit(step:sign)}label:{
            Image(systemName:sign<0 ? "minus.circle":"plus.circle")
                .font(.system(size:16)).frame(width:24,height:26).contentShape(Rectangle())
        }
        .disabled(!focused && (sign<0 ? s.opts.ev <= -1:s.opts.ev>=1))
        .help(sign<0 ? "降低预览曝光  0.10 EV":"提高预览曝光  0.10 EV")
    }
    var body:some View {
        HStack(spacing:6){
            Text("预览曝光").foregroundStyle(.secondary)
            Spacer(minLength:0)
            if s.adjusting {ProgressView().controlSize(.mini).frame(width:12)}
            stepButton(-1)
            HStack(spacing:3){
                TextField("0.00",text:$entry.value)
                    .focused($focused).textFieldStyle(.plain)
                    .monospacedDigit().multilineTextAlignment(.center).frame(width:48)
                    .accessibilityLabel("预览曝光值")
                    .onSubmit{commit()}
                    .onExitCommand{entry.value=number;focused=false}
                    .onAppear{entry.value=number}
                    .onChange(of:s.opts.ev){_ in if !focused {entry.value=number}}
                    .onChange(of:focused){active in
                        if !active && entry.value != number {
                            if let n=Options.parseExposure(entry.value) {
                                if n != s.opts.ev {s.change{$0.ev=n}}
                            }else{s.toast("请输入 −1 到 +1 之间的曝光值")}
                            entry.value=number
                        }
                    }
                Text("EV").font(.system(size:11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal,6).frame(height:26)
            .background(.black.opacity(0.20),in:RoundedRectangle(cornerRadius:7))
            .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(focused ? Color.accentColor:Color.white.opacity(0.18)))
            .help("输入 −1 至 +1 之间的数值  回车确认  Esc 取消")
            .contextMenu{
                Button("归零"){entry.value="0";focused=false;s.change{$0.ev=0}}
                Button("恢复默认曝光"){entry.value="+0.60";focused=false;s.change{$0.ev=Options.defaultEV}}
            }
            stepButton(1)
        }.font(.system(size:13)).buttonStyle(.plain).padding(.vertical,10)
    }
}
