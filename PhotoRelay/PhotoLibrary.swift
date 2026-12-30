import Foundation
import Photos
import UIKit

final class PhotoStore: ObservableObject {
    @Published var groups: [DateGroup] = []
    @Published var loading = false
    @Published var denied = false
    @Published var totalCount = 0
    /// 每次相册重新扫描完成 +1，给界面一个确定会变的信号（用于清理失效勾选、强制刷新列表）
    @Published var generation = 0

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func reload() {
        DispatchQueue.main.async { self.loading = true; self.denied = false }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
                self.reload()
            }
            return
        }
        if status == .denied || status == .restricted {
            DispatchQueue.main.async {
                self.denied = true
                self.loading = false
                self.groups = []
                self.totalCount = 0
            }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let groups = PhotoStore.fetchGroups()
            let total = groups.reduce(0) { $0 + $1.items.count }
            DispatchQueue.main.async {
                self.groups = groups
                self.totalCount = total
                self.loading = false
                self.generation += 1
            }
        }
    }

    static func fetchGroups() -> [DateGroup] {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let res = PHAsset.fetchAssets(with: opts)
        var map: [String: [PhotoItem]] = [:]
        res.enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image || asset.mediaType == .video else { return }
            let d = asset.creationDate ?? Date(timeIntervalSince1970: 0)
            let day = fmt.string(from: d)
            let resources = PHAssetResource.assetResources(for: asset)
            let name = resources.first?.originalFilename ?? "asset_\(asset.localIdentifier.prefix(8))"
            var size: Int64 = 0
            if let r = resources.first, let n = r.value(forKey: "fileSize") as? NSNumber {
                size = n.int64Value
            }
            let item = PhotoItem(id: asset.localIdentifier, name: name, date: day, size: size,
                                 isVideo: asset.mediaType == .video)
            map[day, default: []].append(item)
        }
        return map.keys.sorted(by: >).map { DateGroup(date: $0, items: map[$0] ?? []) }
    }

    // MARK: - 导出到临时文件（iCloud 照片也会先下载）

    /// 把相册里的原文件（原图/原视频）写到临时目录，返回 (文件 URL, 原始文件名, 字节数)。失败返回 nil。
    static func export(assetId: String) -> (url: URL, name: String, size: Int64)? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil)
        guard let asset = assets.firstObject else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        let wanted: [PHAssetResourceType] = asset.mediaType == .video ? [.video, .fullSizeVideo] : [.photo, .fullSizePhoto]
        var resource: PHAssetResource?
        for t in wanted {
            if let r = resources.first(where: { $0.type == t }) { resource = r; break }
        }
        if resource == nil { resource = resources.first }
        guard let res = resource else { return nil }

        let name = res.originalFilename
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pr_export", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let dst = dir.appendingPathComponent(UUID().uuidString + "_" + safeName)
        try? FileManager.default.removeItem(at: dst)

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: dst) else { return nil }
        let sem = DispatchSemaphore(value: 0)
        var failed = false
        var writeFailed = false
        // 用 requestData 分块流式写盘（不再用 writeData 整体导出）：大视频/iCloud 原图也不会把整文件堆进内存
        let reqID = PHAssetResourceManager.default().requestData(for: res, options: options, dataReceivedHandler: { data in
            do {
                try fh.write(contentsOf: data)
            } catch {
                writeFailed = true
            }
        }, completionHandler: { err in
            if err != nil { failed = true }
            sem.signal()
        })
        let waitRes = sem.wait(timeout: .now() + 600)
        if waitRes == .timedOut {
            PHAssetResourceManager.default().cancelDataRequest(reqID)
            try? fh.close()
            try? FileManager.default.removeItem(at: dst)
            return nil
        }
        try? fh.close()
        if failed || writeFailed {
            try? FileManager.default.removeItem(at: dst)
            return nil
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: dst.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return (dst, name, size)
    }

    // MARK: - 删除原图（系统会自动弹「允许删除」确认框；删掉后进「最近删除」可恢复）

    static func deleteAssets(ids: [String]) -> Bool {
        if ids.isEmpty { return true }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var list: [PHAsset] = []
        fetched.enumerateObjects { a, _, _ in list.append(a) }
        if list.isEmpty { return true }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.deleteAssets(list as NSArray)
        }, completionHandler: { success, _ in
            ok = success
            sem.signal()
        })
        _ = sem.wait(timeout: .now() + 600)
        return ok
    }
}

final class ThumbLoader {
    static let shared = ThumbLoader()
    private let cache = NSCache<NSString, UIImage>()
    private let manager = PHImageManager.default()

    init() {
        // 给缩略图缓存设上限，避免大相册浏览时内存无限增长被系统杀掉
        cache.countLimit = 500
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    func image(for id: String, completion: @escaping (UIImage?) -> Void) {
        if let img = cache.object(forKey: id as NSString) {
            completion(img)
            return
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = assets.firstObject else { completion(nil); return }
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.isNetworkAccessAllowed = true
        opts.resizeMode = .fast
        manager.requestImage(for: asset, targetSize: CGSize(width: 240, height: 240),
                             contentMode: .aspectFill, options: opts) { [weak self] img, _ in
            guard let img = img else { return }
            let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
            self?.cache.setObject(img, forKey: id as NSString, cost: cost)
            DispatchQueue.main.async { completion(img) }
        }
    }
}