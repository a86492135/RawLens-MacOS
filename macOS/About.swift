// RawLens for macOS • GPL-3.0-only
import SwiftUI
import AppKit

struct AboutRawLens: View {
    private let mint = Color(red:0.41, green:0.84, blue:0.78)
    private var version: String {
        let bundle=Bundle.main
        let release=bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        let build=bundle.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""
        return "版本 \(release) (\(build))  ·  Apple Silicon"
    }
    var body: some View {
        VStack(spacing:0) {
            Image(nsImage:NSApp.applicationIconImage)
                .resizable().interpolation(.high).frame(width:100,height:100)
                .accessibilityHidden(true)
            Text("RawLens").font(.system(size:30,weight:.semibold,design:.rounded)).padding(.top,6)
            Text(version).font(.system(size:12)).foregroundStyle(.secondary).padding(.top,5)
            Button("检查更新"){UpdateController.shared.check()}.controlSize(.small).padding(.top,10)
            Divider().padding(.vertical,16)
            Grid(alignment:.leading,horizontalSpacing:26,verticalSpacing:13) {
                GridRow {
                    Text("macOS 版开发").foregroundStyle(.secondary)
                    Text("Jingtian.W").font(.system(size:16,weight:.semibold)).foregroundStyle(mint).textSelection(.enabled)
                }
                GridRow {
                    Text("原版开发").foregroundStyle(.secondary)
                    Text("9v7dvs8mp4-a11y").textSelection(.enabled)
                }
                GridRow {
                    Text("图像处理").foregroundStyle(.secondary)
                    Text("LibRaw 0.23 快照 202611  ·  Metal")
                }
            }.font(.system(size:13))
            Divider().padding(.vertical,20)
            HStack {
                Link(destination:URL(string:"https://github.com/9v7dvs8mp4-a11y/RawLens")!){
                    Label("原始项目",systemImage:"arrow.up.right.square")
                }
                Spacer()
                Button("开源许可  ·  GPL-3.0-only"){
                    if let dir=Bundle.main.resourceURL {
                        let files=["LICENSE","LICENSE.LGPL","LICENSE.CDDL","LICENSE.X3F","LICENSE.libjpeg-turbo.md","README.ijg","THIRD_PARTY.md"].map {dir.appendingPathComponent($0)}
                        NSWorkspace.shared.activateFileViewerSelecting(files)
                    }
                }.buttonStyle(.plain).help("在访达中查看开源许可和第三方声明")
            }.foregroundStyle(mint).tint(mint).font(.system(size:12))
        }
        .padding(.horizontal,34).padding(.top,8).padding(.bottom,24)
        .frame(width:378)
        .background(LinearGradient(colors:[Color(red:0.13,green:0.16,blue:0.18),Color(white:0.115)],startPoint:.top,endPoint:.center))
        .preferredColorScheme(.dark)
    }
}

final class AboutPanel: NSPanel {
    init() {
        super.init(contentRect:.zero,styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
        title="关于 RawLens"
        titleVisibility = .hidden
        titlebarAppearsTransparent=true
        isReleasedWhenClosed=false
        isMovableByWindowBackground=true
        animationBehavior = .utilityWindow
        appearance=NSAppearance(named:.darkAqua)
        let host=NSHostingView(rootView:AboutRawLens())
        contentView=host
        setContentSize(host.fittingSize)
        center()
    }
    override func cancelOperation(_ sender: Any?) { close() }
}
