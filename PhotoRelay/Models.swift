import Foundation
import UIKit

/// 电脑端按「设备名」分文件夹存放：received/<设备名-4位随机后缀>/<日期>/<文件名>
/// 后缀只在第一次生成时保存（UserDefaults pr_device），之后固定不变，用来区分两台同名手机。
enum DeviceFolder {
    static func name() -> String {
        let d = UserDefaults.standard
        if let saved = d.string(forKey: "pr_device"), !saved.isEmpty { return saved }
        var raw = UIDevice.current.name
        // iOS 16+ 没有 entitlement 时 UIDevice.name 通常只返回 "iPhone"，照样能用（有随机后缀区分）
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { raw = "iPhone" }
        var out = ""
        for ch in raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            if out.count >= 24 { break }
            if let a = ch.asciiValue, a < 32 { continue }
            if "<>:\"/\\|?*".contains(ch) { out.append("_") } else { out.append(ch) }
        }
        out = out.trimmingCharacters(in: .whitespaces)
        while out.hasSuffix(".") { out.removeLast() }
        if out.isEmpty { out = "iPhone" }
        let suffix = String(format: "%04x", Int.random(in: 0..<0x10000))
        let folder = out + "-" + suffix
        d.set(folder, forKey: "pr_device")
        return folder
    }
}

struct PhotoItem: Identifiable, Hashable {
    let id: String          // PHAsset.localIdentifier
    let name: String        // original filename
    let date: String        // shooting day "yyyy-MM-dd" (local timezone)
    let size: Int64
    let isVideo: Bool
}

struct DateGroup: Identifiable {
    let date: String
    let items: [PhotoItem]
    var id: String { date }
}

struct JobResult: Identifiable {
    let id = UUID()
    let name: String
    let date: String
    let size: Int64
    let ok: Bool
    var status: String   // pendingDelete / deleted / uploaded / kept / failed
    var message: String
}

func fmtBytes(_ n: Int64) -> String {
    if n < 1024 { return "\(n) B" }
    let kb = Double(n) / 1024.0
    if kb < 1024 { return String(format: "%.1f KB", kb) }
    let mb = kb / 1024.0
    if mb < 1024 { return String(format: "%.1f MB", mb) }
    return String(format: "%.2f GB", mb / 1024.0)
}