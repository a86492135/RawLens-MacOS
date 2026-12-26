import SwiftUI
import AppKit

struct LocalDisk:Identifiable {
    let url:URL,name:String,removable:Bool,free:Int64?
    var id:URL{url}
    static func mounted()->[LocalDisk]{
        let fm=FileManager.default
        let keys:Set<URLResourceKey>=[.volumeLocalizedNameKey,.volumeIsInternalKey,.volumeIsRemovableKey,.volumeIsLocalKey,.volumeAvailableCapacityKey]
        let start=URL(fileURLWithPath:"/",isDirectory:true)
        let urls=fm.mountedVolumeURLs(includingResourceValuesForKeys:nil,options:[.skipHiddenVolumes]) ?? []
        var seen=Set<String>()
        return ([start]+urls).compactMap{url -> LocalDisk? in
            let path=url.standardizedFileURL.path
            guard path=="/" || url.deletingLastPathComponent().path=="/Volumes",seen.insert(path).inserted else{return nil}
            let values=try? url.resourceValues(forKeys:keys)
            guard values?.volumeIsLocal != false else{return nil}
            let ext=path != "/" && (values?.volumeIsRemovable == true || values?.volumeIsInternal != true)
            return LocalDisk(url:url,name:values?.volumeLocalizedName ?? fm.displayName(atPath:path),removable:ext,free:values?.volumeAvailableCapacity.map(Int64.init))
        }.sorted{a,b in a.url.path=="/" ? b.url.path != "/" : b.url.path != "/" && a.name.localizedStandardCompare(b.name) == .orderedAscending}
    }
}
final class DiskList:ObservableObject {
    @Published var items=[LocalDisk]()
    @Published var revision=0
}

private struct HomeSurface:ViewModifier {
    let radius:CGFloat
    @Environment(\.accessibilityReduceTransparency) var solid
    @ViewBuilder func body(content:Content)->some View {
        let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
        if solid {
            content.background(Color(red:0.10,green:0.14,blue:0.20),in:shape)
        }else if #available(macOS 26.0,*) {
            content.glassEffect(.regular.tint(.black.opacity(0.24)),in:shape)
        }else{
            content.background(.regularMaterial,in:shape)
                .overlay(shape.strokeBorder(.white.opacity(0.18),lineWidth:0.8).allowsHitTesting(false))
        }
    }
}

private struct SourceRow:View {
    let icon:String,tint:Color,name:String,detail:String,path:String
    let action:()->Void
    private final class Highlight:ObservableObject { @Published var active=false }
    @StateObject private var hover=Highlight()
    var body:some View {
        Button(action:action) {
            HStack(spacing:13) {
                Image(systemName:icon).font(.system(size:17,weight:.medium))
                    .foregroundStyle(tint).frame(width:37,height:37)
                    .background(tint.opacity(0.16),in:RoundedRectangle(cornerRadius:11,style:.continuous))
                VStack(alignment:.leading,spacing:3) {
                    Text(name).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(.system(size:12)).foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:4)
                Image(systemName:"chevron.right").font(.system(size:11,weight:.semibold))
                    .foregroundStyle(.white.opacity(hover.active ? 0.95:0.46))
            }.padding(.horizontal,12).frame(height:59)
                .background(.white.opacity(hover.active ? 0.12:0),in:RoundedRectangle(cornerRadius:14))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover.active=$0}.help(path)
    }
}

