#!/bin/bash
# Starts the seeded Juice Shop on 127.0.0.1:3100 (JUICE_PORT, JUICE_CONTAINER to
# change). The image is upstream's; the planted defects are two of its own
# frontend files, patched (seed/en.jq, seed/styles.css) and mounted over it, so
# nothing is rebuilt. Stop it with: docker rm -f pl-juice-seeded
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
port="${JUICE_PORT:-3100}"
name="${JUICE_CONTAINER:-pl-juice-seeded}"
image="${JUICE_IMAGE:-bkimminich/juice-shop:latest}"
dist=/juice-shop/frontend/dist/frontend
build="$here/runs/seed-build"   # git-ignored
mkdir -p "$build"
[ "${JUICE_PULL:-0}" = 1 ] && docker pull -q "$image" >/dev/null   # JUICE_PULL=1 refreshes the image
tmp="$(docker create "$image")"
trap 'docker rm "$tmp" >/dev/null 2>&1 || true' EXIT
docker cp "$tmp:$dist/assets/i18n/en.json" "$build/en.orig.json"
docker cp "$tmp:$dist/styles.css" "$build/styles.css"
jq -f "$here/seed/en.jq" "$build/en.orig.json" >"$build/en.json"
cat "$here/seed/styles.css" >>"$build/styles.css"
docker rm -f "$name" >/dev/null 2>&1 || true
docker run -d --name "$name" -p "127.0.0.1:$port:3000" -e NODE_ENV=persona \
  -v "$here/seed/persona.yml:/juice-shop/config/persona.yml:ro" \
  -v "$build/en.json:$dist/assets/i18n/en.json:ro" \
  -v "$build/styles.css:$dist/styles.css:ro" \
  "$image" >/dev/null
for _ in $(seq 1 60); do
  if curl -sf "http://127.0.0.1:$port/api/Products" >/dev/null; then
    echo "Juice Shop (seeded) on http://127.0.0.1:$port/"
    exit 0
  fi
  sleep 1
done
echo "the shop did not answer within 60 s: docker logs $name" >&2
exit 1
