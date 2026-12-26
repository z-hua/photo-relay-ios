import Foundation
import SwiftUI

final class AppState: ObservableObject {
    enum Screen { case connecting, setup, gallery }

    @Published var screen: Screen = .connecting
    @Published var status = "正在连接电脑…"
    @Published var base = ""
    @Published var token = ""
    @Published var serverName = ""
    var bootstrapped = false

    private let defaults = UserDefaults.standard

    func bootstrap() {
        connectFlow()
    }

    /// 1) 用上次保存的地址+token 直连 → 2) UDP 自动发现+配对 → 3) 都不行显示手动/扫码面板
    func connectFlow() {
        DispatchQueue.main.async {
            self.screen = .connecting
            self.status = "正在连接电脑…"
        }
        let savedBase = defaults.string(forKey: "pr_base") ?? ""
        let savedToken = defaults.string(forKey: "pr_token") ?? ""
        let savedName = defaults.string(forKey: "pr_name") ?? ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if !savedBase.isEmpty && !savedToken.isEmpty {
                if Net.ping(base: savedBase, token: savedToken) {
                    DispatchQueue.main.async {
                        self.base = savedBase
                        self.token = savedToken
                        self.serverName = savedName
                        self.screen = .gallery
                    }
                    return
                }
            }
            DispatchQueue.main.async { self.status = "正在局域网内搜索电脑…" }
            if let info = UDPDiscovery.discover(timeout: 2.5),
               let b = info.base, !b.isEmpty,
               let code = info.code, !code.isEmpty,
               let p = Net.pair(base: b, code: code) {
                self.defaults.set(p.base, forKey: "pr_base")
                self.defaults.set(p.token, forKey: "pr_token")
                self.defaults.set(info.name ?? "", forKey: "pr_name")
                DispatchQueue.main.async {
                    self.base = p.base
                    self.token = p.token
                    self.serverName = info.name ?? ""
                    self.screen = .gallery
                }
                return
            }
            DispatchQueue.main.async {
                self.screen = .setup
                self.status = "没能自动连上电脑。请确认手机和电脑连的是同一个 Wi-Fi、电脑端「照片快传」已启动"
            }
        }
    }

    /// 手动输入地址 + 配对码，或扫码解析后调用
    func pairAndEnter(base rawBase: String, code rawCode: String) {
        let b = Net.normalizeBase(rawBase)
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty || code.isEmpty {
            status = "请填写电脑地址和配对码"
            return
        }
        status = "正在配对…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if let p = Net.pair(base: b, code: code) {
                self.defaults.set(p.base, forKey: "pr_base")
                self.defaults.set(p.token, forKey: "pr_token")
                DispatchQueue.main.async {
                    self.base = p.base
                    self.token = p.token
                    self.screen = .gallery
                }
            } else {
                DispatchQueue.main.async { self.status = "配对失败：地址或配对码不对，或电脑端没启动" }
            }
        }
    }

    /// 扫码内容：电脑终端二维码是 http://192.168.0.2:8765/p/123456；也兼容纯配对码
    func handleScan(_ text: String, fallbackBase: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: "/p/") {
            let b = String(t[..<r.lowerBound])
            var code = String(t[r.upperBound...])
            if let q = code.firstIndex(of: "?") { code = String(code[..<q]) }
            while code.hasSuffix("/") { code.removeLast() }
            pairAndEnter(base: b, code: code)
        } else if t.count <= 8 {
            let saved = defaults.string(forKey: "pr_base") ?? ""
            pairAndEnter(base: saved.isEmpty ? fallbackBase : saved, code: t)
        } else {
            pairAndEnter(base: fallbackBase, code: t)
        }
    }
}