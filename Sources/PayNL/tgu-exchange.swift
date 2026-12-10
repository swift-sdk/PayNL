import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public extension PayNL.TGU {
    /// PAY.'s exchange call for an order: a JSON POST on every status change,
    /// carrying the whole order. See `References/contract-notes/tgu-v2-exchange.md`.
    ///
    /// Verify the signature over the raw body first (`Signature.verify`), then
    /// decode. An unverified body only names the order; fetch its status.
    struct Exchange: Decodable, Sendable {
        public let event: String?
        public let type: String?
        public let version: Int?
        public let id: Order.ID
        public let object: Order

        public static func decode(
            _ body: Data
        ) throws -> Self {
            let exchange = try JSONDecoder().decode(Self.self, from: body)
            guard exchange.object.id == exchange.id else {
                throw PayNL.Failure.invalidResponse
            }
            return exchange
        }

        /// The reply PAY. expects: HTTP 200 with this body. `false` schedules a retry.
        public struct Reply: Encodable, Sendable {
            public let result: Bool
            public let description: String?

            public init(result: Bool, description: String? = nil) {
                self.result = result
                self.description = description
            }

            public static let accepted = Self(result: true)

            public func encoded() -> Data {
                (try? JSONEncoder().encode(self)) ?? Data(#"{"result":false}"#.utf8)
            }
        }
    }
}

public extension PayNL.TGU.Exchange {
    /// The `signature-*` headers of a signed exchange (sales location method
    /// "SIGNED JSON POST"): an HMAC over the raw body with the secret of the
    /// SL or AT code named in `signature-keyid`.
    struct Signature: Sendable, Equatable {
        public enum Algorithm: String, Sendable, Equatable {
            case sha256
            case sha512
        }

        public enum Failure: Error, Sendable, Equatable {
            /// No `signature` header: the exchange is not signed.
            case unsigned
            case unsupportedMethod(String)
            case unsupportedAlgorithm(String)
            case malformedDigest
            /// No secret is configured for this key id.
            case unknownKey(String)
            case mismatch
            /// No HMAC implementation on this platform (CryptoKit only for now).
            case unavailable
        }

        public let algorithm: Algorithm
        public let keyID: String
        public let digest: Data

        /// Header names are matched case-insensitively.
        public init(
            headers: [String: String]
        ) throws(Failure) {
            var lowered: [String: String] = [:]
            for (name, value) in headers {
                lowered[name.lowercased()] = value.trimmingCharacters(in: .whitespaces)
            }
            guard let signature = lowered["signature"], !signature.isEmpty else {
                throw .unsigned
            }
            let method = lowered["signature-method"] ?? "HMAC"
            guard method.uppercased() == "HMAC" else {
                throw .unsupportedMethod(method)
            }
            let algorithmName = lowered["signature-algorithm"] ?? ""
            guard let algorithm = Algorithm(rawValue: algorithmName.lowercased()) else {
                throw .unsupportedAlgorithm(algorithmName)
            }
            guard let digest = Self.hexBytes(signature) else {
                throw .malformedDigest
            }
            self.algorithm = algorithm
            self.keyID = lowered["signature-keyid"] ?? ""
            self.digest = digest
        }

        /// Checks `body` (the bytes as received) against the digest, with the
        /// secret for `keyID` from `secrets` (SL or AT code → its secret).
        public func verify(
            body: Data,
            secrets: [String: PayNL.Secret]
        ) throws(Failure) {
            guard let secret = secrets[keyID] else {
                throw .unknownKey(keyID)
            }
            guard let expected = Self.mac(algorithm, key: Data(secret.raw.utf8), body: body) else {
                throw .unavailable
            }
            guard Self.constantTimeEqual(expected, digest) else {
                throw .mismatch
            }
        }

        static func mac(
            _ algorithm: Algorithm,
            key: Data,
            body: Data
        ) -> Data? {
            #if canImport(CryptoKit)
            let key = SymmetricKey(data: key)
            switch algorithm {
            case .sha256:
                return Data(HMAC<SHA256>.authenticationCode(for: body, using: key))
            case .sha512:
                return Data(HMAC<SHA512>.authenticationCode(for: body, using: key))
            }
            #else
            return nil
            #endif
        }

        static func constantTimeEqual(
            _ lhs: Data,
            _ rhs: Data
        ) -> Bool {
            guard lhs.count == rhs.count else { return false }
            var difference: UInt8 = 0
            for (a, b) in zip(lhs, rhs) {
                difference |= a ^ b
            }
            return difference == 0
        }

        static func hexBytes(
            _ hex: String
        ) -> Data? {
            let scalars = Array(hex.utf8)
            guard !scalars.isEmpty, scalars.count % 2 == 0 else { return nil }
            var bytes = Data(capacity: scalars.count / 2)
            var index = 0
            while index < scalars.count {
                guard let high = nibble(scalars[index]), let low = nibble(scalars[index + 1]) else {
                    return nil
                }
                bytes.append(high << 4 | low)
                index += 2
            }
            return bytes
        }

        private static func nibble(
            _ byte: UInt8
        ) -> UInt8? {
            switch byte {
            case 48...57: byte - 48
            case 65...70: byte - 55
            case 97...102: byte - 87
            default: nil
            }
        }
    }
}
