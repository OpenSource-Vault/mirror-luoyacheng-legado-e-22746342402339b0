// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

public protocol CookieVault: Sendable {
    func load(sourceID: String) throws -> Data?
    func save(_ data: Data, sourceID: String) throws
    func remove(sourceID: String) throws
}

public enum CookieSnapshot {
    public static func encode(_ cookies: [HTTPCookie], now: Date = Date()) throws -> Data {
        let records = cookies.filter { !$0.isSessionOnly && ($0.expiresDate ?? .distantPast) > now }.compactMap { cookie -> [String: Any]? in
            guard let properties = cookie.properties else { return nil }
            var record=Dictionary(uniqueKeysWithValues: properties.map { ($0.key.rawValue, $0.value) })
            // Foundation may represent Secure as Bool/NSNumber on one platform
            // and a string on another. Persist the canonical cookie property.
            if cookie.isSecure{record[HTTPCookiePropertyKey.secure.rawValue]="TRUE"}
            return record
        }
        return try PropertyListSerialization.data(fromPropertyList: records, format: .binary, options: 0)
    }
    public static func decode(_ data: Data, now: Date = Date()) throws -> [HTTPCookie] {
        guard let records = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [[String: Any]] else { throw NetworkError.invalidConfiguration }
        return records.compactMap { record in
            HTTPCookie(properties: Dictionary(uniqueKeysWithValues: record.map { (HTTPCookiePropertyKey(rawValue: $0.key), $0.value) }))
        }.filter { !$0.isSessionOnly && ($0.expiresDate ?? .distantPast) > now }
    }
}
#if canImport(Security)
/// Explicit per-source opt-in. No credentials are exported with source JSON.
public struct KeychainCookieVault: CookieVault {
    private let service:String
    public init() {service="org.opensourcevault.legado.reader.cookies"}
    // Separate authorization records from credentials/cookie namespaces.
    init(service:String){self.service=service}
    private func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id,
         kSecUseDataProtectionKeychain as String: true]
    }
    public func load(sourceID: String) throws -> Data? {
        var q = query(sourceID)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return data
    }
    public func save(_ data: Data, sourceID: String) throws {
        let q = query(sourceID)
        let update = [kSecValueData as String: data] as CFDictionary
        var status = SecItemUpdate(q as CFDictionary, update)
        if status == errSecItemNotFound {
            var add = q
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
            if status == errSecDuplicateItem { status = SecItemUpdate(q as CFDictionary, update) }
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    public func remove(sourceID: String) throws {
        let status = SecItemDelete(query(sourceID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
#endif
