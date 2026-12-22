# Wasla macOS F1

Requires macOS 15 and Swift 6. No external dependencies.

```
swift build
swift test
bash scripts/build-app.sh
.build/debug/wasla-devserver --state-dir /tmp/wasla-interop
```

The app bundle is built at `build/Wasla.app`. Launch it from a stable location before enabling Launch at login. The headless server emits one initial URI and subsequent connection transitions on stdout; protocol and TLS errors do not appear on stdout.

All server state is confined to a serial DispatchQueue. TLS requires a client certificate but deliberately defers fingerprint authorization to hello, as specified by protocol v1. Unauthenticated connections are limited to eight, have a ten-second deadline, and cannot send session messages. Frame bodies are read only after checking the four-byte size. Authenticated connections expire after 25 seconds without a message. The phone initiates reconnects and heartbeat pings.

Identity is generated once using the system openssl (RSA 2048), then imported with SecPKCS12Import and kSecImportToMemoryOnly. The PKCS#12 passphrase is a format compatibility value, not a security boundary; directory and file permissions protect the identity. Invalid persisted state fails startup rather than silently replacing identity or trust. The default state directory is ~/Library/Application Support/Wasla.

The real TLS test is mandatory and is not skipped when local listening is unavailable. It requires permission to create local sockets and use macOS Security. The fixture tests read ../protocol/fixtures/messages.json directly without duplicating the normative data.

Manual verification still required: scan QR from Android, reconnect across actual sleep/wake and Wi-Fi changes, verify Bonjour from Android, inspect menu-bar rendering, and exercise Launch at login in the assembled app.
