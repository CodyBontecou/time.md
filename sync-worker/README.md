# time.md sync worker

> **Status:** Deferred prototype. The production Worker is undeployed and no MVP client exposes this transport.

An accountless, ciphertext-only Cloudflare Worker and D1 relay for encrypted daily snapshots. It stores device and routing metadata plus opaque encrypted envelopes; it never receives snapshot keys or persists plaintext usage data.

## Local development

```sh
npm install
npm test
npm run typecheck
npx wrangler d1 migrations apply timemd-sync --local
npm run dev
```

Before a future deployment, select an appropriate D1 database in `wrangler.toml`. Keep the `SYNC_RATE_LIMITER` binding enabled in every production environment (choose an unused account-level `namespace_id` if `1001` is already taken); space creation fails closed when the binding is absent. Apply the D1 migration before routing client traffic.

Clients must retain the device credential returned at space creation or pairing. Only SHA-256 hashes of credentials and pairing tokens are persisted. Pairing tokens expire after ten minutes and are single-use. Each space permits one active Mac owner and one active Android identity. Pairing Android again revokes the stale Android credential and removes its old envelopes; clients can also revoke Android explicitly.

The relay accepts only dates in its 400-day retention window, limits each envelope to 512 KiB and each space to 50 MiB of ciphertext, caps retained device identities, rate-limits space creation and pairing-code issuance, and deletes inactive spaces/tombstones. These application controls complement Cloudflare account-level Worker/D1 limits and abuse monitoring.
