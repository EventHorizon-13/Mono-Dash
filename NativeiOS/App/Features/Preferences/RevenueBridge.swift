// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
#if canImport(RevenueCat)
import RevenueCat
#endif

struct RCOption:Identifiable {
    let id:String; let name:String; let price:String
}
@MainActor final class NativeRevenueBridge {
    static let shared=NativeRevenueBridge()
    private let entitlement="Mono Dash Unlimited"
    #if canImport(RevenueCat)
    private var packages:[RevenueCat.Package]=[]
    #endif
    private var key:String? {
        guard let value=Bundle.main.object(forInfoDictionaryKey:"MonoRevenueCatPublicKey") as? String, value.hasPrefix("appl_"),value.count>12 else{return nil}
        return value
    }
    var isConfigured:Bool {
        #if canImport(RevenueCat)
        return key != nil
        #else
        return false
        #endif
    }
    private var unavailable:NativePreferenceError {.reason("此构建未配置 RevenueCat。")}
    #if canImport(RevenueCat)
    private func service()throws->Purchases {
        guard let key else {throw unavailable}
        if !Purchases.isConfigured {Purchases.configure(withAPIKey:key)}
        return Purchases.shared
    }
    #endif
    func active() async throws->Bool {
        #if canImport(RevenueCat)
        let info=try await service().customerInfo()
        return info.entitlements[entitlement]?.isActive == true
        #else
        throw unavailable
        #endif
    }
    func observe(_ update:@escaping @MainActor (Bool)->Void) async {
        #if canImport(RevenueCat)
        guard let service=try? service() else{return}
        for await info in service.customerInfoStream {
            if Task.isCancelled{return}
            update(info.entitlements[entitlement]?.isActive == true)
        }
        #endif
    }
    func offerings() async throws->[RCOption] {
        #if canImport(RevenueCat)
        let result=try await service().offerings();packages=result.all["default"]?.availablePackages ?? []
        return packages.map {RCOption(id:$0.identifier,name:$0.storeProduct.localizedTitle,price:$0.localizedPriceString)}
        #else
        throw unavailable
        #endif
    }
    func buy(_ id:String) async throws->(active:Bool,cancelled:Bool) {
        #if canImport(RevenueCat)
        guard let p=packages.first(where:{$0.identifier==id}) else{throw NativePreferenceError.reason("商品已更改，请刷新。")}
        let result=try await service().purchase(package:p)
        return (result.customerInfo.entitlements[entitlement]?.isActive == true,result.userCancelled)
        #else
        throw unavailable
        #endif
    }
    func restore() async throws->Bool {
        #if canImport(RevenueCat)
        let info=try await service().restorePurchases();return info.entitlements[entitlement]?.isActive == true
        #else
        throw unavailable
        #endif
    }
    var betaURL:URL? {
        guard isConfigured,let value=Bundle.main.object(forInfoDictionaryKey:"MonoBetaURL") as? String,let parts=URLComponents(string:value),
              parts.scheme=="https",parts.host != nil,parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,let url=parts.url else{return nil}
        return url.appendingPathComponent("v1/apps/mono-dash/testflight-applications")
    }
    func beta(email:String) async throws->String {
        #if canImport(RevenueCat)
        guard let url=betaURL, email.count<=254,email.range(of:#"^[^\s@]+@[^\s@]+\.[^\s@]+$"#,options:.regularExpression) != nil else{throw NativePreferenceError.reason("请填写有效邮箱。")}
        var r=URLRequest(url:url);r.httpMethod="POST";r.timeoutInterval=35;r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        r.httpBody=try JSONEncoder().encode(["email":email,"revenuecat_customer_id":try service().appUserID])
        let config=URLSessionConfiguration.ephemeral;config.httpCookieStorage=nil;config.urlCredentialStorage=nil
        let session=URLSession(configuration:config,delegate:BetaRedirectGuard(),delegateQueue:nil);defer{session.finishTasksAndInvalidate()}
        let(data,res)=try await session.data(for:r)
        guard let http=res as? HTTPURLResponse,(200...299).contains(http.statusCode),data.count<65_536 else{throw NativePreferenceError.reason("服务端没有接收申请。")}
        struct Response:Decodable{var status:String;var email:String}
        let out=try JSONDecoder().decode(Response.self,from:data)
        return "申请已提交：\(out.status)"
        #else
        throw unavailable
        #endif
    }
}
private final class BetaRedirectGuard:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
struct NativeBetaForm:View {
    @State var email="";@State var consent=false;@State var busy=false;@State var message:String?
    var body:some View {
        Form{
            Section {TextField("接收邀请的邮箱",text:$email).textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled()}
            if let host=NativeRevenueBridge.shared.betaURL?.host {Text("申请会将这个邮箱和你的购买系统用户标识发送至 \(host)。").font(.footnote)}
            Toggle("同意提交申请资料",isOn:$consent)
            Button("申请 TestFlight"){Task{busy=true;defer{busy=false};do{message=try await NativeRevenueBridge.shared.beta(email:email)}catch{message=error.localizedDescription}}}.disabled(busy || !consent || email.isEmpty)
            if let message {Text(message)}
        }.navigationTitle("TestFlight 申请")
    }
}
