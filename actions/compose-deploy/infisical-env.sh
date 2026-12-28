#!/usr/bin/env bash
# Fetch one environment of one Infisical project and write it as an .env file.
#
#   infisical-env.sh OUTPUT_FILE
#
# Settings come from the environment:
#   INFISICAL_PROJECT_ID    project to read (required)
#   INFISICAL_ENVIRONMENT   environment slug in that project, e.g. staging or prod (required)
#   INFISICAL_CREDENTIALS   file on the server with INFISICAL_DOMAIN, INFISICAL_UNIVERSAL_AUTH_CLIENT_ID and
#                           INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET (default: /opt/actions-runner/infisical.env)
#
# Exit status: 0 written, 75 Infisical can't be reached (the caller may go on with the .env it has), 1 anything else.
# Never prints a value, only names.
set -euo pipefail

out="${1:?usage: infisical-env.sh OUTPUT_FILE}"
: "${INFISICAL_PROJECT_ID:?INFISICAL_PROJECT_ID is required}"
: "${INFISICAL_ENVIRONMENT:?INFISICAL_ENVIRONMENT is required}"
credentials="${INFISICAL_CREDENTIALS:-/opt/actions-runner/infisical.env}"
cli_image=infisical/cli:0.46.4

fail() { printf '::error::%s\n' "$*"; exit 1; }

[ -r "$credentials" ] || fail "$credentials is missing or not readable for $(id -un). See docs/secrets.md in devops-templates."
set -a
# shellcheck source=/dev/null
. "$credentials"
set +a
: "${INFISICAL_DOMAIN:?missing in $credentials}"
: "${INFISICAL_UNIVERSAL_AUTH_CLIENT_ID:?missing in $credentials}"
: "${INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET:?missing in $credentials}"

if ! curl -fsS --max-time 10 --retry 3 --retry-delay 2 --retry-all-errors -o /dev/null "$INFISICAL_DOMAIN/api/status"; then
  echo "Infisical does not answer on $INFISICAL_DOMAIN."
  exit 75
fi

# Names only after -e: the values stay out of the process list.
cli() {
  docker run --rm --network host -e INFISICAL_DOMAIN -e INFISICAL_TOKEN \
    -e INFISICAL_UNIVERSAL_AUTH_CLIENT_ID -e INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET \
    "$cli_image" "$@" --silent --telemetry=false
}

docker image inspect "$cli_image" >/dev/null 2>&1 || docker pull -q "$cli_image" >/dev/null \
  || fail "Could not download $cli_image."
INFISICAL_TOKEN="$(cli login --method=universal-auth --plain)" || fail "Infisical refused the login in $credentials."
export INFISICAL_TOKEN

umask 077
trap 'rm -f "$out.part"' EXIT
# --expand=false: a value with a $ in it arrives exactly as typed.
cli export --projectId="$INFISICAL_PROJECT_ID" --env="$INFISICAL_ENVIRONMENT" --format=dotenv --expand=false > "$out.part" \
  || fail "Could not read environment '$INFISICAL_ENVIRONMENT' of Infisical project $INFISICAL_PROJECT_ID. Does the identity have access to it?"

# The export is KEY='value' without escaping. A quote, a line break or a backslash at the end of a value would
# change what the app reads, so refuse those here instead of deploying a mangled value.
count=0
last=""
while IFS= read -r line || [ -n "$line" ]; do
  [ -n "$line" ] || continue
  if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=\'([^\']*)\'$ ]] && [[ "${BASH_REMATCH[2]}" != *\\ ]]; then
    last="${BASH_REMATCH[1]}"
    count=$((count + 1))
  else
    name="${line%%=*}"
    [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || name="the secret after ${last:-the start}"
    fail "Can't use the value or name of $name: single quotes, line breaks and a backslash at the end are not supported."
  fi
done < "$out.part"
[ "$count" -gt 0 ] || fail "Environment '$INFISICAL_ENVIRONMENT' of Infisical project $INFISICAL_PROJECT_ID is empty."

mv "$out.part" "$out"
echo "Read $count values from Infisical ($INFISICAL_ENVIRONMENT)."
