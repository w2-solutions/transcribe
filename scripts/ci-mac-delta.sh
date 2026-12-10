#!/bin/bash
# mac-release.yml's delta step: makes a delta to the new DMG from each of the last DELTAS published versions, in dist/,
# so a copy up to that many versions behind downloads a few MB instead of the whole DMG. The published release comes
# through the site and the older ones from the runner's PUBLISHED_CACHE (both via fetch-published-mac.sh, which
# checks every DMG against the committed key); make-mac-delta.sh makes each delta and checks it by applying it.
# A delta is an optimisation, so this never fails the release: a version whose DMG cannot be fetched or whose delta
# cannot be made is skipped with a warning (copies on it download the whole DMG), and if nothing can be fetched the
# release goes out without deltas.
#
#   ci-mac-delta.sh <new.dmg> <work-dir> <derived-data>
#
# Environment: PUBLISHED_CACHE (keep-published-mac.sh's folder; without it only the published version gets a delta),
# DELTAS (default 5, the most versions a release has deltas from; keep-published-mac.sh keeps as many), DIST (the
# output folder, default <repo>/dist).
# Exit: 0 (with or without deltas); 2 usage.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ $# -eq 3 ] || { sed -n '2,15s/^# \{0,1\}//p' "$0" >&2; exit 2; }
NEW="$1"
PREV="$2"
DD="$3"
DELTAS="${DELTAS:-5}"
DIST="${DIST:-$ROOT/dist}"
printf '%s\n' "$DELTAS" | grep -Eq '^[1-9][0-9]?$' || { echo "error: DELTAS must be 1 to 99" >&2; exit 2; }

summary() { [ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "Mac release: $*" >>"$GITHUB_STEP_SUMMARY"; }
warn() {
  echo "::warning::$*"
  summary "$*"
}

rm -rf "$PREV"
mkdir -p "$DIST"
rm -f "$DIST"/*.delta
if ! "$ROOT/scripts/fetch-published-mac.sh" --older "$((DELTAS - 1))" "$PREV"; then
  rm -rf "$PREV"
  warn "No delta update in this release: could not fetch the published release. Every copy downloads the whole DMG."
  exit 0
fi
OLDS=()
for f in "$PREV"/Transcribe-*.dmg "$PREV"/older/Transcribe-*.dmg; do
  [ -f "$f" ] && OLDS+=("$f")
done
if [ ${#OLDS[@]} -eq 0 ]; then
  echo "nothing is published: no delta"
  exit 0
fi

MADE=0
for old in "${OLDS[@]}"; do
  from="$(basename "$old" .dmg)"
  from="${from#Transcribe-}"
  echo "==> Delta from $from"
  if DERIVED="$DD" "$ROOT/scripts/make-mac-delta.sh" "$old" "$NEW" "$DIST"; then
    MADE=$((MADE + 1))
  else
    # make-mac-delta.sh writes nothing when it fails; any file from that version goes all the same.
    rm -f "$DIST/Transcribe-$from-"*.delta
    warn "No delta from $from: make-mac-delta.sh failed. Copies on $from download the whole DMG."
  fi
done
rm -rf "$PREV"

if [ "$MADE" -eq 0 ]; then
  warn "No delta update in this release: every delta failed. Every copy downloads the whole DMG."
  exit 0
fi
for d in "$DIST"/*.delta; do
  [ -f "$d" ] || continue
  summary "delta update $(basename "$d"), $(stat -f %z "$d") bytes."
done
echo "==> $MADE delta(s) from ${#OLDS[@]} published version(s)"
exit 0
