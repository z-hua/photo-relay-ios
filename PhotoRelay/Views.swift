import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: PhotoStore
    @EnvironmentObject var uploader: UploadManager
    @State private var showJobScreen = false

    private var jobRunning: Bool { uploader.active || uploader.finished }

    private var bannerText: String {
        if uploader.finished { return "上传完成 · 查看结果" }
        if uploader.phase == "waitingDelete" { return "等待确认删除…" }
        let pct = uploader.total > 0 ? Int(Double(uploader.done) * 100 / Double(uploader.total)) : 0
        return "正在上传 \(uploader.done)/\(uploader.total) · \(pct)%"
    }

    private var jobBanner: some View {
        Button {
            showJobScreen = true
        } label: {
            HStack(spacing: 8) {
                if uploader.active && uploader.phase != "waitingDelete" {
                    ProgressView().tint(.white)
                }
                Text(bannerText).font(.footnote.bold()).lineLimit(1)
                Spacer()
                Text("查看 ›").font(.footnote.bold())
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.blue)
            .cornerRadius(12)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        ZStack {
            Group {
                if app.screen == .gallery {
                    GalleryView()
                } else {
                    SetupView()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if jobRunning && !showJobScreen {
                    jobBanner
                }
            }

            // 上传进度页盖在相册页上面：点「回到相册」只是把它藏起来，上传任务在后台继续
            if jobRunning && showJobScreen {
                JobView(onClose: { showJobScreen = false })
                    .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            }
        }
        .onChange(of: uploader.active) { active in
            if active { showJobScreen = true }
        }
        .onChange(of: uploader.finished) { fin in
            if fin { store.reload() }
        }
    }
}

// MARK: - 连接页

struct SetupView: View {
    @EnvironmentObject var app: AppState
    @State private var showScanner = false
    @State private var manualBase = ""
    @State private var manualCode = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 56))
                    .foregroundColor(.blue)
                    .padding(.top, 44)
                Text("照片快传").font(.largeTitle.bold())
                if app.screen == .connecting {
                    ProgressView()
                }
                Text(app.status)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                Button {
                    app.connectFlow()
                } label: {
                    Label("重新搜索电脑", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 28)

                Button {
                    showScanner = true
                } label: {
                    Label("扫码连接（扫电脑窗口里的二维码）", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 28)

                VStack(alignment: .leading, spacing: 8) {
                    Text("或者手动输入").font(.footnote).foregroundColor(.secondary)
                    TextField("电脑地址，例如 192.168.0.2:8765", text: $manualBase)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("配对码（电脑窗口里显示的 6 位数字）", text: $manualCode)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numberPad)
                    Button("连接") {
                        app.pairAndEnter(base: manualBase, code: manualCode)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 28)
                .padding(.top, 6)

                Text("首次使用请允许「本地网络」权限，否则自动搜索不到电脑。\n电脑端：在电脑上双击 photo-relay\\start.bat 启动。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 30)
            }
            .frame(maxWidth: .infinity)
        }
        .fullScreenCover(isPresented: $showScanner) {
            ScannerView { text in
                showScanner = false
                app.handleScan(text, fallbackBase: manualBase)
            }
        }
    }
}

// MARK: - 相册页

