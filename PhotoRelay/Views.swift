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
    @State private var expandedYears: Set<String> = []
    @State private var expandedMonths: Set<String> = []
    @State private var expandedDays: Set<String> = []
    @State private var didInitExpand = false

    /// 年 → 月 → 日 三级树（store.groups 已按日期新→旧排好）
    private var tree: [YGroup] {
        var years: [YGroup] = []
        for g in store.groups {
            let y = String(g.date.prefix(4))
            let ym = String(g.date.prefix(7))
            let dCount = g.items.count
            let dBytes = g.items.reduce(Int64(0)) { $0 + $1.size }
            if years.isEmpty || years[years.count - 1].year != y {
                years.append(YGroup(year: y, months: [], count: 0, bytes: 0))
            }
            var months = years[years.count - 1].months
            if months.isEmpty || months[months.count - 1].ym != ym {
                months.append(MGroup(ym: ym, days: [], count: 0, bytes: 0))
            }
            months[months.count - 1].days.append(g)
            months[months.count - 1].count += dCount
            months[months.count - 1].bytes += dBytes
            let yi = years.count - 1
            years[yi].months = months
            years[yi].count += dCount
            years[yi].bytes += dBytes
        }
        return years
    }

    private func initDefaultExpand() {
        guard !didInitExpand, let first = store.groups.first else { return }
        expandedYears.insert(String(first.date.prefix(4)))
        expandedMonths.insert(String(first.date.prefix(7)))
        expandedDays.insert(first.date)
        didInitExpand = true
    }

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
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(tree, id: \.sig) { y in
                            YearSectionView(year: y, selected: $selected,
                                            expandedYears: $expandedYears,
                                            expandedMonths: $expandedMonths,
                                            expandedDays: $expandedDays)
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
            initDefaultExpand()
        }
        .onChange(of: deleteAfter) { v in
            UserDefaults.standard.set(v, forKey: "pr_del")
        }
        .onChange(of: store.groups.count) { _ in
            initDefaultExpand()
        }
        .onChange(of: store.generation) { _ in
            pruneSelection()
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

    /// 相册重新扫描后，把已经被删掉/移走的照片从勾选集合里剔掉
    private func pruneSelection() {
        let alive = Set(store.groups.flatMap { $0.items }.map { $0.id })
        if !selected.isSubset(of: alive) {
            selected = selected.intersection(alive)
        }
    }

    private func startJob() {
        let items = store.groups.flatMap { $0.items }.filter { selected.contains($0.id) }
        selected.removeAll()
        uploader.start(items: items, deleteAfter: deleteAfter, base: app.base, token: app.token, device: DeviceFolder.name())
    }
}

struct YGroup: Identifiable {
    let year: String
    var months: [MGroup]
    var count: Int
    var bytes: Int64
    var id: String { year }
    /// 内容签名：照片数/大小一变就变，用作 ForEach 的 id → 该年子树会重建，列表立刻反映最新数据
    var sig: String { "\(year)-\(count)-\(bytes)" }
}

struct MGroup: Identifiable {
    let ym: String
    var days: [DateGroup]
    var count: Int
    var bytes: Int64
    var id: String { ym }
    var sig: String { "\(ym)-\(count)-\(bytes)" }
}

extension DateGroup {
    /// 内容签名（当天照片数/大小/首张照片变化都会变）
    var sig: String {
        let bytes = items.reduce(Int64(0)) { $0 + $1.size }
        return "\(date)-\(items.count)-\(bytes)-\(items.first?.id ?? "")"
    }
}

/// 三态勾选框：0 未选 / 1 部分选中 / 2 全选
struct TriCheck: View {
    let state: Int
    var body: some View {
        ZStack {
            Circle().fill(state == 0 ? Color(uiColor: .systemBackground) : Color.blue)
            Circle().stroke(state == 0 ? Color.gray.opacity(0.45) : Color.blue, lineWidth: 2)
            if state == 2 {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundColor(.white)
            } else if state == 1 {
                Image(systemName: "minus").font(.system(size: 11, weight: .heavy)).foregroundColor(.white)
            }
        }
        .frame(width: 24, height: 24)
    }
}

/// 年：左侧勾选框 = 全选/取消本年；点其余区域展开/折叠
struct YearSectionView: View {
    let year: YGroup
    @Binding var selected: Set<String>
    @Binding var expandedYears: Set<String>
    @Binding var expandedMonths: Set<String>
    @Binding var expandedDays: Set<String>

