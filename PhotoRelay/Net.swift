import Foundation
import CryptoKit

enum FileSHA {
    static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while true {
                let data = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
                if data.isEmpty { break }
                hasher.update(data: data)
            }
        } catch {
            return nil
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    static let shared = UploadProgressDelegate()
    var onProgress: ((Int64, Int64) -> Void)?

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        onProgress?(totalBytesSent, totalBytesExpectedToSend)
    }
}

enum Net {
    struct UploadOutcome {
        let status: Int
        let json: [String: Any]?
        let errorText: String?
    }

    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 7200
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg, delegate: UploadProgressDelegate.shared, delegateQueue: nil)
    }()

    /// RFC3986 百分号编码（空格 -> %20，+ -> %2B），与电脑端 parse_qs 对齐
    static func enc(_ s: String) -> String {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: cs) ?? s
    }

    static func trimSlash(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasSuffix("/") { t.removeLast() }
        return t
    }

    /// "192.168.0.2" -> "http://192.168.0.2:8765"
    static func normalizeBase(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        let lower = s.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            s = "http://" + s
        }
        guard var comps = URLComponents(string: s), let host = comps.host, !host.isEmpty else {
            return trimSlash(s)
        }
        if comps.scheme == nil || comps.scheme!.isEmpty { comps.scheme = "http" }
        if comps.port == nil { comps.port = 8765 }
        comps.path = ""
        comps.query = nil
        comps.fragment = nil
        return trimSlash(comps.string ?? s)
    }

    static func getJSON(_ url: URL, timeout: TimeInterval) -> (Int, [String: Any])? {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let sem = DispatchSemaphore(value: 0)
        var result: (Int, [String: Any])?
        session.dataTask(with: req) { data, resp, _ in
            if let http = resp as? HTTPURLResponse, let data = data,
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                result = (http.statusCode, obj)
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 4)
        return result
    }

    /// 电脑端还活着且 token 仍然有效
    static func ping(base: String, token: String) -> Bool {
        guard let url = URL(string: trimSlash(base) + "/api/ping?t=" + enc(token)) else { return false }
        guard let (_, j) = getJSON(url, timeout: 4) else { return false }
        return (j["ok"] as? Bool) == true && (j["authorized"] as? Bool) == true
    }

    /// 配对码换 token；成功返回 (token, base)
    static func pair(base: String, code: String) -> (token: String, base: String)? {
        guard let url = URL(string: trimSlash(base) + "/api/pair?code=" + enc(code)) else { return nil }
        guard let (status, j) = getJSON(url, timeout: 6), status == 200, let tok = j["token"] as? String, !tok.isEmpty else {
            return nil
        }
        let b = (j["base"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? trimSlash(base)
        return (tok, b)
    }

    /// 断点续传：问电脑这个 sha256 的文件是不是已经收过了。旧版电脑端/网络出错一律按「没有」处理。
    static func has(base: String, token: String, sha: String) -> Bool {
        guard let url = URL(string: trimSlash(base) + "/api/has?t=" + enc(token) + "&sha=" + sha) else { return false }
        guard let (status, j) = getJSON(url, timeout: 5) else { return false }
        return status == 200 && (j["ok"] as? Bool) == true && (j["have"] as? Bool) == true
    }

    /// 阻塞式上传（只在后台队列调用）。fileURL 里的文件原样作为请求体发送。
    static func upload(base: String, token: String, name: String, date: String, sha: String, device: String, fileURL: URL) -> UploadOutcome {
        let urlStr = trimSlash(base) + "/api/upload?t=" + enc(token)
            + "&name=" + enc(name) + "&date=" + enc(date)
            + "&sha=" + sha + "&src=ios-app&device=" + enc(device)
        guard let url = URL(string: urlStr) else {
            return UploadOutcome(status: 0, json: nil, errorText: "bad url")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 600
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue("PhotoRelay-iOS/1.0", forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        var out = UploadOutcome(status: 0, json: nil, errorText: "no response")
        session.uploadTask(with: req, fromFile: fileURL) { data, resp, err in
            if let err = err {
                out = UploadOutcome(status: 0, json: nil, errorText: "\(type(of: err)): \(err.localizedDescription)")
            } else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                var j: [String: Any]?
                if let data = data {
                    j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                }
                out = UploadOutcome(status: code, json: j, errorText: nil)
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 620)
        return out
    }
}