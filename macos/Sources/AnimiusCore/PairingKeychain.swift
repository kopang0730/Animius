import Foundation
import Security

package enum PairingKeychainError: Error, LocalizedError {
    case missing, cancelled, locked, denied, invalid, conflict, other(OSStatus)

    package init(_ code: OSStatus) {
        switch code {
        case errSecItemNotFound: self = .missing
        case errSecUserCanceled: self = .cancelled
        case errSecInteractionNotAllowed: self = .locked
        case errSecAuthFailed: self = .denied
        default: self = .other(code)
        }
    }

    package var errorDescription: String? {
        switch self {
        case .missing: "此 Mac 用户还没有配对码。请从已配对的 Mac 复制，选择「导入配对码」。"
        case .cancelled: "已取消钥匙串授权。请重试并允许 Animius 读取配对码。"
        case .locked: "钥匙串已锁定或当前无法显示授权窗口。请解锁登录钥匙串后重试。"
        case .denied: "钥匙串未授权。请重试并允许 Animius 访问「Animius 跨端同步配对码」。"
        case .invalid: "钥匙串内的配对码无法识别。原记录已保留。"
        case .conflict: "本机已保存另一个配对码。为避免合并到不同资料库，已停止导入。"
        case .other(let code): "无法访问登录钥匙串（\(code)），请重试。"
        }
    }
}

/// Use the same login keychain record as the original provisioning tool.
/// Import never overwrites a record, including one created during validation.
package struct PairingKeychain {
    private let service: String
    package init(service: String = "com.kopang0730.Animius.library-sync") {
        self.service = service
    }

    private var identity: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "owner"]
    }

    package func read() throws -> SyncAccount {
        var query = identity
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        guard status == errSecSuccess else { throw PairingKeychainError(status) }
        guard let data = value as? Data,
              let account = try? SyncAccount(String(decoding: data, as: UTF8.self)) else {
            throw PairingKeychainError.invalid
        }
        return account
    }

    package func save(_ account: SyncAccount) throws {
        var item = identity
        item[kSecValueData] = Data(account.code.utf8)
        item[kSecAttrLabel] = "Animius 跨端同步配对码"
        item[kSecAttrSynchronizable] = false
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try read().code == account.code else { throw PairingKeychainError.conflict }
        } else if status != errSecSuccess {
            throw PairingKeychainError(status)
        }
    }
}
