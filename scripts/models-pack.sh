#!/bin/bash
# The iPhone's speech models as an Apple-hosted Background Assets pack (a prototype on 2026-11-30, adopted for every
# shipped iPhone build on 2026-12-02), so an app update
# through TestFlight or the App Store does not download their 671 MB again. See .claude/rules/iphone-models-pack.md.
#
#   ./scripts/models-pack.sh id               print the pack's id for the models in scripts/models.lock
#   ./scripts/models-pack.sh build [OUT_DIR]  package BundledModels/ into OUT_DIR/<id>.aar (default dist/)
#   ./scripts/models-pack.sh upload AAR       upload a pack to App Store Connect (only when Liam asks for that run:
#                                             internal testers get it at once)
#   ./scripts/models-pack.sh check-live       fail unless the id of scripts/models.lock is the one recorded as live
#                                             in scripts/models-pack.live (scripts/testflight.sh runs it)
#
# The id is "SpeechModels-" plus the first 8 hex characters of a sha256 over every model file's path and sha256 in
# the lock, so it changes exactly when a model file changes, and a build can only ever load the files it was built
# against (the app names its pack in Info.plist, TranscribeModelsPack). The pack holds one folder named like the
# id, with the three model folders inside, as in BundledModels/.
#
# Download policy: "essential" on the first installation only. The system then downloads the pack as part of
# installing the app and never again for an update; the app itself fetches it when it is missing
# (AssetPackModelsFetcher: an update from a build that had the models inside, new models, a failed download).
#
# upload signs in with the App Store Connect API key, read by Apple's tool only (as scripts/testflight.sh):
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH   as in scripts/testflight.sh
# Runs on macOS /bin/bash 3.2 with Xcode 27 (xcrun ba-package, xcrun altool).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOCK="$ROOT/scripts/models.lock"
APP_APPLE_ID=6838568557   # "W2 Transcribe" in App Store Connect

pack_id() {
  [ -f "$LOCK" ] || { echo "error: no $LOCK" >&2; exit 2; }
  # Model rows only (tab-separated: local_path repo revision remote_path size sha256), by path.
  local digest
  digest="$(awk -F'\t' '!/^[#@]/ && NF >= 6 { print $1 "\t" $6 }' "$LOCK" | LC_ALL=C sort | shasum -a 256 | cut -c1-8)"
  [ -n "$digest" ] || { echo "error: no model rows in $LOCK" >&2; exit 2; }
  echo "SpeechModels-$digest"
}

build() {
  local out="${1:-$ROOT/dist}" id aar
  id="$(pack_id)"
  # The same strict check a Release build runs: every file in the lock, by size and sha256, and nothing else.
  CONFIGURATION=Release TRANSCRIBE_MODELS=bundle "$ROOT/scripts/check-models.sh" \
    || { echo "error: BundledModels does not match scripts/models.lock; run make models" >&2; exit 1; }
  mkdir -p "$out"
  out="$(cd "$out" && pwd)"
  aar="$out/$id.aar"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/models-pack.XXXXXX")"   # global: the exit trap runs after this function
  trap 'rm -rf "$WORK"' EXIT
  local work="$WORK"
  mkdir -p "$work/$id"
  # Copy-on-write clones of the three model folders: no README, no .DS_Store.
  local folder
  for folder in "$ROOT"/BundledModels/*/; do
    cp -c -R "${folder%/}" "$work/$id/"
  done
  find "$work/$id" -name .DS_Store -delete
  cat >"$work/Manifest.json" <<EOF
{
  "assetPackID": "$id",
  "downloadPolicy": {
    "essential": {
      "installationEventTypes": ["firstInstallation"]
    }
  },
  "fileSelectors": [
    { "directory": "$id" }
  ],
  "platforms": ["iOS"]
}
EOF
  rm -f "$aar"
  (cd "$work" && xcrun ba-package Manifest.json -o "$aar")
  [ -s "$aar" ] || { echo "error: ba-package wrote no archive" >&2; exit 1; }
  echo "$aar"
  echo "pack $id: $(( $(stat -f %z "$aar") / 1000000 )) MB (sha256 $(shasum -a 256 "$aar" | cut -c1-16)…)" >&2
}

upload() {
  local aar="${1:-}"
  [ -f "$aar" ] || { echo "usage: $0 upload PATH.aar" >&2; exit 2; }
  local key_id="${ASC_KEY_ID:-93Y2L9PKNY}"
  local issuer="${ASC_ISSUER_ID:-b275da4d-ed99-4de7-a5ae-8a8d8254e803}"
  local key_path="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$key_id.p8}"
  [ -f "$key_path" ] || { echo "error: no API key file at $key_path" >&2; exit 2; }
  xcrun altool --upload-asset-pack "$aar" --apple-id "$APP_APPLE_ID" \
    --api-key "$key_id" --api-issuer "$issuer" --p8-file-path "$key_path" --wait
}

# A build that names a pack Apple does not serve cannot transcribe. Nothing here can ask Apple, so the id of the pack
# that a person uploaded and saw ready is recorded in scripts/models-pack.live, and a pack build is refused while the
# lock's id is another one (a model file changed and its pack is not up yet).
check_live() {
  local live_file="${MODELS_PACK_LIVE:-$ROOT/scripts/models-pack.live}" id live
  id="$(pack_id)"
  [ -f "$live_file" ] || { echo "error: no $live_file" >&2; exit 2; }
  live="$(awk '!/^#/ && NF { print $1; exit }' "$live_file")"
  if [ "$id" != "$live" ]; then
    echo "error: the models in scripts/models.lock make pack $id, but the pack recorded as live is ${live:-none}." >&2
    echo "       Build and upload the new pack (models-pack.sh build, then upload, when Liam asks for that run), wait" >&2
    echo "       until App Store Connect shows it ready, then put its id in scripts/models-pack.live." >&2
    exit 1
  fi
  echo "pack $id is the one recorded as live"
}

case "${1:-}" in
  id) pack_id ;;
  check-live) check_live ;;
  build) shift; build "$@" ;;
  upload) shift; upload "$@" ;;
  *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
