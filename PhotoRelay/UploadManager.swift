import Foundation
import UIKit

final class UploadManager: ObservableObject {
    @Published var active = false
    @Published var finished = false
    @Published var total = 0
    @Published var done = 0
    @Published var currentName = ""
    @Published var sent: Int64 = 0
    @Published var curSize: Int64 = 0
    @Published var results: [JobResult] = []
    @Published var phase = ""      // "uploading" | "waitingDelete" | ""
    @Published var summary = ""

    private var base = ""
    private var token = ""
    private var device = ""
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    /// 进度回调节流：最多每 0.2s 刷一次界面，避免大文件上传时主线程被刷爆
    private var lastProgressAt: CFAbsoluteTime = 0

    func reset() {
        DispatchQueue.main.async {
            self.finished = false
            self.active = false
            self.phase = ""
            self.results = []
            self.done = 0
            self.total = 0
            self.currentName = ""
            self.sent = 0
            self.curSize = 0
            self.summary = ""
        }
    }

    func start(items: [PhotoItem], deleteAfter: Bool, base: String, token: String, device: String) {
        if active || items.isEmpty { return }
        self.base = base
        self.token = token
        self.device = device
        results = []
        done = 0
        total = items.count
        finished = false
        active = true
        phase = "uploading"
        currentName = ""
        sent = 0
        curSize = 0
        summary = ""

        // 上传期间屏幕常亮（iOS 切后台会挂起 App，得让用户不用手动点屏幕）
        UIApplication.shared.isIdleTimerDisabled = true
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "photo-relay-upload") { [weak self] in
            self?.endBgTask()
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.runJob(items: items, deleteAfter: deleteAfter)
        }
    }

    private func endBgTask() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }

    private func post(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }

    private func append(_ r: JobResult) {
        post {
            self.results.append(r)
            self.done = self.results.count
        }
    }

    private func runJob(items: [PhotoItem], deleteAfter: Bool) {
        var toTrash: [PhotoItem] = []

        // 每张照片单独包一层 autoreleasepool：后台队列长循环里 PhotoKit / FileManager / URLSession
        // 产生的临时对象默认要等整个循环结束才释放，批量一大内存就一路涨，最后被系统杀掉（闪退）
        for it in items {
            autoreleasepool {
                uploadOne(it, deleteAfter: deleteAfter, toTrash: &toTrash)
            }
        }

        // 删除阶段：所有上传成功（或之前已上传过）的合并成一次系统删除确认
        if !toTrash.isEmpty {
            post { self.phase = "waitingDelete"; self.currentName = ""; self.sent = 0; self.curSize = 0 }
            let ids = toTrash.map { $0.id }
            let approved = autoreleasepool { PhotoStore.deleteAssets(ids: ids) }
            let newStatus = approved ? "deleted" : "kept"
            let newMsg = approved ? "已上传并移至最近删除（可恢复）" : "已上传，但删除未完成（原图保留）"
            post {
                for i in 0..<self.results.count where self.results[i].status == "pendingDelete" {
                    self.results[i].status = newStatus
                    self.results[i].message = newMsg
                }
            }
        }

        // 收尾
        post {
            self.active = false
            self.finished = true
            self.phase = ""
            let okCount = self.results.filter { $0.ok }.count
            let deleted = self.results.filter { $0.status == "deleted" }.count
            let kept = self.results.filter { $0.status == "kept" || $0.status == "uploaded" }.count
            let failed = self.results.count - okCount
            self.summary = "成功 \(okCount) 项"
                + (deleted > 0 ? "，已删除原图 \(deleted) 项" : "")
                + (kept > 0 ? "，保留原图 \(kept) 项" : "")
                + (failed > 0 ? "，失败 \(failed) 项（原图保留）" : "")
            UIApplication.shared.isIdleTimerDisabled = false
        }
        DispatchQueue.main.async { [weak self] in self?.endBgTask() }
    }

    /// 处理单张：导出 → 校验 SHA-256 → 问电脑是否已有 → 上传（失败重试 3 次）→ 记结果
    private func uploadOne(_ it: PhotoItem, deleteAfter: Bool, toTrash: inout [PhotoItem]) {
        // 1) 从相册导出原文件到临时目录
        post { self.currentName = it.name + "（准备中…）"; self.sent = 0; self.curSize = 0 }
        guard let exp = PhotoStore.export(assetId: it.id) else {
            append(JobResult(name: it.name, date: it.date, size: it.size, ok: false, status: "failed",
                             message: "读取相册文件失败（照片可能只在 iCloud 且没下载成功）"))
            return
        }
        defer { try? FileManager.default.removeItem(at: exp.url) }

        // 2) 先算 SHA-256，再问电脑「这个文件是不是已经收过了」→ 断点续传：收过就跳过不重传
        post { self.currentName = it.name + "（校验中…）" }
        guard let sha = FileSHA.sha256(of: exp.url) else {
            append(JobResult(name: it.name, date: it.date, size: exp.size, ok: false, status: "failed",
                             message: "读取文件失败，无法计算校验值"))
            return
        }
        if Net.has(base: base, token: token, sha: sha) {
            if deleteAfter {
                toTrash.append(it)
                append(JobResult(name: it.name, date: it.date, size: exp.size, ok: true, status: "pendingDelete",
                                 message: "电脑已有该文件（之前已上传成功），跳过不重传，等待确认删除"))
            } else {
                append(JobResult(name: it.name, date: it.date, size: exp.size, ok: true, status: "uploaded",
                                 message: "电脑已有该文件（之前已上传成功），跳过不重传（保留原图）"))
            }
            return
        }

        // 3) 上传（短暂网络抖动自动重试，最多 3 次）
        lastProgressAt = 0
        UploadProgressDelegate.shared.onProgress = { [weak self] sentBytes, totalBytes in
            guard let self = self else { return }
            let now = CFAbsoluteTimeGetCurrent()
            let atEnd = totalBytes > 0 && sentBytes >= totalBytes
            if !atEnd && now - self.lastProgressAt < 0.2 { return }
            self.lastProgressAt = now
            let s = sentBytes, t = totalBytes
            self.post { self.sent = s; self.curSize = t }
        }
        var ok = false
        var status = "failed"
        var message = ""
        let maxAttempts = 3
        for attempt in 1...maxAttempts {
            post {
                self.currentName = attempt > 1 ? "\(it.name)（重试 \(attempt)/\(maxAttempts)）" : it.name
                self.sent = 0
            }
            let out = Net.upload(base: base, token: token, name: it.name, date: it.date, sha: sha, device: device, fileURL: exp.url)
            var retryable = true
            if let err = out.errorText {
                message = "网络错误: " + err
            } else if out.status == 200, let j = out.json, (j["ok"] as? Bool) == true {
                ok = true
                let verified = (j["verified"] as? Bool) == true
                if deleteAfter && verified {
                    status = "pendingDelete"
                    message = "已上传，等待确认删除"
                    toTrash.append(it)
                } else if deleteAfter {
                    status = "kept"
                    message = "已上传，但电脑未确认哈希，未删除原图"
                } else {
                    status = "uploaded"
                    message = "已上传（保留原图）"
                }
                break
            } else {
                let e = (out.json?["error"] as? String) ?? ""
                if e == "sha_mismatch" {
                    message = "电脑校验哈希不一致（电脑未保存，原图保留）"
                    retryable = false
                } else if e == "bad_token" {
                    message = "配对已失效（电脑端重启过），请返回重新连接"
                    retryable = false
                } else if e == "too_large" {
                    message = "文件超过电脑端上限（8 GB）"
                    retryable = false
                } else {
                    message = "电脑端返回错误 HTTP \(out.status)" + (e.isEmpty ? "" : " \(e)")
                }
                if out.status == 200 { retryable = false }
            }
            if !retryable { break }
            if attempt < maxAttempts { Thread.sleep(forTimeInterval: 0.8 * Double(attempt)) }
        }
        UploadProgressDelegate.shared.onProgress = nil
        append(JobResult(name: it.name, date: it.date, size: exp.size, ok: ok, status: status, message: message))
    }
}
