# Deferred end-to-end encrypted Mac ↔ Android sync

> **Status:** Future design work. Android pairing, automatic sync, and the relay are not shipped or exposed in the macOS/Web/iOS MVP. The implementation and protocol tests remain in source so development can resume later.

This design lets the primary time.md macOS app and a future Android companion exchange current-day usage without requiring a time.md account or exposing readable activity to the relay.

## Privacy and threat model

Snapshots are encrypted on the source device with AES-256-GCM. The 256-bit space key is created on the Mac, stored in the macOS Keychain, and transferred to Android only inside the local QR pairing bundle. Android stores it with Expo SecureStore. The key is never sent to the Worker.

The relay can observe:

- anonymous space and device identifiers;
- source platform and local calendar day;
- ciphertext size and request timestamps;
- device connection and revocation state.

The relay cannot read app identifiers, names, domains, titles, timestamps inside a snapshot, or durations. A compromised relay can delete or withhold snapshots, but changing encrypted content, device identity, platform, or day causes AES-GCM authentication to fail. This protocol does not hide network metadata or provide key recovery.

## Pairing

1. The Mac creates an anonymous space and receives a random device credential. D1 stores only its SHA-256 hash.
2. The Mac requests a one-use pairing token that expires after ten minutes.
3. The Mac renders a `timemd://sync-pair` QR containing the relay URL, space ID, one-use token, key version, and 256-bit encryption key.
4. Android scans the QR and consumes the token to receive its own device credential.
5. A space has one active Mac owner and one active Android identity. Pairing Android again revokes the stale Android credential and deletes its old relay envelopes, preventing a reinstall from syncing with its former identity.
6. The pairing token and credential are independently random. The relay never receives the encryption key from the QR payload.

Treat the QR as a password while it is visible. There is no recovery if every paired device loses the encryption key; reset the space and pair again.

## Snapshot and envelope

The encrypted plaintext remains the transport-neutral daily snapshot currently shared with CloudKit:

```text
tech.isolated.timemd.cloudkit.daily-usage.v1
```

The relay receives this envelope:

```json
{
  "schema": "tech.isolated.timemd.encrypted-daily-snapshot.v1",
  "version": 1,
  "algorithm": "A256GCM",
  "keyVersion": 1,
  "localDay": "2026-07-14",
  "sourceDeviceId": "android-...",
  "sourcePlatform": "android",
  "nonce": "<12-byte base64url nonce>",
  "ciphertext": "<base64url ciphertext plus 16-byte tag>"
}
```

A fresh random nonce is generated for every upload. Authenticated additional data is UTF-8 text joined by newline in this exact order:

```text
tech.isolated.timemd.encrypted-daily-snapshot.v1
1
<spaceId>
<sourceDeviceId>
<sourcePlatform>
<localDay>
<keyVersion>
A256GCM
```

After decryption, clients verify that the payload's device, normalized platform, and local day match the authenticated envelope.

## Relay API

The standalone Worker is under `sync-worker/` and uses the `SYNC_DB` D1 binding.

- `POST /v1/spaces`
- `POST /v1/pairing-tokens`
- `POST /v1/devices`
- `GET /v1/devices`
- `DELETE /v1/devices/:deviceId`
- `PUT /v1/snapshots/:localDay`
- `GET /v1/snapshots/:localDay`
- `DELETE /v1/spaces/current`

Authenticated requests use a bearer device credential plus `X-TimeMD-Space-ID` and `X-TimeMD-Device-ID`. D1 stores only credential and token hashes. Each `(space, device, day)` upload is a complete deterministic replacement. Reads exclude the requesting device, and clients exclude imported rows when constructing their own snapshots to prevent sync echoes. Disconnecting Android first revokes its relay credential and deletes its envelopes; the Mac owner can also revoke Android from Settings.

The Worker rate-limits anonymous space creation and pairing-code issuance, caps retained device identities, accepts snapshot days only within the current 400-day retention window, limits envelopes to 512 KiB, and caps each space at 50 MiB of ciphertext. Expired pairing tokens, snapshots older than 400 days, and spaces inactive for that period are removed by scheduled cleanup. Deleting a space cascades to all devices, pairing tokens, and encrypted snapshots.

## Local development

```bash
npm ci --prefix sync-worker
npm run sync-worker:check
npm run sync-worker:migrate:local
npm run sync-worker:dev
```

No production relay is deployed for the MVP. The retained `timemd-sync` D1 database is not publicly reachable without a Worker. Before resuming development, deploy a Worker, verify its D1 and `SYNC_RATE_LIMITER` bindings, and explicitly configure a client endpoint. Debug builds permit localhost and private-LAN HTTP endpoints for physical-device development.

## Client implementation

macOS:

- `time.md/Sync/TimeMdCrossPlatformSyncService.swift`
- `time.md/Sync/TimeMdCrossPlatformCrypto.swift`
- `time.md/Sync/TimeMdCrossPlatformSyncClient.swift`
- `time.md/Sync/TimeMdCrossPlatformSyncSettingsSection.swift`

Android/mobile:

- `mobile/src/services/crossPlatformSync/`
- `mobile/src/services/dailySnapshots/`
- `mobile/src/components/CrossPlatformSyncCard.tsx`
- native AES-GCM functions in `ScrollCostScreenTimeModule.kt`

The first release syncs the current day while the apps are running. Android background WorkManager sync and historical backfill are intentionally deferred.
