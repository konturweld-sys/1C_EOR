# EOR JCS Service — Implementation Contract

Status: implementation baseline verified by the current automated test suite; production acceptance remains pending.

## Purpose
A local HTTP service validates JSON, canonicalizes it according to RFC 8785, and returns SHA-256 of the canonical UTF-8 bytes. It does not own EOR business transactions, idempotency storage, or SQL/1C state.

## HTTP
- Bind only to http://127.0.0.1:5085.
- POST /jcs-hash; GET /health.
- Maximum request body: 5,242,880 bytes.
- Media type application/json; optional sole parameter charset=utf-8.
- UTF-8 BOM is accepted and stripped.
- X-Correlation-Id values must match ^[a-zA-Z0-9_-]{1,64}$; missing values are generated.
- Application-generated responses include X-Jcs-Version and X-Correlation-Id.

## Error policy
- 400: empty payload, invalid correlation ID, invalid Unicode, duplicate property, invalid JSON/JCS input.
- 413: body exceeds 5 MiB.
- 415: unsupported content type.
- 500: unexpected internal failure, sanitized.
- 503: required diagnostics unhealthy or service unavailable.
- Kestrel may reject malformed, oversized, or slow transport requests before application middleware. Such transport-level failures are not guaranteed to use the application JSON error envelope or version headers.

## Canonicalization
- Corvus.Text.Json 5.8.14.
- Duplicate property names are detected after JSON string decoding, using ordinal comparison.
- Invalid UTF-8 and unpaired UTF-16 surrogates are rejected.
- SHA-256 is lowercase hexadecimal.
- Payload and canonical output are never logged.

## Security and diagnostics
- JSONL audit fields: timestamp, level, correlation ID, endpoint, payload byte count, HTTP status, error code, duration.
- Retention 14 days; nominal file limit 50 MiB.
- Loopback binding only.
- Deployment identity NT SERVICE\EOR.JcsService.
- Program directory read/execute; log directory Modify.

## Verification completed
- Developer workstation: Release build succeeded; automated test suite passed 51/51, with 0 failures and 0 skipped tests.
- Numeric canonicalization tests include all 24 valid RFC 8785 Appendix B samples.
- Automated coverage includes Unicode property ordering and string escaping, invalid UTF-8, duplicate keys (including escaped-equivalent names), unpaired surrogates, invalid JSON numbers, comments, and trailing commas.
- JSON depth boundary: 64 nested levels accepted; 65 rejected.
- Application-level 5 MiB request limit verified for requests with Content-Length and streamed requests without Content-Length.

## Remaining before production acceptance
- Verify slow-body and transport-level behavior against real Kestrel during deployment; TestServer tests do not replace this check.
- Windows Service installation, restart, permissions, and SCM recovery tests.
- 1C outage integration: service unavailable must not create an idempotency row.
- These results establish the implemented test coverage; they are not a claim of exhaustive RFC 8785 conformance.
