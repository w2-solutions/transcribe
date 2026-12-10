#!/usr/bin/env bash
# CloudKit schema from the command line, with Apple's cktool (ships with Xcode).
#
#   scripts/cloudkit-schema.sh pull-dev         Development schema -> cloudkit/schema.ckdb
#   scripts/cloudkit-schema.sh diff-dev         cloudkit/schema.ckdb vs Development
#   scripts/cloudkit-schema.sh diff-production  what a deploy would change (Production vs the file)
#   scripts/cloudkit-schema.sh validate         check cloudkit/schema.ckdb against Development
#   scripts/cloudkit-schema.sh import-dev       write cloudkit/schema.ckdb into Development (Liam only)
#   scripts/cloudkit-schema.sh console          print the CloudKit Console link for the deploy
#
# Needs a CloudKit management token saved once in the login keychain:
#   xcrun cktool save-token --type management
#
# This script never writes to Production: cktool cannot deploy, and a deploy to
# Production stays a click in the CloudKit Console, made by Liam (see
# .claude/rules/sync.md). import-dev only runs from an interactive terminal,
# because seeding Development is Liam's step too.
set -euo pipefail

TEAM_ID="53FBF5CS9U"
CONTAINER_ID="iCloud.ai.w2solutions.transcribe"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEMA_FILE="$ROOT/cloudkit/schema.ckdb"
CONSOLE_URL="https://icloud.developer.apple.com/dashboard/database/teams/$TEAM_ID/containers/$CONTAINER_ID/environments/DEVELOPMENT/types"

ck() { xcrun cktool "$@" --team-id "$TEAM_ID" --container-id "$CONTAINER_ID"; }

export_env() { # $1 = development|production, $2 = output file
  ck export-schema --environment "$1" --output-file "$2" >/dev/null
}

need_file() {
  [[ -f "$SCHEMA_FILE" ]] || { echo "No $SCHEMA_FILE yet: run '$0 pull-dev' first." >&2; exit 1; }
}

diff_against() { # $1 = environment
  need_file
  local tmp; tmp="$(mktemp -t "ck-$1").ckdb"
  export_env "$1" "$tmp"
  echo "--- $1 (live)"
  echo "+++ cloudkit/schema.ckdb"
  if diff -u "$tmp" "$SCHEMA_FILE" | tail -n +3; then
    echo "(no differences)"
  fi
  rm -f "$tmp"
}

case "${1:-}" in
  pull-dev)
    mkdir -p "$(dirname "$SCHEMA_FILE")"
    export_env development "$SCHEMA_FILE"
    echo "Wrote $SCHEMA_FILE from Development."
    ;;
  diff-dev)        diff_against development ;;
  diff-production) diff_against production ;;
  validate)
    need_file
    ck validate-schema --environment development --file "$SCHEMA_FILE"
    ;;
  import-dev)
    need_file
    if [[ ! -t 0 || -n "${CI:-}" ]]; then
      echo "import-dev changes the Development schema and runs only from Liam's own terminal." >&2
      exit 1
    fi
    diff_against development
    read -r -p "Import this into Development? Type 'development' to go on: " answer
    [[ "$answer" == "development" ]] || { echo "Cancelled."; exit 1; }
    ck import-schema --environment development --validate --file "$SCHEMA_FILE"
    echo "Imported. Deploy to Production, if wanted, in the CloudKit Console:"
    echo "  $CONSOLE_URL"
    ;;
  console) echo "$CONSOLE_URL" ;;
  *)
    sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
