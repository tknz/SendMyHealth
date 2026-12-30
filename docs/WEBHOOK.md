# Implementing a SendMyHealth webhook receiver

SendMyHealth can send selected Apple Health records directly to an HTTPS endpoint under your control. This document specifies the iOS client's current wire contract. It does not require a SendMyHealth account or a particular server implementation.

## 1. Quick start

1. Deploy an HTTPS endpoint such as `https://health.example.org/v1/apple-health` with a valid certificate and no redirect.
2. Authenticate the sender using a dedicated bearer token, client certificate, or configured custom headers.
3. Accept POST requests containing [v1 JSON pages](JSON.md). Use a durable database transaction or durable queue before acknowledging them.
4. In SendMyHealth, open Destinations → Set up manually → Add server. Enter the complete HTTPS URL and credentials, then select Test connection. Enable SendMyHealth receipts in Advanced for the strict status contract below.
5. Choose groups, starting dates and GPS preferences for automatic sync, or leave sync off and send selected records once from Export.

The URL cannot contain a username/password, query string or fragment. Non-default HTTPS ports are supported. Requests use standard certificate validation, TLS 1.2 or newer, and do not follow redirects.

## 2. HTTP request

```http
POST /v1/apple-health HTTP/1.1
Host: health.example.org
User-Agent: SendMyHealth/1
Content-Type: application/json
Authorization: Bearer YOUR_PER_SENDER_TOKEN
```

The body is UTF-8 JSON containing one page object; never a date-range file's top-level array. It may contain any combination of workouts, quantity samples, sleep intervals and deletion notices. Multiple requests can make up a single export.

Bearer authentication is optional in the app. Custom headers can be added, including `CF-Access-Client-Id` and `CF-Access-Client-Secret` for Cloudflare Access. Header names must consist of ASCII letters, digits, hyphens or underscores. Non-empty values must be printable ASCII. Reserved and duplicate header names are rejected (case-insensitive): Authorization, Content-Type, Host, Content-Length, Cookie, Connection, Content-Encoding, User-Agent, Transfer-Encoding, Proxy-Authorization, X-Apple-Archive, Content-Range.

The app can import a password-protected PKCS #12 client identity (.p12/.pfx, one identity and private key, less than 1 MiB) for mutual TLS. The receiver must request and verify the client certificate, or use a trusted proxy that does so. Do not identify a sender from a client-supplied header alone. Scope all data access and records to the authenticated sender.

### Encodings

| Advanced compression | Content-Type | Content-Encoding | Body |
| --- | --- | --- | --- |
| Plain (default) | application/json | absent | JSON page |
| Gzip | application/json | gzip | Gzip-compressed JSON page |
| ZIP | application/zip | absent | ZIP with one unencrypted DEFLATE member, `health.json` |

There is no password or encryption inside webhook compression. HTTPS protects data in transit; local ZIP export and encrypted WebDAV/S3 objects are separate features. ZIP receivers should inspect the member list, reject unexpected names or extra members and decompress the fixed member without extracting paths. Limit both compressed and decompressed bytes.

JSON is normally split around 6,000,000 bytes; one record may be up to 90,000,000 bytes. Both the uncompressed input and compressed packet are capped at 90,000,000 bytes. Configure body and decompression limits, request timeouts and intermediary upload limits accordingly. A small deployment can impose smaller limits, but oversized sends will fail; HTTP 413 is not automatically rebatch-split.

## 3. Tests and receipts

A connection test contains no actual readings:

```json
{
  "schema": "open-health-export/v1",
  "exportedAt": "2026-12-30T18:22:14.123Z",
  "test": true,
  "workouts": [],
  "metrics": [],
  "sleep": [],
  "deleted": []
}
```

Authenticate and validate the request, then return `204 No Content`. Do not store the test as health data or require populated arrays. The selected compression and credentials also apply to the test.

| HTTP status | Meaning / app behaviour |
| --- | --- |
| 204 | Accepted for tests and uploads in strict or standard mode. Recommended after durable ingestion. Empty response. |
| 202 | Accepted for actual uploads in strict or standard mode; not for strict tests. Use only after a durable queue has accepted responsibility. |
| Other 2xx | Accepted only in standard webhook mode. |
| 400, 415, 422 | Malformed payload, unsupported media type or invalid schema. No automatic retry. |
| 401, 403 | Authentication or authorisation failure. No automatic retry. |
| 413 | Request too large. No automatic retry. |
| 408, 429, 500, 502, 503, 504 | App may retry twice (three attempts total). |
| 3xx | Not followed. |

