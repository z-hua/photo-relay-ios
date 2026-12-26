import Foundation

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