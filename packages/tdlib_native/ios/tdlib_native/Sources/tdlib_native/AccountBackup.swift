import CommonCrypto
import CryptoKit
import Flutter
import Foundation

/// Account backups: an account's TDLib login files, sealed with a password of the
/// user's own. Whoever has the file and the password is signed in as the account,
/// so the password is never stored and a wrong one opens nothing.
///
/// File layout:
///   "CCGBAK01" | PBKDF2 rounds (UInt32, big-endian) | salt (16) | AES-256-GCM nonce (12) | ciphertext | tag (16)
/// The key is PBKDF2-HMAC-SHA256 of the password; the header before the nonce is
/// authenticated along with the ciphertext, so it can't be altered either.
enum AccountBackupCrypto {
  static let magic = Data("CCGBAK01".utf8)
  static let rounds: UInt32 = 600_000
  private static let headerLength = 8 + 4 + 16

  enum Failure: Error {
    case notBackup
    case wrongPassword
    case crypto
  }

  static func seal(_ plain: Data, password: String) throws -> Data {
    var salt = [UInt8](repeating: 0, count: 16)
    guard SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) == errSecSuccess else { throw Failure.crypto }
    var header = magic
    header.append(contentsOf: [UInt8(rounds >> 24 & 0xff), UInt8(rounds >> 16 & 0xff), UInt8(rounds >> 8 & 0xff), UInt8(rounds & 0xff)])
    header.append(contentsOf: salt)
    let key = try deriveKey(password, salt: salt, rounds: rounds)
    guard let sealed = try AES.GCM.seal(plain, using: key, authenticating: header).combined else { throw Failure.crypto }
    return header + sealed
  }

  static func open(_ file: Data, password: String) throws -> Data {
    let bytes = [UInt8](file)
    guard bytes.count > headerLength + 12 + 16, Data(bytes[0..<magic.count]) == magic else { throw Failure.notBackup }
    let rounds = bytes[8..<12].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    // Far outside what seal writes: not a file of ours (or one made to stall us).
    guard rounds >= 100_000, rounds <= 10_000_000 else { throw Failure.notBackup }
    let salt = Array(bytes[12..<headerLength])
    let key = try deriveKey(password, salt: salt, rounds: rounds)
    do {
      let box = try AES.GCM.SealedBox(combined: Data(bytes[headerLength...]))
      return try AES.GCM.open(box, using: key, authenticating: Data(bytes[0..<headerLength]))
    } catch {
      // A wrong password and a damaged file look the same to GCM.
      throw Failure.wrongPassword
    }
  }

  private static func deriveKey(_ password: String, salt: [UInt8], rounds: UInt32) throws -> SymmetricKey {
    var out = [UInt8](repeating: 0, count: 32)
    let status = CCKeyDerivationPBKDF(
      CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, salt, salt.count,
      CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
    guard status == kCCSuccess else { throw Failure.crypto }
    return SymmetricKey(data: out)
  }

  /// Runs [work] off the main thread (the key takes a moment on purpose) and
  /// answers Flutter with its bytes, or an error Dart turns into words.
  static func answer(_ result: @escaping FlutterResult, _ work: @escaping () throws -> Data) {
    DispatchQueue.global(qos: .userInitiated).async {
      let reply: Any
      do {
        reply = FlutterStandardTypedData(bytes: try work())
      } catch Failure.notBackup {
        reply = FlutterError(code: "not_backup", message: nil, details: nil)
      } catch Failure.wrongPassword {
        reply = FlutterError(code: "wrong_password", message: nil, details: nil)
      } catch {
        reply = FlutterError(code: "crypto", message: "\(error)", details: nil)
      }
      DispatchQueue.main.async { result(reply) }
    }
  }
}