The app does not parse a JSON receipt body or poll a 202 job. It considers an accepted response status an acknowledgement; do not return success before durable persistence or queue acceptance. The timeout on each request is 120 seconds. On retryable responses the app honours an integer `Retry-After` in seconds (1–60 seconds); otherwise it waits approximately two then four seconds. A larger Retry-After stops retries. It also retries network connection loss and timeouts. Pause and interruption can happen between batches.

## 4. Durable and idempotent ingestion

Delivery is at least once in practice, not an exactly-once protocol. A server can commit a request and lose its response; the app can retry that same request. If some fragments succeed and later fragments fail, a subsequent sync may replay already accepted records. HealthKit anchors are advanced locally only after all fragments of the pending page have been acknowledged. Neither batch IDs nor stable idempotency keys are currently sent.

Use the authenticated principal as sender identity, not source field or IP address. A suitable database model:

| Collection | Unique key | Notes |
| --- | --- | --- |
| workouts | sender, workout UUID | Save source, dates, activity code, distances. |
| routes | sender, workout UUID | Replace with an explicitly present route; retain when a subsequent page omits it. |
| readings | sender, metric name, sample UUID | Save series units/identifier and sample provenance. |
| sleep | sender, sleep UUID | Save interval and stage. |
| tombstones | sender, record type, UUID | Preserve deletion state to avoid resurrecting records from replays. |

Apply each page in a database transaction; roll back failures. Validate the complete page first, and process explicit deletions, including a workout's route. Define a tombstone retention policy appropriate to the receiver. Raw sample identifiers distinguish multiple sources sharing the same timestamp. Absence of records in a page must never trigger deletion.

### Receiver pseudocode

```text
POST /v1/apple-health:
    sender = authenticate_request()
    if not sender: return 401

    if X-Apple-Archive is present:
        return handle_archive_upload(sender, request)  # optional section 6

    body = read_with_limit(90_000_000)
    page = decode_json_gzip_or_single_health_json_zip(body, headers,
                                                     max_output=90_000_000)
    validate_v1_page(page)  # including UUIDs, timestamps, types, finite numbers

    if page.test == true:
        require_empty_record_arrays(page)
        return 204

    transaction:
        for workout in page.workouts:
            upsert_workout_unless_tombstoned(sender, workout)
            if route_present(workout):
                upsert_route_unless_tombstoned(sender, workout.id, workout.route)
        for series in page.metrics:
            for reading in series.data:
                upsert_reading_unless_tombstoned(sender, series, reading)
        for sleep in page.sleep:
            upsert_sleep_unless_tombstoned(sender, sleep)
        for deletion in page.deleted:
            tombstone_and_delete(sender, deletion.type, deletion.id)

    return 204
```

Handle malformed data with a non-2xx response, rather than silently dropping part of a request. Bound CPU/memory, record counts and concurrency per sender; apply rate limits and storage quotas. Do not log bearer tokens, uploaded bodies, GPS tracks or other health records in proxy/access/error logs. Store health data securely and permit the sender to delete their retained remote records.

### Test without the app

```sh
export SMH_URL=https://health.example.org/v1/apple-health
# Set SMH_TOKEN from your credential store, not shell history.
curl --fail-with-body -i "$SMH_URL" \
  -H "Authorization: Bearer $SMH_TOKEN" \
  -H "Content-Type: application/json" \
  --data '{"schema":"open-health-export/v1","exportedAt":"2026-12-30T18:22:14.123Z","test":true,"workouts":[],"metrics":[],"sleep":[],"deleted":[]}'
```

Expected response: HTTP 204, no response body. Test actual synthetic samples from [JSON.md](JSON.md), then send the same page twice and confirm only one copy of each record exists. Also test a deletion, gzip/ZIP if enabled, a lost response, 429 with Retry-After, invalid credentials, malformed JSON and oversized requests.

## 5. Optional QR provisioning

Manual setup works without a pairing API. A receiver can generate a QR code containing the following JSON (up to 2,000 UTF-8 bytes):

```json
{"schema":"sendmyhealth/pair/v1","url":"https://health.example.org/v1/apple-health"}
```

For a static invitation, the only optional fields are `bearer` (non-empty string without spaces) and `headers` (object of up to 16 string pairs). Treat any QR embedding long-lived credentials as secret. The app displays the destination for confirmation and validates the URL before saving.

