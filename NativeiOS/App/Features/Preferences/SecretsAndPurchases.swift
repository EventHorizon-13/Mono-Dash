// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Combine
import Security
import StoreKit

enum NativePreferenceError: LocalizedError {
    case reason(String)
    var errorDescription: String? { switch self { case .reason(let message): return message } }
}

enum PrivateItems {
    static let service = (Bundle.main.bundleIdentifier ?? "MonoDash") + ".preferences"
    static func query(_ key: String, service: String, group: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                 kSecAttrService as String: service, kSecAttrAccount as String: key]
        if let group { q[kSecAttrAccessGroup as String] = group }; return q
    }
    static func read(_ key: String, service: String = service, group: String? = nil) throws -> Data? {
        var q = query(key, service: service, group: group)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw NativePreferenceError.reason("钥匙串暂不可用（\(status)）") }
        return data
    }
    static func put(_ data: Data?, key: String, service: String = service, group: String? = nil) throws {
        let q = query(key, service: service, group: group)
        let status: OSStatus
        if let data {
            let fields: [String: Any] = [kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            var result = SecItemUpdate(q as CFDictionary, fields as CFDictionary)
            if result == errSecItemNotFound { result = SecItemAdd(q.merging(fields) { _, v in v } as CFDictionary, nil) }
            status = result
        } else { status = SecItemDelete(q as CFDictionary) }
        guard status == errSecSuccess || (data == nil && status == errSecItemNotFound) else {
            throw NativePreferenceError.reason("无法保存到钥匙串（\(status)）")
        }
    }
}

@MainActor
final class NativePurchase: ObservableObject {
    static let shared = NativePurchase()
    @Published private(set) var isUnlimited = false
    @Published private(set) var products: [Product] = []
    @Published private(set) var offers: [RCOption] = []
    @Published private(set) var loading = false
    @Published private(set) var status: String?
    private var observer: Task<Void, Never>?
    private var ids: Set<String> {
        let value = Bundle.main.object(forInfoDictionaryKey: "MonoUnlimitedProductIDs") as? String ?? ""
        return Set(value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && !$0.contains("$(") })
    }
    func mayAdd(currentCount: Int) -> Bool { currentCount < 1 || isUnlimited }
    func start() async {
        if NativeRevenueBridge.shared.isConfigured {
            if observer == nil {
                observer=Task{[weak self] in
                    await NativeRevenueBridge.shared.observe{[weak self] active in self?.isUnlimited=active}
                }
            }
            await refresh();return
        }
        if observer == nil {
            observer = Task { [weak self] in
                for await result in Transaction.updates {
                    guard let self, case .verified(let tx) = result, self.ids.contains(tx.productID) else { continue }
                    await self.refresh(); await tx.finish()
                }
            }
        }
        await refresh()
    }
    func refresh() async {
        if NativeRevenueBridge.shared.isConfigured {
            do{isUnlimited=try await NativeRevenueBridge.shared.active()}catch{status=error.localizedDescription};return
        }
        var active = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result, ids.contains(tx.productID),
               tx.revocationDate == nil, !tx.isUpgraded, (tx.expirationDate ?? .distantFuture) > Date() { active = true }
        }
        isUnlimited = active
    }
    func loadProducts() async {
        guard !loading else { return }; loading = true; defer { loading = false }
        await refresh()
        if NativeRevenueBridge.shared.isConfigured {
            do{ offers=try await NativeRevenueBridge.shared.offerings();status=offers.isEmpty ? "当前商店没有可用商品。":nil }catch{status=error.localizedDescription};return
        }
        guard !ids.isEmpty else { status = "此构建未配置 App Store 商品。免费版可添加一台服务器。"; return }
        do { products = try await Product.products(for: ids); status = products.isEmpty ? "当前商店没有可用商品。" : nil }
        catch { status = error.localizedDescription }
    }
    func buy(_ product: Product) async {
        guard !loading, ids.contains(product.id) else { return }; loading = true; defer { loading = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let tx) = result, ids.contains(tx.productID) else { throw NativePreferenceError.reason("购买凭据未通过系统验证。") }
                await refresh(); await tx.finish(); status = isUnlimited ? "已解锁。" : "未发现有效授权。"
            case .pending: status = "购买等待批准。"
            case .userCancelled: status = nil
            @unknown default: status = "未知交易状态。"
            }
        } catch { status = error.localizedDescription }
    }
    func buyOffering(_ p:RCOption) async {
        guard !loading else {return};loading=true;defer{loading=false}
        do {let result=try await NativeRevenueBridge.shared.buy(p.id);isUnlimited=result.active
            status=result.cancelled ? nil : (result.active ? "已解锁。":"未发现有效授权。")}catch{status=error.localizedDescription}
    }
    func restore() async {
        if NativeRevenueBridge.shared.isConfigured {
            guard !loading else{return};loading=true;defer{loading=false}
            do {isUnlimited=try await NativeRevenueBridge.shared.restore();status=isUnlimited ? "购买已恢复。":"未找到本应用的购买记录。"}catch{status=error.localizedDescription};return
        }
        guard !ids.isEmpty else { status = "此安装包未配置 App Store 商品，无法恢复其他应用的购买。"; return }
        guard !loading else { return }; loading = true; defer { loading = false }
        do { try await AppStore.sync(); await refresh(); status = isUnlimited ? "购买已恢复。" : "未找到本应用的购买记录。" }
        catch { status = error.localizedDescription }
    }
}