    private var items: [PhotoItem] { year.months.flatMap { $0.days }.flatMap { $0.items } }
    private var selCount: Int { items.reduce(0) { $0 + (selected.contains($1.id) ? 1 : 0) } }
    private var state: Int { selCount == 0 ? 0 : (selCount == items.count ? 2 : 1) }
    private var isOpen: Bool { expandedYears.contains(year.year) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { toggle() } label: { TriCheck(state: state) }
                    .buttonStyle(.plain)
                Button { toggleExpand() } label: {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(year.year + "年").font(.headline)
                            Text("\(year.count) 项 · \(fmtBytes(year.bytes)) · 已选 \(selCount)")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if isOpen {
                Divider().padding(.leading, 12)
                ForEach(year.months, id: \.sig) { m in
                    MonthSectionView(month: m, selected: $selected,
                                     expandedMonths: $expandedMonths,
                                     expandedDays: $expandedDays)
                }
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(12)
    }

    private func toggle() {
        if state == 2 { items.forEach { selected.remove($0.id) } }
        else { items.forEach { selected.insert($0.id) } }
    }

    private func toggleExpand() {
        if isOpen { expandedYears.remove(year.year) } else { expandedYears.insert(year.year) }
    }
}

/// 月
struct MonthSectionView: View {
    let month: MGroup
    @Binding var selected: Set<String>
    @Binding var expandedMonths: Set<String>
    @Binding var expandedDays: Set<String>

    private var items: [PhotoItem] { month.days.flatMap { $0.items } }
    private var selCount: Int { items.reduce(0) { $0 + (selected.contains($1.id) ? 1 : 0) } }
    private var state: Int { selCount == 0 ? 0 : (selCount == items.count ? 2 : 1) }
    private var isOpen: Bool { expandedMonths.contains(month.ym) }
    private var title: String { String(Int(month.ym.suffix(2)) ?? 0) + "月" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { toggle() } label: { TriCheck(state: state) }
                    .buttonStyle(.plain)
                Button { toggleExpand() } label: {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.subheadline.bold())
                            Text("\(month.count) 项 · \(fmtBytes(month.bytes)) · 已选 \(selCount)")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 26)
            .padding(.trailing, 12)
            .padding(.vertical, 8)

            if isOpen {
                ForEach(month.days, id: \.sig) { d in
                    DaySectionView(group: d, selected: $selected, expandedDays: $expandedDays)
                }
            }
        }
    }

    private func toggle() {
        if state == 2 { items.forEach { selected.remove($0.id) } }
        else { items.forEach { selected.insert($0.id) } }
    }

    private func toggleExpand() {
        if isOpen { expandedMonths.remove(month.ym) } else { expandedMonths.insert(month.ym) }
    }
}

/// 日
struct DaySectionView: View {
    let group: DateGroup
    @Binding var selected: Set<String>
    @Binding var expandedDays: Set<String>

    private static let parseFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let labelFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEE"
        return f
    }()

    private var selCount: Int { group.items.reduce(0) { $0 + (selected.contains($1.id) ? 1 : 0) } }
    private var state: Int { selCount == 0 ? 0 : (selCount == group.items.count ? 2 : 1) }
    private var isOpen: Bool { expandedDays.contains(group.date) }
    private var dayBytes: Int64 { group.items.reduce(0) { $0 + $1.size } }
    private var title: String {
        if let d = DaySectionView.parseFmt.date(from: group.date) { return DaySectionView.labelFmt.string(from: d) }
        return group.date
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { toggle() } label: { TriCheck(state: state) }
                    .buttonStyle(.plain)
                Button { toggleExpand() } label: {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.footnote.bold())
                            Text("\(group.items.count) 项 · \(fmtBytes(dayBytes)) · 已选 \(selCount)")
                                .font(.caption2).foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 44)
            .padding(.trailing, 12)
            .padding(.vertical, 7)

            if isOpen {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(group.items) { it in
                        ThumbCell(item: it, isSelected: selected.contains(it.id))
                            .onTapGesture {
                                if selected.contains(it.id) { selected.remove(it.id) }
                                else { selected.insert(it.id) }
                            }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            }
        }
    }

    private func toggle() {
        if state == 2 { group.items.forEach { selected.remove($0.id) } }
        else { group.items.forEach { selected.insert($0.id) } }
    }

    private func toggleExpand() {
        if isOpen { expandedDays.remove(group.date) } else { expandedDays.insert(group.date) }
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