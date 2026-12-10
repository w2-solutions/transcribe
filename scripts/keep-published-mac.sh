#!/bin/bash
# Keeps the last few published Mac releases on the runner, as the bases of later releases' delta updates. The bucket
# holds only the latest DMG, and a delta from an older version needs that version's exact DMG (a release cannot be
# rebuilt byte for byte), so mac-release.yml keeps every DMG it publishes here, and fetch-published-mac.sh --older
# hands the kept ones to ci-mac-delta.sh.
#
#   keep-published-mac.sh <cache-dir> <dmg> <latest.json>
#
# Copies the DMG to <cache-dir>/Transcribe-<version>.dmg and latest.json to <cache-dir>/Transcribe-<version>.json
# (APFS clones, so a copy from dist/ costs no space until dist/ is deleted), after checking the DMG has latest.json's
# size and sha256. Then deletes every release but the KEEP highest builds, and any DMG without its json or json
# without its DMG. Nothing kept is trusted later: fetch-published-mac.sh checks each DMG's size, sha256 and EdDSA
# signature against project.yml's key before a delta is made from it.
# Environment: KEEP (default 5: the published release and the four before it, one delta from each).
# Exit: 0 kept; 1 failed (the cache may still hold the earlier releases); 2 usage.
# Runs on macOS /bin/bash 3.2; needs jq and shasum.
set -euo pipefail

SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
KEEP="${KEEP:-5}"

usage() {
  sed -n '2,16s/^# \{0,1\}//p' "$SELF" >&2
  exit 2
}
fail() {
  echo "error: $*" >&2
  exit 1
}
[ $# -eq 3 ] || usage
CACHE="$1"
DMG="$2"
JSON="$3"
printf '%s\n' "$KEEP" | grep -Eq '^[1-9][0-9]?$' || usage

# release_ok FILE: the latest.json fields a kept release needs (sign-mac-release.sh writes more).
release_ok() {
  jq -e '
    (.schema == 1)
    and (.version | type == "string" and test("^[0-9]{1,4}\\.[0-9]{1,4}\\.[0-9]{1,4}$"))
    and (.file == "Transcribe-" + .version + ".dmg")
    and (.build | type == "number" and . > 0 and . == floor)
    and (.bytes | type == "number" and . > 0 and . == floor)
    and (.sha256 | type == "string" and test("^[0-9a-f]{64}$"))
    and (.edSignature | type == "string" and test("^[A-Za-z0-9+/]{86}==$"))
  ' "$1" >/dev/null 2>&1
}

[ -f "$DMG" ] || fail "no such DMG: $DMG"
release_ok "$JSON" || fail "$JSON is not a valid latest.json"
VERSION="$(jq -r .version "$JSON")"
[ "$(stat -f %z "$DMG")" = "$(jq -r .bytes "$JSON")" ] || fail "$DMG is not the size in $JSON"
[ "$(shasum -a 256 "$DMG" | cut -d ' ' -f 1)" = "$(jq -r .sha256 "$JSON")" ] || fail "$DMG does not have the sha256 in $JSON"

mkdir -p "$CACHE"
BASE="$CACHE/Transcribe-$VERSION"
# The DMG first and the json last, each renamed into place: a json is only ever beside its whole DMG.
rm -f "$BASE.json"
cp -c "$DMG" "$BASE.dmg.partial" 2>/dev/null || cp "$DMG" "$BASE.dmg.partial" || fail "could not copy $DMG"
mv -f "$BASE.dmg.partial" "$BASE.dmg"
cp "$JSON" "$BASE.json.partial" || fail "could not copy $JSON"
mv -f "$BASE.json.partial" "$BASE.json"
echo "==> Kept $VERSION in $CACHE"

# Prune: the KEEP highest builds stay; everything else goes.
LIST="$(mktemp "${TMPDIR:-/tmp}/keep-published.XXXXXX")"
trap 'rm -f "$LIST"' EXIT
for j in "$CACHE"/Transcribe-*.json; do
  [ -f "$j" ] || continue
  if release_ok "$j" && [ "$(basename "$j")" = "Transcribe-$(jq -r .version "$j").json" ] && [ -f "${j%.json}.dmg" ]; then
    printf '%s %s\n' "$(jq -r .build "$j")" "$(jq -r .version "$j")" >>"$LIST"
  else
    rm -f "$j"
  fi
done
KEPT=" $(sort -rn "$LIST" | head -n "$KEEP" | cut -d ' ' -f 2 | tr '\n' ' ')"
for f in "$CACHE"/Transcribe-*.dmg "$CACHE"/Transcribe-*.json "$CACHE"/Transcribe-*.partial; do
  [ -e "$f" ] || continue
  v="$(basename "$f")"
  v="${v#Transcribe-}"
  v="${v%.partial}"
  v="${v%.dmg}"
  v="${v%.json}"
  case "$KEPT" in
    *" $v "*) ;;
    *) rm -f "$f" && echo "    deleted $(basename "$f")" ;;
  esac
done
echo "    kept:$KEPT"