For a one-time exchange, generate a cryptographically random 32-byte token, encoded as exactly 43 base64url characters without padding. An invitation with `code` can optionally carry `proof`. Do not include bearer or headers in a code invitation.

```json
{"schema":"sendmyhealth/pair/v1","url":"https://health.example.org/v1/apple-health","code":"REPLACE_WITH_43_CHARACTER_BASE64URL_TOKEN"}
```

After explicit user confirmation the app POSTs to the same origin at the absolute path `/v1/sendmyhealth/pair` (not to the upload path), using `Authorization: Bearer <code>` and this JSON body:

```json
{"schema":"sendmyhealth/pair/v1","url":"https://health.example.org/v1/apple-health"}
```

Verify the code, bind it to the exact requested URL/origin, expire it, consume it atomically and assign per-sender credentials. Return HTTP 200 with `Content-Type: application/json` (body limit 1,500,000 bytes; app rejects redirects). The response must have the identical upload URL, schema and optionally bearer, headers and `pkcs12` (standard base64 of password-protected PKCS #12 identity, decoded size less than 1 MiB). Provide the password separately. Example:

```json
{"schema":"sendmyhealth/pair/v1","url":"https://health.example.org/v1/apple-health","bearer":"GENERATED_PER_SENDER_TOKEN"}
```

An optional signed invitation suggests health groups; it does not grant HealthKit access or authorise automatic sync. It requires an issuer public key already pinned in the app's PairingKeys.plist. The current repository contains an empty issuer map, so ordinary self-hosted receivers should use unsigned invitations.

If a custom build pins an issuer, `proof` is compact ES256 JWS with exactly the headers `alg: ES256`, `typ: smh-pair+jwt` and `kid`. Claims: `aud: nz.kapo.sendmyhealth`, exact `url`, `codeHash` (base64url SHA-256 of the textual code), integer `iat` and `exp` (Unix seconds; lifetime at most 300 seconds; iat between now−300 and now+30), and unique `groups` drawn from workouts, heart_rate, recovery, sensors, activity, weight, sleep, nutrition, basal_energy, composition, vitals, distances, mobility, effort, environment. The signature uses the 64-byte raw P-256 r||s representation. All three parts use unpadded base64url. See [SignedRequest.swift](../ios/App/SignedRequest.swift).

## 6. Optional Apple Health ZIP backup

This is a different operation from JSON sync, and is not required for a normal webhook receiver. The app sends the original Apple Health export ZIP to the same HTTPS upload URL, including data outside normal selections. It expects the receiver to keep one backup per authenticated sender. A receiver that does not implement this protocol should reject these requests explicitly instead of interpreting them as compressed JSON.

The maximum archive size is 1 GiB. The app checks for an original, unencrypted `apple_health_export/export.xml` member and computes the SHA-256 of the full file. It does not extract it.

All requests use POST, the destination credentials and:

```http
Content-Type: application/zip
X-Apple-Archive: <64 lowercase hex characters of SHA-256>
Content-Range: bytes */TOTAL
```

The first request has an empty body and asks for the current offset for that sender/hash/size. Return 202 or 204 with `Upload-Offset: 0` for a new backup, or the durable previously received byte count for a matching backup. If already complete, return the total size. Return 409 if a different backup is already associated with the sender.

The app then sends chunks of at most 8 MiB, sequentially, at the same endpoint:

```http
Content-Type: application/zip
X-Apple-Archive: <same SHA-256>
Content-Range: bytes 0-8388607/TOTAL
```

The body is raw ZIP bytes for that inclusive byte range. Validate offset, lengths, total and hash. Durably persist each chunk before acknowledgement; return 202 or 204 with `Upload-Offset: 8388608` (the next byte). All offsets except the final total must be multiples of 8 MiB. The last chunk can be shorter. For a repeated chunk, return its confirmed next offset if it matches stored content; do not append twice. Reject inconsistent bytes or an unexpected range. Verify the complete SHA-256 and size before returning the final offset; the app relies on the server to do this verification.

An interrupted upload resumes with the same file: the app hashes it again, asks for its offset and sends the remaining chunks. Do not expose partial backups as complete or ingest them automatically as JSON readings.

## References

[JSON schema and metrics](JSON.md) · [Delivery.swift](../ios/App/Delivery.swift) · [CompressionMode.swift](../ios/App/CompressionMode.swift) · [ClientTLS.swift](../ios/App/ClientTLS.swift) · [Provisioning.swift](../ios/App/Provisioning.swift) · [ArchiveUpload.swift](../ios/App/ArchiveUpload.swift)
