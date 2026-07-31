#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

wrangler pages deploy "$REPO_ROOT/site" --project-name time-md

if command -v indexnow >/dev/null 2>&1; then
  indexnow submit-sitemap timemd.app --recent-days 7 --confirm
else
  printf '%s\n' 'warning: indexnow CLI not found; production deployed without URL notification' >&2
fi
