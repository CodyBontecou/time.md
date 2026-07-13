# ScrollCost Cloudflare Worker

Worker + D1 backend for anonymous device sync.

## Routes

- `GET /health`
- `POST /v1/sync-tokens` → `{ userId, syncToken }`
- `POST /v1/usage/daily` with `Authorization: Bearer <syncToken>`
- `GET /v1/usage/daily?date=YYYY-MM-DD` with `Authorization: Bearer <syncToken>`

## Deploy

```bash
npm run cf:d1:create
# Copy the returned UUID into cloudflare/wrangler.toml database_id
npm run cf:d1:migrate:remote
npm run cf:deploy
```

For local development:

```bash
npm run cf:d1:migrate:local
npm run cf:dev
```
