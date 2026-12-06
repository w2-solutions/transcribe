#!/bin/bash
# Downloads the published Mac release through the site, as the base of the next release's delta update
# (make-mac-delta.sh). It trusts nothing the site says: the DMG must have latest.json's size and sha256, and its
# EdDSA signature must verify against project.yml's TRANSCRIBE_ED_PUBLIC_KEY.
#
#   fetch-published-mac.sh [--older N] <out-dir>
#
# Writes <out-dir>/latest.json and <out-dir>/Transcribe-<version>.dmg. When nothing is published (latest.json
# answers 404) it writes nothing and exits 0.
# --older N (needs PUBLISHED_CACHE): also writes up to N older releases kept there, newest first, as
# <out-dir>/older/Transcribe-<version>.dmg, each only after its size, sha256 and EdDSA signature (from its kept json)
# check out against project.yml's key, like the published one. A kept release that fails a check is skipped with a
# warning; it never fails the run (it costs only the delta from that version).
# Environment: BASE_URL (default https://w2solutions.ai), PROJECT (tests only: the project.yml to read), PUBLISHED_CACHE
# (keep-published-mac.sh's folder: the DMGs mac-release.yml published, with their latest.json. The published DMG
# there is used instead of the download when it has latest.json's size and sha256, and its signature is checked like
# a download's; once checked, the published release is kept there again with keep-published-mac.sh, so a cache that
# lost it, or kept its DMG without the json, holds it again).
# Exit: 0 fetched (or nothing published); 1 failed (nothing left in <out-dir>); 2 usage.
# Runs on macOS /bin/bash 3.2; needs Xcode (xcrun swift), curl and jq.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SELF="$ROOT/scripts/$(basename "$0")"
ED="$ROOT/scripts/ed25519.swift"
BASE_URL="${BASE_URL:-https://w2solutions.ai}"
BASE_URL="${BASE_URL%/}"
PROJECT="${PROJECT:-$ROOT/project.yml}"

