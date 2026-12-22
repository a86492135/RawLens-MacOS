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
struct Home:View {
    @ObservedObject var s:Session
    @StateObject private var disks=DiskList()
    var body:some View{
        GeometryReader{ geo in
            ScrollView {
                VStack(spacing:0){
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:86,height:86).shadow(color:Color.cyan.opacity(0.21),radius:24,y:4)
                    Text("RawLens for MacOS").font(.system(size:32,weight:.semibold,design:.rounded)).padding(.bottom,6)
                    Text("拖入照片或文件夹即可开始选片").font(.system(size:15)).foregroundStyle(.secondary)
                    Button(action:s.choose){Label("选择照片或文件夹",systemImage:"folder").font(.system(size:14,weight:.medium)).padding(.horizontal,14).padding(.vertical,5)}
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(accent).padding(.vertical,21)
                    HStack{Text("磁盘与移动存储").font(.headline);Spacer()
                        Button{disks.revision+=1}label:{Image(systemName:"arrow.clockwise")}.help("刷新磁盘").buttonStyle(.plain)
                    }.padding(.bottom,10)
                    LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){
                        ForEach(disks.items){d in
                            Button { s.choose(at:d.url) }label:{
                                HStack(spacing:12){
                                    Image(systemName:d.removable ? "externaldrive.fill":"internaldrive.fill")
                                        .font(.system(size:27)).foregroundStyle(d.removable ? Color.orange:Color.cyan)
                                    VStack(alignment:.leading,spacing:4){
                                        Text(d.name).font(.system(size:14,weight:.medium)).lineLimit(1).truncationMode(.middle)
                                        Text((d.removable ? "外接存储":"本机磁盘")+(d.free.map{"  ·  "+ByteCountFormatter.string(fromByteCount:$0,countStyle:.file)+" 可用"} ?? ""))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer();Image(systemName:"chevron.right").foregroundStyle(.tertiary)
                                }.padding(.horizontal,16).frame(height:70).panel(14).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("浏览 "+d.url.path)
                        }
                    }
                    if !s.recent.isEmpty{
                        HStack{Text("最近打开").font(.headline);Spacer()
                            Button("清除记录",action:s.forgetRecent).buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                        }.padding(.top,22).padding(.bottom,8)
                        VStack(spacing:0){
                            ForEach(s.recent,id:\.self){path in
                                if path != s.recent.first{Divider()}
                                Button{s.open(URL(fileURLWithPath:path))}label:{
                                    HStack(spacing:10){
                                        Image(systemName:"folder.fill").foregroundStyle(.blue)
                                        Text(URL(fileURLWithPath:path).lastPathComponent).lineLimit(1)
                                        Spacer();Image(systemName:"arrow.up.right").foregroundStyle(.secondary)
                                    }.padding(.vertical,10).contentShape(Rectangle())
                                }.buttonStyle(.plain).help(path)
                            }
                        }.padding(.horizontal,15).panel()
                    }
                    Text("CR3   ·   ARW   ·   NEF   ·   RAF   ·   DNG   ·   JPEG").font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary).padding(.top,24)
                }.frame(width:620).padding(.vertical,30).frame(maxWidth:.infinity,minHeight:geo.size.height)
            }
        }.background(RadialGradient(colors:[Color.blue.opacity(0.18),.clear],center:UnitPoint(x:0.5,y:0.24),startRadius:1,endRadius:330))
        .background(GlassLight())
        .overlay(alignment:.topTrailing) {
            Button { UpdateController.shared.check() } label: {
                Label("检查更新",systemImage:"arrow.triangle.2.circlepath")
                    .font(.system(size:12,weight:.medium)).padding(.horizontal,12).padding(.vertical,7).panel(16)
            }.buttonStyle(.plain).padding(18)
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
