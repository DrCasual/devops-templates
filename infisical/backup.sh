#!/usr/bin/env bash
# Nightly backup of the Infisical database into backups/ next to this script; keeps the newest 14.
# The dump is encrypted with ENCRYPTION_KEY: without that key (keep it in your password manager) it is useless.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")"
mkdir -p backups
file="backups/infisical-$(date +%F-%H%M%S).sql.gz"
# Write to a temporary name first, so a failed dump never looks like a backup.
trap 'rm -f "$file.part"' EXIT
docker compose exec -T db pg_dump -U infisical infisical | gzip > "$file.part"
mv "$file.part" "$file"
# shellcheck disable=SC2012
ls -1t backups/infisical-*.sql.gz | tail -n +15 | while read -r old; do rm -f -- "$old"; done
echo "Backup written: $file"
