// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import CommonCrypto
import Security
import StorageCore

/// Versioned authenticated encryption, with a random salt and AES-GCM nonce.
/// PBKDF2-HMAC-SHA256 is fixed by the format version, not attacker-controlled.
public enum EncryptedBackup{
    private static let magic=Data("READER-ENCRYPTED-1\n".utf8)
    public static let maxBytes=BackupFormat.maxBytes+128
    public static func isEncrypted(_ data:Data)->Bool{data.starts(with:magic)}
    private static func key(_ password:String,salt:Data)throws->SymmetricKey{
        let bytes=Data(password.utf8)
        guard (12...1024).contains(bytes.count),salt.count==16 else{throw BackupError.invalid}
        var output=Data(count:32)
        let status=output.withUnsafeMutableBytes{out in
            bytes.withUnsafeBytes{pass in
                salt.withUnsafeBytes{saltBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),pass.baseAddress?.assumingMemoryBound(to:Int8.self),bytes.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to:UInt8.self),salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),600_000,out.baseAddress?.assumingMemoryBound(to:UInt8.self),32)
                }
            }
        }
        guard status==kCCSuccess else{throw BackupError.invalid}
        return SymmetricKey(data:output)
    }
    public static func seal(_ data:Data,password:String)throws->Data{
        _=try BackupFormat.inspect(data)
        var salt=Data(count:16)
        let status=salt.withUnsafeMutableBytes{SecRandomCopyBytes(kSecRandomDefault,16,$0.baseAddress!)}
        guard status==errSecSuccess else{throw BackupError.invalid}
        let header=magic+salt
        let box=try AES.GCM.seal(data,using:key(password,salt:salt),authenticating:header)
        guard let combined=box.combined else{throw BackupError.invalid}
        let result=header+combined
        guard result.count<=maxBytes else{throw BackupError.limit}
        return result
    }
    public static func open(_ data:Data,password:String)throws->Data{
        let headerLength=magic.count+16
        guard isEncrypted(data),data.count>headerLength+28,data.count<=maxBytes else{throw BackupError.invalid}
        let header=Data(data.prefix(headerLength)),salt=Data(header.suffix(16))
        let box=try AES.GCM.SealedBox(combined:Data(data.dropFirst(headerLength)))
        let raw=try AES.GCM.open(box,using:key(password,salt:salt),authenticating:header)
        _=try BackupFormat.inspect(raw);return raw
    }
    /// Transport validation only; decryption and full database validation must
    /// happen before restore. No password is sent to the server.
    public static func validateTransport(_ data:Data)throws{
        if isEncrypted(data){
            guard data.count>magic.count+16+28,data.count<=maxBytes else{throw BackupError.invalid}
        }else{_=try BackupFormat.inspect(data)}
    }
}