struct GalleryView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: PhotoStore
    @EnvironmentObject var uploader: UploadManager
    @State private var selected: Set<String> = []
    @State private var deleteAfter: Bool = true
    @State private var confirmStart = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("照片快传").font(.headline)
                    Text((app.serverName.isEmpty ? "" : app.serverName + " · ") + app.base)
                        .font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer()
                Button {
                    store.reload()
                } label: {
                    Image(systemName: "arrow.clockwise").font(.title3)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()

            if store.denied {
                Spacer()
                VStack(spacing: 10) {
                    Text("没有相册权限").font(.headline)
                    Text("请到系统设置里允许「照片快传」访问照片").font(.footnote).foregroundColor(.secondary)
                    Button("去设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
            } else if store.loading && store.groups.isEmpty {
                Spacer()
                ProgressView("正在读取相册…")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(store.groups) { g in
                            DateSectionView(group: g, selected: $selected)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }

            Divider()
            VStack(spacing: 6) {
                Toggle("上传成功后删除手机原图（进「最近删除」，可恢复）", isOn: $deleteAfter)
                    .font(.footnote)
                HStack {
                    Text("已选 \(selected.count) 项 · 共 \(store.totalCount) 项")
                        .font(.footnote).foregroundColor(.secondary)
                    Spacer()
                    Button {
                        confirmStart = true
                    } label: {
                        if uploader.active {
                            Text("正在上传中… \(uploader.done)/\(uploader.total)").bold()
                        } else {
                            Text(selected.isEmpty ? "开始上传" : "开始上传（\(selected.count) 项）")
                                .bold()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty || uploader.active)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .onAppear {
            if UserDefaults.standard.object(forKey: "pr_del") != nil {
                deleteAfter = UserDefaults.standard.bool(forKey: "pr_del")
            }
            if store.groups.isEmpty && !store.loading {
                store.reload()
            }
        }
        .onChange(of: deleteAfter) { v in
            UserDefaults.standard.set(v, forKey: "pr_del")
        }
        .confirmationDialog("开始上传？", isPresented: $confirmStart, titleVisibility: .visible) {
            Button(deleteAfter ? "上传 \(selected.count) 项，成功后移至最近删除" : "上传 \(selected.count) 项（保留原图）") {
                startJob()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text(deleteAfter
                 ? "全部上传完成后会弹出系统删除确认框，点「允许」原图才会移入最近删除。"
                 : "只上传，不删除手机里的原图。")
        }
    }

    private func startJob() {
        let items = store.groups.flatMap { $0.items }.filter { selected.contains($0.id) }
        selected.removeAll()
        uploader.start(items: items, deleteAfter: deleteAfter, base: app.base, token: app.token, device: DeviceFolder.name())
    }
}

struct DateSectionView: View {
    let group: DateGroup
    @Binding var selected: Set<String>

    private var allSelected: Bool {
        !group.items.isEmpty && group.items.allSatisfy { selected.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(group.date).font(.headline)
                Text("\(group.items.count) 项 · \(fmtBytes(group.items.reduce(0) { $0 + $1.size }))")
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(allSelected ? "取消本日" : "全选本日") {
                    if allSelected {
                        for it in group.items { selected.remove(it.id) }
                    } else {
                        for it in group.items { selected.insert(it.id) }
                    }
                }
                .font(.subheadline)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(group.items) { it in
                    ThumbCell(item: it, isSelected: selected.contains(it.id))
                        .onTapGesture {
                            if selected.contains(it.id) { selected.remove(it.id) }
                            else { selected.insert(it.id) }
                        }
                }
            }
        }
    }
}

struct ThumbCell: View {
    let item: PhotoItem
    let isSelected: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay(
                    Group {
                        if let img = image {
                            Image(uiImage: img).resizable().scaledToFill()
                        } else {
                            Color.gray.opacity(0.15)
                        }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 3)
                )

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundColor(isSelected ? .blue : .white)
                .shadow(radius: 1)
                .padding(4)

            if item.isVideo {
                Text("▶")
                    .font(.caption2)
                    .foregroundColor(.white)
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .background(Color.black.opacity(0.5))
                    .cornerRadius(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(4)
            }
        }
        .onAppear {
            ThumbLoader.shared.image(for: item.id) { img in
                if let img = img { self.image = img }
            }
        }
    }
}

// MARK: - 上传进度页

struct JobView: View {
    @EnvironmentObject var uploader: UploadManager
    @EnvironmentObject var store: PhotoStore
    var onClose: () -> Void = {}

    private var progressFraction: Double {
        let t = Double(max(uploader.total, 1))
        let cur: Double = uploader.curSize > 0 ? min(1.0, Double(uploader.sent) / Double(uploader.curSize)) : 0
        return min(1.0, (Double(uploader.done) + cur) / t)
    }

    private var titleText: String {
        if uploader.finished {
            let failed = uploader.results.filter { !$0.ok }.count
            return failed > 0 ? "上传完成（有失败）" : "上传完成"
        }
        if uploader.phase == "waitingDelete" { return "等待确认删除…" }
        return "正在上传…"
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                if !uploader.finished {
                    HStack {
                        Button {
                            onClose()   // 收起上传界面回到相册，上传在后台继续
                        } label: {
                            Label("回到相册", systemImage: "chevron.left").font(.subheadline)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                }
                Text(titleText).font(.title3.bold()).padding(.top, uploader.finished ? 10 : 0)

                if !uploader.finished && uploader.phase == "uploading" {
                    ProgressView(value: progressFraction)
                        .padding(.horizontal, 24)
                    Text("\(uploader.done) / \(uploader.total)")
                        .font(.caption).monospacedDigit().foregroundColor(.secondary)
                    if uploader.curSize > 0 {
                        let pct = Int(min(100, uploader.sent * 100 / max(uploader.curSize, 1)))
                        Text("\(uploader.currentName) · \(fmtBytes(uploader.sent)) / \(fmtBytes(uploader.curSize)) · \(pct)%")
                            .font(.caption2).foregroundColor(.secondary).lineLimit(1).padding(.horizontal, 24)
                    } else if !uploader.currentName.isEmpty {
                        Text(uploader.currentName)
                            .font(.caption2).foregroundColor(.secondary).lineLimit(1).padding(.horizontal, 24)
                    }
                }

                if uploader.phase == "waitingDelete" {
                    ProgressView()
                    Text("请在系统弹出的确认框里点「允许删除」，照片会移入「最近删除」（可恢复）")
                        .font(.footnote).foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                if uploader.finished {
                    Text(uploader.summary)
                        .font(.footnote).foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button("完成") {
                        uploader.reset()
                        store.reload()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.vertical, 12)

            Divider()

            List(uploader.results) { r in
                HStack(alignment: .top, spacing: 8) {
                    Text(mark(r.status))
                        .foregroundColor(color(r.status))
                        .bold()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(.subheadline).lineLimit(1)
                        Text(r.message).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func mark(_ s: String) -> String {
        switch s {
        case "deleted", "uploaded": return "✓"
        case "kept": return "!"
        case "pendingDelete": return "…"
        default: return "✗"
        }
    }

    private func color(_ s: String) -> Color {
        switch s {
        case "deleted", "uploaded": return .green
        case "kept": return .orange
        case "pendingDelete": return .blue
        default: return .red
        }
    }
}