usage() {
  sed -n '2,20s/^# \{0,1\}//p' "$SELF" >&2
  exit 2
}
OLDER=0
if [ $# -eq 3 ] && [ "$1" = --older ]; then
  OLDER="$2"
  shift 2
fi
[ $# -eq 1 ] || usage
printf '%s\n' "$OLDER" | grep -Eq '^[0-9]{1,2}$' || usage
OUT="$1"
mkdir -p "$OUT"
rm -rf "$OUT/older"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/fetch-published.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
fail() {
  echo "error: $*" >&2
  rm -f "$OUT/latest.json" "$OUT"/Transcribe-*.dmg
  rm -rf "$OUT/older"
  exit 1
}
step() { printf '==> %s\n' "$*"; }

PUBKEY="$(awk '/^  [^ #]/ { mac = ($0 ~ /^  TranscribeMac:/) }
  mac && $1 == "TRANSCRIBE_ED_PUBLIC_KEY:" { v = $2; gsub(/"/, "", v); print v; exit }' "$PROJECT")"
[ -n "$PUBKEY" ] || fail "TRANSCRIBE_ED_PUBLIC_KEY in project.yml is empty"

step "The published release ($BASE_URL/transcribe/latest.json)"
CODE="$(curl --retry 3 -sS -o "$WORK/latest.json" -w '%{http_code}' "$BASE_URL/transcribe/latest.json")" || CODE=000
case "$CODE" in
  404)
    echo "    nothing is published"
    exit 0
    ;;
  200) ;;
  *) fail "latest.json answered $CODE" ;;
esac
jq -e '
  (.schema == 1)
  and (.version | type == "string" and test("^[0-9]{1,4}\\.[0-9]{1,4}\\.[0-9]{1,4}$"))
  and (.file == "Transcribe-" + .version + ".dmg") and (.key == "transcribe/" + .file)
  and (.bytes | type == "number" and . > 0 and . == floor and . <= 9007199254740991)
  and (.sha256 | type == "string" and test("^[0-9a-f]{64}$"))
  and (.edSignature | type == "string" and test("^[A-Za-z0-9+/]{86}==$"))
' "$WORK/latest.json" >/dev/null 2>&1 || fail "latest.json is not a valid release"
FILE="$(jq -r .file "$WORK/latest.json")"
echo "    $(jq -r '"\(.version) (build \(.build)), \(.bytes) bytes"' "$WORK/latest.json")"

# The copy is checked, never the cached file, so nothing can change it in between.
CACHED="${PUBLISHED_CACHE:+$PUBLISHED_CACHE/$FILE}"
if [ -n "$CACHED" ] && [ -f "$CACHED" ] && [ ! -L "$CACHED" ] && cp -c "$CACHED" "$WORK/$FILE" 2>/dev/null &&
  [ "$(stat -f %z "$WORK/$FILE")" = "$(jq -r .bytes "$WORK/latest.json")" ] &&
  [ "$(shasum -a 256 "$WORK/$FILE" | cut -d ' ' -f 1)" = "$(jq -r .sha256 "$WORK/latest.json")" ]; then
  step "Use the kept $FILE (no download)"
else
  rm -f "$WORK/$FILE"
  step "Download $FILE"
  curl --retry 3 -fsS -o "$WORK/$FILE" "$BASE_URL/transcribe/download/$FILE" || fail "could not download $FILE"
fi
[ "$(stat -f %z "$WORK/$FILE")" = "$(jq -r .bytes "$WORK/latest.json")" ] || fail "$FILE is not the size in latest.json"
[ "$(shasum -a 256 "$WORK/$FILE" | cut -d ' ' -f 1)" = "$(jq -r .sha256 "$WORK/latest.json")" ] ||
  fail "$FILE does not have the sha256 in latest.json"
xcrun swift "$ED" verify "$PUBKEY" "$(jq -r .edSignature "$WORK/latest.json")" "$WORK/$FILE" </dev/null ||
  fail "$FILE does not verify against $PUBKEY"
mv "$WORK/$FILE" "$OUT/$FILE"
mv "$WORK/latest.json" "$OUT/latest.json"
step "Fetched $OUT/$FILE (size, sha256 and EdDSA signature checked)"

[ -n "${PUBLISHED_CACHE:-}" ] || exit 0
"$ROOT/scripts/keep-published-mac.sh" "$PUBLISHED_CACHE" "$OUT/$FILE" "$OUT/latest.json" ||
  echo "warning: could not keep $FILE in $PUBLISHED_CACHE" >&2
[ "$OLDER" -gt 0 ] || exit 0

# The older kept releases, newest first. Each json says what its DMG must be; the signature makes that trustworthy.
step "Older releases kept in $PUBLISHED_CACHE (up to $OLDER)"
PUB_BUILD="$(jq -r .build "$OUT/latest.json")"
: >"$WORK/older"
for j in "$PUBLISHED_CACHE"/Transcribe-*.json; do
  [ -f "$j" ] && [ ! -L "$j" ] || continue
  jq -e '
    (.schema == 1)
    and (.version | type == "string" and test("^[0-9]{1,4}\\.[0-9]{1,4}\\.[0-9]{1,4}$"))
    and (.file == "Transcribe-" + .version + ".dmg")
    and (.build | type == "number" and . > 0 and . == floor)
    and (.bytes | type == "number" and . > 0 and . == floor and . <= 9007199254740991)
    and (.sha256 | type == "string" and test("^[0-9a-f]{64}$"))
    and (.edSignature | type == "string" and test("^[A-Za-z0-9+/]{86}==$"))
  ' "$j" >/dev/null 2>&1 || { echo "warning: skipped $(basename "$j"): not a valid latest.json" >&2; continue; }
  [ "$(jq -r .build "$j")" -lt "$PUB_BUILD" ] || continue
  printf '%s %s\n' "$(jq -r .build "$j")" "$j" >>"$WORK/older"
done
COUNT=0
while read -r _ j; do
  [ "$COUNT" -lt "$OLDER" ] || break
  F="$(jq -r .file "$j")"
  K="$PUBLISHED_CACHE/$F"
  rm -f "$WORK/$F"
  if [ -f "$K" ] && [ ! -L "$K" ] && cp -c "$K" "$WORK/$F" 2>/dev/null &&
    [ "$(stat -f %z "$WORK/$F")" = "$(jq -r .bytes "$j")" ] &&
    [ "$(shasum -a 256 "$WORK/$F" | cut -d ' ' -f 1)" = "$(jq -r .sha256 "$j")" ] &&
    xcrun swift "$ED" verify "$PUBKEY" "$(jq -r .edSignature "$j")" "$WORK/$F" </dev/null; then
    mkdir -p "$OUT/older"
    mv "$WORK/$F" "$OUT/older/$F"
    COUNT=$((COUNT + 1))
    echo "    $(jq -r .version "$j") (build $(jq -r .build "$j")): size, sha256 and EdDSA signature checked"
  else
    rm -f "$WORK/$F"
    echo "warning: skipped the kept $F: missing, or not the size, sha256 or signature in $(basename "$j")" >&2
  fi
done < <(sort -rn "$WORK/older")
[ "$COUNT" -gt 0 ] || echo "    none"
