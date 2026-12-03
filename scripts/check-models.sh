#!/bin/bash
# Checks the bundled model folders against their locks. Runs as the pre-build phase of both app targets.
#   BundledModels          scripts/models.lock           the speech models, in both apps
#   BundledKeywordModels   scripts/keyword-models.lock   the keyword model, in the Mac app only: checked for a Mac
#                                                        build, with --mac, and in a built Mac app
#
#   ./scripts/check-models.sh              <repo>/BundledModels, and <repo>/BundledKeywordModels for a Mac build;
#                                          mode from Xcode's environment (below)
#   ./scripts/check-models.sh --hash       also compare sha256
#   ./scripts/check-models.sh --mac        also <repo>/BundledKeywordModels, as a Mac build does
#                                          (make check-models runs --hash --mac)
#   ./scripts/check-models.sh --app PATH   the models inside a built Transcribe.app; always strict. iPhone:
#                                          PATH/BundledModels, and no BundledKeywordModels. Mac: BundledModels and
#                                          BundledKeywordModels in PATH/Contents/Resources
#   ./scripts/check-models.sh --app PATH --pack
#                                          a built iPhone app whose models are an asset pack (prototype): no
#                                          BundledModels inside, Info.plist names the pack of scripts/models.lock,
#                                          and the downloader extension is embedded
#
# Prototype (TRANSCRIBE_MODELS, an iPhone build setting; .claude/rules/iphone-models-pack.md): with "pack" the app
# carries no models and names its asset pack in TRANSCRIBE_MODELS_PACK, which must be the id scripts/models-pack.sh
# derives from the lock; with "bundle" (the default) that setting must be empty. Either mismatch fails the build.
#
# Modes (without --app):
#   PLATFORM_NAME=iphonesimulator                 skip silently (simulator builds leave the models out)
#   PLATFORM_NAME=macosx                          a Mac build: the keyword model too, as with --mac
#   CONFIGURATION=Release or ACTION=install       strict: any problem is an error and fails the build;
#                                                 sha256 is always checked (archives set ACTION=install)
#   anything else (Debug builds, by hand)         a problem is only a warning
#
# Problems: a lock file missing, of the wrong size or (when hashing) the wrong sha256; a symlink; or a file the
# lock does not list. Allowed extras are each folder's top-level README.md and any .DS_Store (Xcode strips those).
# Runs on macOS /bin/bash 3.2.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SPEECH_LOCK="$ROOT/scripts/models.lock"
KEYWORD_LOCK="$ROOT/scripts/keyword-models.lock"

usage() {
  echo "usage: $0 [--app PATH [--pack]] [--hash] [--mac]" >&2
  exit 2
}

APP=""
HASH=0
PACK=0
MAC=0
while [ $# -gt 0 ]; do
  case "$1" in
    --app)
      [ $# -ge 2 ] || usage
      APP="$2"
      shift 2
      ;;
    --hash)
      HASH=1
      shift
      ;;
    --pack)
      PACK=1
      shift
      ;;
    --mac)
      MAC=1
      shift
      ;;
    *) usage ;;
  esac
done

[ "$PACK" = 0 ] || [ -n "$APP" ] || usage

# A built iPhone app whose models are an asset pack.
if [ "$PACK" = 1 ]; then
  want="$("$ROOT/scripts/models-pack.sh" id)"
  have="$(/usr/libexec/PlistBuddy -c 'Print :TranscribeModelsPack' "$APP/Info.plist" 2>/dev/null || true)"
  fail=0
  [ "$have" = "$want" ] || { echo "error: $APP names the models pack '$have'; scripts/models.lock gives '$want'" >&2; fail=1; }
  [ ! -e "$APP/BundledModels" ] || { echo "error: $APP has a BundledModels folder; a pack build ships none" >&2; fail=1; }
  [ -d "$APP/Extensions/TranscribeAssetDownloader.appex" ] \
    || { echo "error: $APP has no Extensions/TranscribeAssetDownloader.appex (the Background Assets downloader)" >&2; fail=1; }
  [ "$fail" = 0 ] || exit 1
  echo "Models pack OK: $APP loads $want and bundles no models"
  exit 0
fi

# Run by Xcode for an iPhone device build: where do this build's models come from?
if [ -z "$APP" ] && [ "${PLATFORM_NAME:-}" = iphoneos ]; then
  case "${TRANSCRIBE_MODELS:-bundle}" in
    pack)
      want="$("$ROOT/scripts/models-pack.sh" id)"
      if [ "${TRANSCRIBE_MODELS_PACK:-}" != "$want" ]; then
        echo "error: TRANSCRIBE_MODELS=pack needs TRANSCRIBE_MODELS_PACK=$want (from scripts/models.lock), not '${TRANSCRIBE_MODELS_PACK:-}'" >&2
        exit 1
      fi
      echo "Speech models come from the asset pack $want; none are bundled"
      exit 0
      ;;
    bundle)
      if [ -n "${TRANSCRIBE_MODELS_PACK:-}" ]; then
        echo "error: TRANSCRIBE_MODELS_PACK is set but TRANSCRIBE_MODELS is not 'pack': the app would bundle its models and also name a pack" >&2
        exit 1
      fi
      ;;
    *)
      echo "error: TRANSCRIBE_MODELS must be 'bundle' or 'pack', not '${TRANSCRIBE_MODELS:-}'" >&2
      exit 1
      ;;
  esac
