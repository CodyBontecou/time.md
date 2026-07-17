# Optional encrypted iCloud sync

time.md is local-first. iCloud Sync is an optional layer for people who want the direct-distributed Mac app and the iOS companion to exchange daily usage snapshots without a time.md-hosted backend. Android sync is deferred beyond the MVP.

## Distribution model

- The macOS app can remain direct-distributed, Developer ID signed, and notarized.
- The iOS app can ship through the App Store/TestFlight.
- Both apps use the shared private CloudKit container `iCloud.com.bontecou.time.md`.
- A Mac App Store build is not required for CloudKit, but Developer ID builds need a Developer ID provisioning profile with the CloudKit capability.

## Privacy model

- Sync is off by default.
- Records are written to the user's private CloudKit database.
- Coarse routing metadata is stored as normal CloudKit fields: `localDay`, `sourceDeviceId`, `sourcePlatform`, `generatedAt`, `entryCount`, `totalSeconds`.
- Detailed app/session/domain payloads are encoded as JSON and written to `CKRecord.encryptedValues["payloadJSON"]`.
- No time.md server receives sync payloads.
- For the strongest end-to-end iCloud protection, users should enable Advanced Data Protection for iCloud.

## CloudKit schema

Custom zone:

```text
TimeMdSync
```

Record type:

```text
TimeMdDailyUsageSnapshot
```

Record name shape:

```text
daily_<YYYY-MM-DD>_<sourceDeviceId>
```

Encrypted payload schema:

```json
{
  "schema": "tech.isolated.timemd.cloudkit.daily-usage.v1",
  "schemaVersion": 1,
  "app": "time.md",
  "generatedAt": "2026-07-09T12:00:00Z",
  "localDay": "2026-07-09",
  "sourceDeviceId": "macos-...",
  "sourcePlatform": "macOS",
  "sourceAppVersion": "3.0.7",
  "entries": [
    {
      "id": "macos-row-123",
      "sourceDeviceId": "macos-...",
      "sourcePlatform": "macOS",
      "streamType": "app_usage",
      "appName": "com.apple.Safari",
      "startTime": "2026-07-09T09:15:00Z",
      "durationSeconds": 1200,
      "url": null,
      "title": null,
      "metadataHash": "direct_observation"
    }
  ]
}
```

## macOS implementation

Files:

- `time.md/Sync/TimeMdCloudSyncModels.swift`
- `time.md/Sync/TimeMdCloudKitSyncService.swift`
- `time.md/Sync/TimeMdCloudSyncSnapshotBuilder.swift`
- `time.md/Sync/TimeMdCloudSyncSnapshotImporter.swift`
- `time.md/Sync/TimeMdCloudSyncScheduler.swift`
- `time.md/Sync/TimeMdCloudSyncSettingsSection.swift`

Behavior:

- Settings → Device Sync → Encrypted iCloud Sync controls the opt-in toggle.
- The scheduler pushes today's snapshot after launch and after recorded sessions while the app is running.
- Import Today fetches today's remote snapshots and writes provenance (`sync_transport`, source platform/device/day, and source entry ID) into `screentime.db` while preserving the `cloudkit:` diagnostic prefix.
- Each imported device-day is a complete replacement, so recalculated or empty snapshots remove stale rows.
- The local snapshot builder excludes every imported transport so devices do not echo CloudKit or cross-platform rows.

## iOS implementation

The mobile companion adds CloudKit bridge methods to the existing Expo native module:

- `getICloudAccountStatus`
- `pushCloudKitDailySnapshot`
- `fetchCloudKitDailySnapshots`

The React Native app exposes these through `mobile/src/services/iCloudSync/` and the in-app iCloud Sync card. Both platform implementations now live in this repository, so schema changes must update the Swift models under `time.md/Sync/` and the mobile bridge/service together.

## Apple setup checklist

1. Create/enable the iCloud container `iCloud.com.bontecou.time.md`.
2. Add the container to both the macOS App ID and the iOS App ID.
3. Enable iCloud + CloudKit for both App IDs.
4. Regenerate provisioning profiles.
5. For direct distribution, sign the Mac app with a Developer ID provisioning profile that includes CloudKit.
6. Promote the CloudKit schema before shipping production builds that rely on it.

## App Store note

CloudKit works outside the Mac App Store. The harder App Store question remains data acquisition: direct browser database reads and private Screen Time database reads are still direct-distribution-only behaviors. A future Mac App Store build should use official APIs plus browser extensions instead of the current full-fidelity local database strategy.
