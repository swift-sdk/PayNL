import CryptoKit
import Foundation
import PayNL

private let exchangeBody = Data(
    #"{"event":"status_changed","type":"order","version":1,"id":"68595063-5034-86b9-199f-737862303481","object":{"id":"68595063-5034-86b9-199f-737862303481","serviceId":"SL-1234-1234","orderId":"50806105020X3481","reference":"INV2026-0142","status":{"code":100,"action":"PAID"},"amount":{"value":15000,"currency":"EUR"},"links":{"status":"https://connect.pay.nl/v2/orders/68595063/status","redirect":{"href":"https://checkout.pay.nl/x"}}}}"#.utf8
)

private func hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func runTGUExchangeTests() throws {
    // decode: envelope + full order, links tolerant of object shapes
    let exchange = try PayNL.TGU.Exchange.decode(exchangeBody)
    guard exchange.id.raw == "68595063-5034-86b9-199f-737862303481",
          exchange.object.status?.code == 100,
          exchange.object.reference == "INV2026-0142",
          exchange.object.amount?.value == 15_000,
          exchange.object.links?.status != nil,
          exchange.object.links?.redirect?.host == "checkout.pay.nl"
    else { throw PayNL.Failure.invalidResponse }

    // an envelope whose id disagrees with its object is refused
    let mismatched = Data(#"{"id":"a","object":{"id":"b"}}"#.utf8)
    guard (try? PayNL.TGU.Exchange.decode(mismatched)) == nil else {
        throw PayNL.Failure.invalidResponse
    }

    // signatures: both algorithms, header names case-insensitive
    let secret = try PayNL.Secret("fixture-secret")
    let secrets = ["SL-1234-1234": secret]
    let key = SymmetricKey(data: Data("fixture-secret".utf8))
    let sha512 = hex(Data(HMAC<SHA512>.authenticationCode(for: exchangeBody, using: key)))
    let sha256 = hex(Data(HMAC<SHA256>.authenticationCode(for: exchangeBody, using: key)))

    let signed512 = try PayNL.TGU.Exchange.Signature(headers: [
        "Signature": sha512.uppercased(),
        "Signature-Method": "HMAC",
        "Signature-Algorithm": "SHA512",
        "Signature-KeyId": "SL-1234-1234",
    ])
    try signed512.verify(body: exchangeBody, secrets: secrets)

    let signed256 = try PayNL.TGU.Exchange.Signature(headers: [
        "signature": sha256,
        "signature-algorithm": "sha256",
        "signature-keyid": "SL-1234-1234",
    ])
    try signed256.verify(body: exchangeBody, secrets: secrets)

    // a body changed after signing fails
    var tampered = exchangeBody
    tampered.append(0x20)
    do {
        try signed512.verify(body: tampered, secrets: secrets)
        throw PayNL.Failure.invalidResponse
    } catch PayNL.TGU.Exchange.Signature.Failure.mismatch {}

    // unknown key id, unsigned, unknown algorithm, malformed digest
    do {
        try signed512.verify(body: exchangeBody, secrets: [:])
        throw PayNL.Failure.invalidResponse
    } catch PayNL.TGU.Exchange.Signature.Failure.unknownKey("SL-1234-1234") {}

    guard (try? PayNL.TGU.Exchange.Signature(headers: [:])) == nil,
          (try? PayNL.TGU.Exchange.Signature(headers: ["signature": sha256, "signature-algorithm": "md5"])) == nil,
          (try? PayNL.TGU.Exchange.Signature(headers: ["signature": "xyz", "signature-algorithm": "sha256"])) == nil
    else { throw PayNL.Failure.invalidResponse }

    // reply body PAY. expects
    let reply = String(decoding: PayNL.TGU.Exchange.Reply.accepted.encoded(), as: UTF8.self)
    guard reply == #"{"result":true}"# else { throw PayNL.Failure.invalidResponse }
}