fi

STRICT=0
if [ -n "$APP" ]; then
  if [ -d "$APP/Contents/Resources" ]; then
    MODELS_ROOT="$APP/Contents/Resources"
    MAC=1
  else
    MODELS_ROOT="$APP"
    MAC=0
  fi
  STRICT=1
else
  MODELS_ROOT="$ROOT"
  [ "${PLATFORM_NAME:-}" != iphonesimulator ] || exit 0
  [ "${PLATFORM_NAME:-}" != macosx ] || MAC=1
  if [ "${CONFIGURATION:-}" = Release ] || [ "${ACTION:-}" = install ]; then
    STRICT=1
  fi
fi
[ "$STRICT" = 0 ] || HASH=1
SPEECH_DIR="$MODELS_ROOT/BundledModels"
KEYWORD_DIR="$MODELS_ROOT/BundledKeywordModels"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/check-models.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PROBLEMS="$WORK/problems"
SUMMARY="$WORK/summary"
: >"$PROBLEMS"
: >"$SUMMARY"

problem() { echo "$*" >>"$PROBLEMS"; }

# finish: report and exit. Xcode shows lines starting "error:" / "warning:" as build issues.
finish() {
  local count first
  count="$(wc -l <"$PROBLEMS" | tr -d ' ')"
  [ "$count" != 0 ] || return 0
  first="$(head -n 1 "$PROBLEMS")"
  if [ "$count" -gt 1 ]; then
    first="$first (and $((count - 1)) more problem(s))"
  fi
  sed -n '1,20s/^/  /p' "$PROBLEMS" >&2
  if [ "$STRICT" = 1 ]; then
    echo "error: bundled models: $first — run ./scripts/fetch-models.sh" >&2
    exit 1
  fi
  echo "warning: bundled models: $first (real-engine builds need ./scripts/fetch-models.sh)" >&2
  exit 0
}

TAB="$(printf '\t')"
how="sizes"
[ "$HASH" = 0 ] || how="sizes and sha256"

# check_set LOCK DIR: every file LOCK lists is in DIR with its size (and sha256 when hashing), and DIR holds
# nothing else. Problems name the file as <folder>/<path>.
check_set() {
  local lock="$1" dir="$2" name lock_name files=0 bytes=0 local_path _repo _rev _remote size sha path
  name="$(basename "$dir")"
  lock_name="scripts/$(basename "$lock")"
  if [ ! -f "$lock" ]; then
    problem "$lock_name is missing"
    return 0
  fi
  if [ ! -d "$dir" ]; then
    problem "$dir does not exist"
    return 0
  fi
  echo "README.md" >"$WORK/wanted"
  while IFS="$TAB" read -r local_path _repo _rev _remote size sha <&3; do
    case "$local_path" in "" | "#"* | "@"*) continue ;; esac
    echo "$local_path" >>"$WORK/wanted"
    files=$((files + 1))
    bytes=$((bytes + size))
    path="$dir/$local_path"
    if [ -L "$path" ]; then
      problem "$name/$local_path is a symlink"
    elif [ ! -f "$path" ]; then
      problem "$name/$local_path is missing"
    elif [ "$(stat -f %z "$path")" != "$size" ]; then
      problem "$name/$local_path has the wrong size ($(stat -f %z "$path") bytes, lock says $size)"
    elif [ "$HASH" = 1 ] && [ "$(shasum -a 256 "$path" | cut -d ' ' -f 1)" != "$sha" ]; then
      problem "$name/$local_path has the wrong sha256"
    fi
  done 3<"$lock"

  # Everything that is not a folder must be a lock file, the top-level README.md or a .DS_Store.
  LC_ALL=C sort -u "$WORK/wanted" >"$WORK/wanted.sorted"
  (cd "$dir" && find . ! -type d ! -name .DS_Store | sed 's|^\./||' | LC_ALL=C sort) >"$WORK/present"
  LC_ALL=C comm -23 "$WORK/present" "$WORK/wanted.sorted" | while IFS= read -r extra; do
    if [ -L "$dir/$extra" ]; then
      problem "$name/$extra is a symlink"
    else
      problem "unexpected file $name/$extra (not in $lock_name)"
    fi
  done
  echo "Bundled models OK ($files files, $((bytes / 1048576)) MB, $how checked) in $dir" >>"$SUMMARY"
}

check_set "$SPEECH_LOCK" "$SPEECH_DIR"
[ "$MAC" = 0 ] || check_set "$KEYWORD_LOCK" "$KEYWORD_DIR"

finish
if [ "$MAC" = 0 ] && [ -n "$APP" ] && [ -e "$KEYWORD_DIR" ]; then
  echo "error: $KEYWORD_DIR exists, but the keyword model ships in the Mac app only (see project.yml)" >&2
  exit 1
fi
cat "$SUMMARY"
