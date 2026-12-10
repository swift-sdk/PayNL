# TGU order exchange calls: contract notes and limitations

Status: SDK support in `PayNL.TGU.Exchange` (decode, `Signature` verify, `Reply`), covered by fixtures in `t_paynl`. Live-observed 2026-12-10 (test mode, v2 orders, sales location method SIGNED JSON POST): POST calls carrying the envelope below decode with `Exchange.decode`, one per status change (pending, pending, paid), and `{"result": true}` ends the retries. They are signed: `signature-keyid` is the AT code (the secret is the API token), `signature-algorithm` SHA512, and `Signature.verify` accepts them.
Reviewed: 2026-12-10.

## What PAY. sends

An order created through the order API (`exchangeUrl` on create, or the sales location's exchange setting) gets a call on every status change. The docs describe it as a JSON POST; they do not state the method or `Content-Type` outright, and they do not name `/v2/orders` (the pages say "Order:Create" / "multi core").

Example body (docs, `docs/orders-1`):

```json
{
  "event": "status_changed",
  "type": "order",
  "version": 1,
  "id": "68595063-5034-86b9-199f-737862303481",
  "object": {
    "id": "68595063-5034-86b9-199f-737862303481",
    "serviceId": "SL-1234-1234",
    "orderId": "50806105020X3481",
    "uuid": "a63f7378-6230-3481-5080-6105020a3481",
    "status": { "code": 100, "action": "PAID" }
  }
}
```

- The order id used by `GET /v2/orders/{id}/status` is top-level `id` and `object.id` (equal in the examples).
- `object.orderId` is the human-readable transaction-style id, not the UUID. `object.uuid` differs from `object.id` and is undocumented.
- `object` otherwise carries the full order: `reference`, `description`, `amount`, `paidAmount` (signing sample only), `payments[]`, `integration.test`, timestamps, `links`.
- The examples disagree on `object.type` (`"sale"` in one, absent in the other).
- Query parameters on the exchange URL (`?type=order&id=…&event=…`) are "for logging purposes only and are not considered safe".

## What the merchant answers

- HTTP 200 with a JSON body whose top-level `result` is `true`: `{"result": true}` or `{"result": true, "description": "..."}`.
- `{"result": false, ...}` or no `result` key schedules a retry. The plain `TRUE` / `TRUE|comment` body is for the legacy GET/POST exchange types only.
- PAY. waits about 5000 ms.

## Retries

Configured per sales location ("Repeat call"). PAY. recommends 6 times within 2 hours (30 s, 50 s, 70 s, 5 min, 30 min, 60 min). Other schemes: 8 every 15 minutes, 10 or 11 within 24 hours, one retry after 5 s. After the last failure PAY. mails the contacts with "technical problems" enabled. Exchange logs are kept 35 days.

## Signing

Enable "SIGNED JSON POST" (method ID 4) on the sales location. Headers:

- `signature-method`: `HMAC` (the only method).
- `signature-algorithm`: the hash. The docs disagree (SHA512 in the TGU sample, SHA256 elsewhere); observed 2026-12-10 for our sales location: `SHA512`. The SDK reads the header and accepts either.
- `signature-keyid`: which secret signed it, an SL code (`SL-1234-1234`) or AT code (`AT-1234-1234`), depending on which created the object.
- `signature`: hex HMAC digest.

Verify over the **raw body bytes** before decoding JSON (re-serialized JSON changes the digest), with the secret belonging to `signature-keyid`, compared in constant time. PAY.'s PHP reference: `paynl/request-signing`.

With a verified signature the docs say no status call is needed. Without verification, treat the body as naming an order only and fetch `GET /v2/orders/{id}/status`.

## Status codes

The docs have no complete table. Codes documented for order exchanges (from the signing sample):

| code | action |
|---|---|
| 20 | CREATED |
| 50 | PENDING |
| 95 | AUTHORIZED |
| 100 | PAID |
| -60 | FAILED |
| -80 | EXPIRED |
| -90 | CANCELLED |

Not documented on these pages: refunds (often cited as -81/-82), 90/97/98, -63. Record them under `References/manual-findings/` when observed.

## Open gaps

- Signature verification uses CryptoKit; on platforms without it `verify` throws `.unavailable` (add swift-crypto when a Linux consumer needs it).
- `Order.Links` now tolerates non-string link values (`{"href": …}` objects are read, others dropped) so a full order in an exchange body cannot fail on its links.
- Confirm against a test-environment order: method, `Content-Type`, which algorithm the header carries for our sales location, and that v2 orders produce this envelope.

## Sources

- https://developer.pay.nl/v4.0/docs/handling-the-exchange-calls
- https://developer.pay.nl/v4.0/docs/exchange-handling
- https://developer.pay.nl/docs/orders-1 (`/v4.0/docs/orders` returns 404)
- https://developer.pay.nl/v4.0/docs/signing
- https://developer.pay.nl/v4.0/docs/retry-schemes
