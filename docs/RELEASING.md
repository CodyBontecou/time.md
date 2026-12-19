# Releasing time.md (Sparkle / Developer ID)

## Checks and where they run

| Check | Command | Where | Needs credentials |
| --- | --- | --- | --- |
| Appcast is valid XML, has required Sparkle fields, URLs match versions, builds unique/descending, `site/appcast.xml` identical | `make preflight-appcast` | Public CI (`Appcast Preflight` job in `ci.yml`) and locally | No |
| Notarytool credentials work | `make preflight-notary` | Local Mac (or CI with secrets) | Yes |
| Release ZIP: Developer ID signature, hardened runtime, stapled ticket, Gatekeeper, bundle version, ZIP size equals appcast `length` | `make preflight-artifact` | macOS only | Keychain with Developer ID cert |
| All of the above, and the newest appcast item must equal the project version/build | `make release-preflight` | Local Mac, before publishing | Yes |

All commands wrap `scripts/release-preflight.sh` and exit non-zero with an
actionable message on failure.

## Prerequisites

- Developer ID Application certificate for team `67KC823C9A` in the login keychain.
- Notarization credentials, either:
  - a keychain profile (default name `notarytool-profile`, override with `NOTARY_PROFILE`):
    `xcrun notarytool store-credentials notarytool-profile --apple-id <id> --team-id 67KC823C9A --password <app-specific-password>`
  - or, in CI, the secrets `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_SPECIFIC_PASSWORD` exported as environment variables (these take precedence over the profile). Signing and notarization are not run in public PR CI.
- Sparkle tools (fetched by `make build-mac`) and the Sparkle EdDSA private key in the keychain for `make sign-update`.

## Steps

1. Bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` (`make bump-build`).
2. `make release-mac` (archive, export, notarize, staple, ZIP).
3. `make sign-update`, then `make appcast-template` and add the item to `appcast.xml` (newest first) with the signature and ZIP byte size.
4. `cp appcast.xml site/appcast.xml`.
5. `make release-preflight` and fix anything it reports.
6. Create the GitHub release with the ZIP and deploy timemd.app.
