// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
import LocalAuthentication
import CommonCrypto
import Security

@MainActor final class MonoLock: ObservableObject {
    static let shared = MonoLock()
    @Published private(set) var locked: Bool
    @Published private(set) var enabled: Bool
    @Published var notice: String?
    private var authContext: LAContext?
    private var generation = 0
    private struct Verifier: Codable { let salt: Data; let hash: Data }
    private init() {
        let saved = UserDefaults.standard.bool(forKey: "mono.lock.enabled") || ((try? PrivateItems.read("lock.verifier")) != nil)
        enabled = saved; locked = saved
        if saved {UserDefaults.standard.set(true,forKey:"mono.lock.enabled")}
    }
    static func isPIN(_ text: String) -> Bool {
        text.utf8.count == 6 && text.utf8.allSatisfy { (48...57).contains($0) }
    }
    private func derive(_ pin: String, salt: Data) throws -> Data {
        var out = [UInt8](repeating: 0, count: 32); let password = Array(pin.utf8)
        let result = password.withUnsafeBytes { pass in salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.bindMemory(to: Int8.self).baseAddress, pass.count,
                s.bindMemory(to: UInt8.self).baseAddress, s.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 210_000, &out, 32)
        }}
        guard result == kCCSuccess else { throw NativePreferenceError.reason("系统无法创建密码凭据。") }; return Data(out)
    }
    private func setPIN(_ pin: String) throws {
        guard Self.isPIN(pin) else { throw NativePreferenceError.reason("请输入六位数字。") }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw NativePreferenceError.reason("无法生成安全凭据。") }
        let salt = Data(bytes)
        try PrivateItems.put(try JSONEncoder().encode(Verifier(salt: salt, hash: try derive(pin, salt: salt))), key: "lock.verifier")
    }
    func check(_ pin: String) throws {
        guard Self.isPIN(pin) else { throw NativePreferenceError.reason("请输入六位数字。") }
        let d = UserDefaults.standard; let until = d.double(forKey: "mono.lock.retry")
        guard Date().timeIntervalSince1970 >= until else { throw NativePreferenceError.reason("请在 \(Int(ceil(until-Date().timeIntervalSince1970))) 秒后重试。") }
        guard let raw = try PrivateItems.read("lock.verifier") else { throw NativePreferenceError.reason("此设备无法读取原密码凭据。") }
        let record = try JSONDecoder().decode(Verifier.self, from: raw)
        let actual = try derive(pin, salt: record.salt)
        guard actual == record.hash else {
            let n = d.integer(forKey: "mono.lock.failures") + 1; d.set(n, forKey: "mono.lock.failures")
            if n >= 5 { d.set(Date().addingTimeInterval(min(300.0, Double(n - 4) * 15)).timeIntervalSince1970, forKey: "mono.lock.retry") }
            throw NativePreferenceError.reason("密码不正确。")
        }
        d.removeObject(forKey: "mono.lock.retry"); d.removeObject(forKey: "mono.lock.failures")
    }
    func enable(_ pin: String) throws {
        guard !enabled else { throw NativePreferenceError.reason("请先验证旧密码。") }; try setPIN(pin)
        UserDefaults.standard.set(true, forKey: "mono.lock.enabled"); enabled = true; locked = false
        Task { await NativeActivity.clear() }
    }
    func change(old: String, new: String) throws { try check(old); try setPIN(new) }
    func disable(_ pin: String) throws {
        try check(pin); try PrivateItems.put(nil, key: "lock.verifier")
        let d = UserDefaults.standard; d.removeObject(forKey: "mono.lock.enabled"); d.removeObject(forKey: "mono.lock.bio")
        enabled = false; locked = false
    }
    func background() {
        generation += 1; authContext?.invalidate(); authContext = nil
        if enabled { NativeTerminalSessions.endAll(); locked = true; notice = nil; Task { await NativeActivity.clear() } }
    }
    func unlock(_ pin: String) {
        do { try check(pin); locked = false; notice = nil } catch { notice = error.localizedDescription }
    }
    var biometricAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }
    func bio() async {
        guard enabled, locked, authContext == nil, UserDefaults.standard.bool(forKey: "mono.lock.bio") else { return }
        let context = LAContext(); context.localizedFallbackTitle = ""; let attempt = generation
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { notice = "生物识别不可用，可使用应用密码。"; return }
        authContext = context
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "解锁 Mono Dash"), generation == attempt {
                locked = false; notice = nil
            }
        } catch { if generation == attempt { notice = "未解锁，可使用六位应用密码。" } }
        if generation == attempt { authContext = nil }
    }
}

