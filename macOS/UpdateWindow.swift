// RawLens for macOS · Jingtian.W · GPL-3.0-only
import AppKit
import SwiftUI

@MainActor
final class UpdateController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = UpdateController()
    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    enum Phase {
        case checking, current, available(MacUpdate), downloading(MacUpdate, Double)
        case saved(URL), failed(String, MacUpdate?)
    }
    @Published private(set) var phase = Phase.checking
    @Published var automatic = UserDefaults.standard.object(forKey: "automaticUpdates") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "automaticUpdates") }
    }
    private var work: Task<Void, Never>?
    private var panel: NSPanel?
    private var generation = 0

    func start() {
        // Let the first photo and the main window load before using the network.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            self.checkIfDue()
            NotificationCenter.default.addObserver(self, selector: #selector(self.checkIfDue),
                name: NSApplication.didBecomeActiveNotification, object: nil)
            let timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkIfDue() }
            }
            timer.tolerance = 300
        }
    }

    @objc private func checkIfDue() {
        guard automatic, NSApp.isActive, work == nil, panel?.isVisible != true else { return }
        let last = UserDefaults.standard.double(forKey: "lastUpdateRequest")
        let elapsed = Date().timeIntervalSince1970 - last
        if elapsed >= 86400 || elapsed < 0 { check(manual: false) }
    }

    func check(manual: Bool = true) {
        if work != nil {
            if manual { show() }
            return
        }
        phase = .checking
        if manual { show() }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateRequest")
        generation += 1
        let id = generation
        work = Task { [self] in
            defer { if id == generation { work = nil } }
            do {
                let update = try await MacUpdate.check(current: current)
                guard id == generation else { return }
                if let update {
                    phase = .available(update)
                    if panel?.isVisible != true { show() }
                } else { phase = .current }
            } catch {
                guard id == generation else { return }
                // Only a manual check has a visible progress window.
                phase = .failed(error.localizedDescription, nil)
            }
        }
    }

    func download(_ update: MacUpdate) {
        guard work == nil else { return }
        generation += 1
        let id = generation
        phase = .downloading(update, 0)
        work = Task { [self] in
            defer { if id == generation { work = nil } }
            do {
                let url = try await update.download { [weak self] fraction in
                    DispatchQueue.main.async {
                        guard let self, self.generation == id,
                              case let .downloading(_, old) = self.phase,
                              fraction >= old + 0.01 || fraction >= 1 else { return }
                        self.phase = .downloading(update, fraction)
                    }
                }
                guard id == generation else { return }
                phase = .saved(url)
            } catch {
                guard id == generation else { return }
                phase = .failed(error.localizedDescription, update)
            }
        }
    }

    private func show() {
        if panel == nil {
            let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                                 backing: .buffered, defer: false)
            window.title = "检查更新"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.delegate = self
            let host = NSHostingView(rootView: UpdateCard(model: self))
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.center()
            panel = window
        }
        panel?.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.close() }
    func windowWillClose(_ notification: Notification) {
        generation += 1
        work?.cancel()
        work = nil
    }
}

private struct UpdateCard: View {
    @ObservedObject var model: UpdateController
    private var heading: String {
        switch model.phase {
        case .checking: return "正在检查更新"
        case .current: return "已是最新版本"
        case .available(let item): return "发现新版本 \(item.version)"
        case .downloading(let item, _): return "正在下载 RawLens \(item.version)"
        case .saved: return "下载完成"
        case .failed(_, let item): return item == nil ? "检查更新失败" : "下载失败"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(heading).font(.system(size: 21, weight: .semibold, design: .rounded))
                    Text("当前版本  \(model.current)  ·  Apple Silicon").foregroundStyle(.secondary)
                }
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(15).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
            HStack(spacing: 10) {
                Toggle("自动检查更新", isOn: $model.automatic).toggleStyle(.checkbox)
                    .help("启动后在后台检查正式版，每 24 小时最多自动检查一次")
                Spacer()
                actions
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 22).padding(.top, 34)
        .frame(width: 460, height: 332)
        .background(LinearGradient(colors: [Color(red: 0.11, green: 0.17, blue: 0.25), Color(white: 0.105)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .checking:
            VStack(spacing: 12) { ProgressView().controlSize(.small); Text("正在获取 GitHub 最新正式版") }
        case .current:
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 30)).foregroundStyle(.mint)
                Text("RawLens 已是最新版本")
                Link("查看发布记录", destination: MacUpdate.releases).font(.callout)
            }
        case .available(let item):
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("更新内容").bold()
                    Spacer()
                    Link("GitHub 发布页 ↗", destination: item.page)
                }
                ScrollView {
                    Text(verbatim: item.notes).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("DMG  ·  \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))  ·  保存到下载文件夹")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .downloading(let item, let progress):
            VStack(spacing: 12) {
                HStack { Text(item.name); Spacer(); Text(progress, format: .percent).monospacedDigit() }
                ProgressView(value: progress)
                Text(progress < 1 ? "下载完成后将自动校验安装包" : "正在校验安装包")
                    .foregroundStyle(.secondary)
            }
        case .saved(let url):
            VStack(spacing: 10) {
                Label("安装包已通过校验", systemImage: "checkmark.shield.fill").foregroundStyle(.mint)
                Text(verbatim: url.lastPathComponent).bold().lineLimit(1).truncationMode(.middle)
                Text("退出 RawLens 后打开安装包\n将 RawLens 拖到「应用程序」并选择「替换」")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(3)
            }
        case .failed(let message, let item):
            VStack(spacing: 12) {
                Text(verbatim: message).multilineTextAlignment(.center)
                Link("查看 GitHub 发布页 ↗", destination: item?.page ?? MacUpdate.releases)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        switch model.phase {
        case .checking, .downloading:
            Button("取消", action: model.close).keyboardShortcut(.cancelAction)
        case .current:
            Button("完成", action: model.close).keyboardShortcut(.defaultAction)
        case .available(let item):
            Button("稍后", action: model.close).keyboardShortcut(.cancelAction)
            Button { model.download(item) } label: { Label("下载新版", systemImage: "arrow.down.circle") }
                .buttonStyle(.borderedProminent)
        case .saved(let url):
            Button("完成", action: model.close).keyboardShortcut(.cancelAction)
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
                model.close()
            }.keyboardShortcut(.defaultAction)
        case .failed(_, let item):
            Button("关闭", action: model.close).keyboardShortcut(.cancelAction)
            Button("重试") {
                if let item { model.download(item) } else { model.check() }
            }.keyboardShortcut(.defaultAction)
        }
    }
}