struct Home:View {
    @ObservedObject var s:Session
    @StateObject private var disks=DiskList()
    private static let sunrise=NSImage(named:"Sunrise")
    @ViewBuilder private var landscape:some View {
        GeometryReader { geo in
            if let sunrise=Self.sunrise {
                Image(nsImage:sunrise).resizable().scaledToFill()
                    .frame(width:geo.size.width,height:geo.size.height,alignment:.topLeading).clipped()
            }else{GlassLight()}
            LinearGradient(stops:[.init(color:.clear,location:0.32),
                .init(color:.black.opacity(0.21),location:0.59),
                .init(color:.black.opacity(0.70),location:1)],startPoint:.top,endPoint:.bottom)
            LinearGradient(colors:[.clear,.black.opacity(0.16)],startPoint:.center,endPoint:.trailing)
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
    private var sources:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("存储设备").font(.system(size:17,weight:.semibold))
                Spacer()
                Button{disks.revision+=1}label:{
                    Image(systemName:"arrow.clockwise").font(.system(size:13,weight:.medium)).frame(width:28,height:28)
                        .background(.white.opacity(0.10),in:Circle())
                }.buttonStyle(.plain).help("刷新磁盘").accessibilityLabel("刷新磁盘")
            }.padding(.horizontal,12).padding(.bottom,7)
            ForEach(disks.items){ d in
                let free=d.free.map{"  ·  "+ByteCountFormatter.string(fromByteCount:$0,countStyle:.file)+" 可用"} ?? ""
                SourceRow(icon:d.removable ? "externaldrive.fill":"internaldrive.fill",
                          tint:d.removable ? .orange:.cyan,name:d.name,
                          detail:(d.removable ? "外接存储":"本机磁盘")+free,path:d.url.path) {s.choose(at:d.url)}
            }
            if !s.recent.isEmpty {
                Divider().padding(.horizontal,12).padding(.vertical,15)
                HStack {
                    Text("最近打开").font(.system(size:17,weight:.semibold))
                    Spacer()
                    Button("清除记录",action:s.forgetRecent).buttonStyle(.plain)
                        .font(.system(size:12)).foregroundStyle(.white.opacity(0.72)).help("仅清除列表，保留原片和标记")
                }.padding(.horizontal,12).padding(.bottom,8)
                ForEach(s.recent,id:\.self) { path in
                    let location=URL(fileURLWithPath:path,isDirectory:true)
                    SourceRow(icon:"folder.fill",tint:Color(red:0.46,green:0.77,blue:1),
                              name:location.lastPathComponent,
                              detail:(location.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath,
                              path:path){s.open(location)}
                }
            }
        }.padding(.horizontal,10).padding(.vertical,18)
    }
    private func introduction(_ size:CGSize)->some View {
        VStack(alignment:.leading,spacing:0) {
            Text("RawLens").font(.system(size:min(74,max(50,size.width*0.055)),weight:.bold,design:.rounded))
                .tracking(-2).shadow(color:.black.opacity(0.22),radius:8,y:2)
            Text("拖入照片或文件夹，开始选片").font(.system(size:16,weight:.medium))
                .foregroundStyle(.white.opacity(0.84)).padding(.top,5)
            Button(action:s.choose){
                HStack(spacing:10){
                    Image(systemName:"folder.fill")
                    Text("选择照片或文件夹")
                    Text("⌘O").font(.system(size:13,weight:.medium)).opacity(0.55).padding(.leading,8)
                }.font(.system(size:15,weight:.semibold))
                    .foregroundStyle(Color(red:0.06,green:0.11,blue:0.18))
                    .padding(.horizontal,23).frame(height:49).background(.white,in:Capsule())
                    .contentShape(Capsule())
            }.buttonStyle(.plain).padding(.top,size.height<600 ? 20:27).help("打开照片或文件夹  ⌘O")
        }
    }
    var body:some View {
        GeometryReader { geo in
            let size=geo.size
            let inset=min(84,max(40,size.width*0.057))
            let bottom=min(86,max(34,size.height*0.084))
            HStack(alignment:.bottom,spacing:24){
                introduction(size)
                Spacer(minLength:0)
                ViewThatFits(in:.vertical){
                    sources.fixedSize(horizontal:false,vertical:true)
                    ScrollView{sources}
                }.frame(width:min(420,max(330,size.width*0.32)))
                    .modifier(HomeSurface(radius:29))
            }.padding(.horizontal,inset).padding(.bottom,bottom).padding(.top,64)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
        }.foregroundStyle(.white).background{landscape}
        .overlay(alignment:.topTrailing) {
            Button { UpdateController.shared.check() } label: {
                Label("检查更新",systemImage:"arrow.triangle.2.circlepath")
                    .font(.system(size:12,weight:.medium)).padding(.horizontal,14).frame(height:33)
                    .modifier(HomeSurface(radius:18))
            }.buttonStyle(.plain).padding(.horizontal,24).padding(.top,10)
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didMountNotification)){_ in disks.revision+=1}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didUnmountNotification)){_ in disks.revision+=1}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didRenameVolumeNotification)){_ in disks.revision+=1}
        .task(id:disks.revision){
            let items=await Task.detached(priority:.userInitiated){LocalDisk.mounted()}.value
            if !Task.isCancelled {disks.items=items}
        }
    }
}
