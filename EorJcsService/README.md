# EOR JCS Service

Standalone .NET 10 Windows Service for RFC 8785 JSON Canonicalization and SHA-256 hashing.

## Contract

- Loopback only: http://127.0.0.1:5085.
- POST /jcs-hash accepts UTF-8 application/json, optional charset=utf-8, maximum 5 MiB.
- GET /health runs an in-memory canonicalization/hash self-check.
- No request payloads, canonical JSON, or idempotency data are persisted.
- Audit records exclude request bodies and parser exception details.
- Corvus.Text.Json 5.8.14 is the canonicalization implementation.
- Duplicate property names and malformed UTF-16 strings are rejected.

## Build

Run from this directory with .NET SDK 10:

    dotnet restore
    dotnet build -c Release
    dotnet test .\tests\EorJcsService.Tests.csproj -c Release

RestorePackagesWithLockFile is enabled. The first NuGet restore must generate packages.lock.json; review and commit that generated file, then use dotnet restore --locked-mode for release builds. Do not fabricate lock-file hashes.

## Deployment

Publish for win-x64, install under C:\Program Files\EOR\JcsService, and run as NT SERVICE\EOR.JcsService. Grant the service account read/execute on the program directory and Modify only on the log directory. See deployment/Install-EorJcsService.ps1.

## Release gate

This is an initial source baseline, not a production-approved release. It must pass restore/build/tests on Windows and the complete RFC 8785 Appendix B vector suite. WebApplicationFactory tests do not replace real-Kestrel slow-body/request-size tests or Windows SCM recovery tests.