struct MonoPrivacyGate<Content: View>: View {
    @ViewBuilder var content: () -> Content
    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }
    @StateObject private var lock = MonoLock.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage("mono.appearance") private var appearance = "system"
    @AppStorage("mono.icon") private var icon = "default"
    @AppStorage("mono.language") private var language = ""
    @State private var pin = ""
    @State private var iconWarning: String?
    @State private var promptedBiometric=false
    @State private var feedbackColor=Color.secondary
    @AppStorage("mono.lock.hiddenCount") private var hiddenCount = false
    @AppStorage("mono.lock.misleadingFeedback") private var misleading=false
    var body: some View {
        ZStack {
            // Remove the root on lock rather than just paint over presented UIKit sheets.
            if lock.locked {
                VStack(spacing: 18) {
                    Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Mono Dash 已锁定").font(.title2.bold())
                    SecureField("六位应用密码", text: $pin).textFieldStyle(.roundedBorder).keyboardType(.numberPad)
                        .overlay { if hiddenCount && !pin.isEmpty { RoundedRectangle(cornerRadius: 7).fill(Color(uiColor:.secondarySystemBackground)).overlay { Image(systemName:"lock.fill").foregroundStyle(.secondary) }.allowsHitTesting(false).accessibilityHidden(true) } }
                        .overlay(alignment:.trailing) {
                            if misleading && !pin.isEmpty {Circle().fill(feedbackColor).frame(width:9,height:9).padding(.trailing,12).allowsHitTesting(false).accessibilityHidden(true)}
                        }
                        .frame(maxWidth:220).onChange(of:pin) {_,p in
                            let cleaned=String(p.filter{$0.isASCII && $0.isNumber}.prefix(6))
                            if p != cleaned {pin=cleaned;return}
                            if misleading {feedbackColor=Bool.random() ? .green:.red}
                            else if p.count==6 {lock.unlock(p);pin=""}
                        }
                    if misleading {Button("解锁"){lock.unlock(pin);pin=""}.buttonStyle(.glassProminent).disabled(pin.count != 6)}
                    if UserDefaults.standard.bool(forKey: "mono.lock.bio"), lock.biometricAvailable {
                        Button("使用生物识别解锁", systemImage: "faceid") { Task { await lock.bio() } }
                    }
                    if let note = lock.notice { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
            } else { content() }
            if lock.enabled, phase != .active {
                Color(uiColor: .systemBackground).ignoresSafeArea().overlay(Image(systemName: "lock.fill").foregroundStyle(.secondary))
            }
        }
        .environment(\.locale, language.isEmpty ? .autoupdatingCurrent : Locale(identifier: language))
        .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        .onChange(of:phase) {_,new in
            if new == .background {pin="";promptedBiometric=false;lock.background()}
            if new == .active {
                promptBiometricsIfNeeded()
                Task {await NativePurchase.shared.refresh()}
            }
        }
        .onChange(of:lock.locked){_,locked in
            promptedBiometric=false
            if locked {promptBiometricsIfNeeded()}
        }
        .task {
            await NativeActivity.prepareOnLaunch()
            promptBiometricsIfNeeded()
            await NativePurchase.shared.start()
        }
        .task(id: "\(icon):\(systemScheme):\(phase == .active)") {
            guard phase == .active, UIApplication.shared.supportsAlternateIcons else { return }
            let wanted: String? = icon == "dark" || (icon == "adaptive" && systemScheme == .dark) ? "icon_dark" : nil
            if wanted != UIApplication.shared.alternateIconName {
                do { try await UIApplication.shared.setAlternateIconName(wanted) } catch { iconWarning = error.localizedDescription }
            }
        }
        .alert("无法更改图标", isPresented: Binding(get: { iconWarning != nil }, set: { if !$0 { iconWarning = nil } })) { Button("好") { iconWarning = nil } } message: { Text(iconWarning ?? "") }
    }
    private func promptBiometricsIfNeeded(){
        guard phase == .active,lock.locked,!promptedBiometric,UserDefaults.standard.bool(forKey:"mono.lock.bio"),lock.biometricAvailable else{return}
        promptedBiometric=true
        Task {await lock.bio()}
    }
}
struct MonoLockSettings: View {
    @ObservedObject var lock = MonoLock.shared
    @AppStorage("mono.lock.bio") var bio = false
    @AppStorage("mono.lock.widgets") var widgets = false
    @AppStorage("mono.lock.hiddenCount") var hiddenCount = false
    @AppStorage("mono.lock.misleadingFeedback") var misleading=false
    @State private var old = ""; @State private var next = ""; @State private var confirm = ""
    @State private var status: String?
    var body: some View {
        Form {
            Section(lock.enabled ? "修改应用密码" : "设置应用密码") {
                if lock.enabled { SecureField("当前密码", text: $old).keyboardType(.numberPad) }
                SecureField("新的六位数字密码", text: $next).keyboardType(.numberPad)
                SecureField("再输一次", text: $confirm).keyboardType(.numberPad)
                Button(lock.enabled ? "保存新密码" : "启用应用锁") {
                    do {
                        guard next == confirm else { throw NativePreferenceError.reason("两次密码不一致。") }
                        if lock.enabled { try lock.change(old: old, new: next) } else { try lock.enable(next) }
                        old = ""; next = ""; confirm = ""; status = "已保存。"
                    } catch { status = error.localizedDescription }
                }
            }
            if lock.enabled {
                Section {
                    Toggle("生物识别解锁", isOn: $bio).disabled(!lock.biometricAvailable)
                    Toggle("隐藏已输入的密码位数", isOn: $hiddenCount)
                    Toggle("随机颜色反馈",isOn:$misleading)
                    if misleading {Text("为防止旁人判断，输入时随机显示红绿提示，仅按解锁后校验真实密码。").font(.footnote).foregroundStyle(.secondary)}
                    Toggle("锁定时允许小组件显示服务器", isOn: $widgets)
                    Button("立即锁定") { lock.background() }
                    Button("关闭应用锁", role: .destructive) { do { try lock.disable(old); old = ""; status = "已关闭。" } catch { status = error.localizedDescription } }
                } footer: { Text("关闭锁或改密码需要当前密码。启用锁后默认隐藏小组件数据及实时活动。") }
            }
            if let status { Text(status).foregroundStyle(.secondary) }
        }.navigationTitle("应用锁")
    }
}
