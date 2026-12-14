import Combine
import Foundation
import Security

private final class BridgeNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor
final class RelayBridge: ObservableObject {
    private struct Keys: Codable { let gateway: String; let device: String }
    struct Job: Decodable { let id: String; let goal: String; let expires: Int }
    private struct Pair: Decodable { let device_token: String }
    private struct Poll: Decodable { let task: Job? }
    private struct Ack: Decodable { let ok: Bool }
    @Published private(set) var connected = false
    @Published var label = "未ペアリング"
    private var keys: Keys?
    private let origin: URL?
    private let gatewayHeader: String?
    // Kept as is: a new service name would drop the pairing already stored on devices.
    private static let keychainService = "gg.neighbor.advpilot.dotbridge-v1"
    private lazy var client: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6; cfg.timeoutIntervalForResource = 9
        cfg.httpShouldSetCookies = false; cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil; cfg.urlCredentialStorage = nil; cfg.waitsForConnectivity = false
        return URLSession(configuration:cfg,delegate:BridgeNoRedirect(),delegateQueue:nil)
    }()
    private static var query: [String:Any] { [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:keychainService, kSecAttrAccount as String:"pairing"] }

    init() {
        origin = (Bundle.main.object(forInfoDictionaryKey: "AdvPilotBridgeOrigin") as? String).flatMap { URL(string: $0) }
        gatewayHeader = (Bundle.main.object(forInfoDictionaryKey: "AdvPilotBridgeGatewayHeader") as? String).flatMap { $0.isEmpty ? nil : $0 }
        var q = Self.query
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary,&item)==errSecSuccess,
           let bytes=item as? Data,let v=try? JSONDecoder().decode(Keys.self,from:bytes) {
            keys=v; connected=true; label="ペアリング済み（待機オフ）"
        }
    }
    func pair(gateway: String, code: String) async {
        let gateway = gateway.trimmingCharacters(in:.whitespacesAndNewlines)
        let code = code.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (20...2048).contains(gateway.count), !gateway.unicodeScalars.contains(where:{ CharacterSet.whitespacesAndNewlines.contains($0) }),
              code.range(of:"^[0-9a-f]{48}$",options:.regularExpression) != nil else { label="接続キーまたはペアリングコードの形式を確認"; return }
        do {
            label="ペアリング中"
            let answer:Pair=try await post("phone/pair",gateway:gateway,device:nil,body:["code":code])
            guard answer.device_token.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { throw ProbeError("接続先が不正") }
            let pair=Keys(gateway:gateway,device:answer.device_token)
            let data=try JSONEncoder().encode(pair)
            SecItemDelete(Self.query as CFDictionary)
            var attrs=Self.query
            attrs[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            attrs[kSecValueData as String]=data
            guard SecItemAdd(attrs as CFDictionary,nil)==errSecSuccess else { throw ProbeError("キーを保存できません") }
            keys=pair; connected=true; label="ペアリング済み（待機オフ）"
        } catch { label=error.localizedDescription }
    }
    func forget() {
        SecItemDelete(Self.query as CFDictionary)
        keys=nil; connected=false;label="未ペアリング"
    }
    func next(armed: Bool) async throws -> Job? {
        guard let keys else { throw ProbeError("先にペアリングしてください") }
        let p:Poll=try await post("phone/next",gateway:keys.gateway,device:keys.device,body:["armed":armed])
        return p.task
    }
    func finish(_ job:Job, state:String) async throws {
        guard let keys else { throw ProbeError("ペアリングが解除されました") }
        let ack:Ack=try await post("phone/result",gateway:keys.gateway,device:keys.device,body:["id":job.id,"state":state])
        guard ack.ok else { throw ProbeError("結果を送れません") }
    }
    private func post<R:Decodable>(_ path:String,gateway:String,device:String?,body:[String:Any]) async throws -> R {
        guard let origin, let gatewayHeader, origin.scheme == "https" || origin.host == "localhost" else { throw ProbeError("連携先が設定されていません") }
        let url=origin.appendingPathComponent(path)
        var req=URLRequest(url:url);req.httpMethod="POST";req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.setValue("Bearer "+gateway,forHTTPHeaderField:gatewayHeader)
        if let device { req.setValue("Bearer "+device,forHTTPHeaderField:"Authorization") }
        req.httpBody=try JSONSerialization.data(withJSONObject:body)
        let (data,response)=try await client.data(for:req)
        guard let http=response as? HTTPURLResponse, http.statusCode==200, data.count<12000 else {
            throw ProbeError("接続先が応答しません（\((response as? HTTPURLResponse)?.statusCode ?? 0)）")
        }
        return try JSONDecoder().decode(R.self,from:data)
    }
}
