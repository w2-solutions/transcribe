#!/bin/bash
# The quick full run of TranscribeKit's tests: what `cd TranscribeKit && swift test --parallel` proves, in about a
# third of the time. `swift test` stays the reference.
#
# Why it is faster: most tests are @MainActor, so one test process runs them one at a time on its one main thread,
# whatever --parallel says. Each process has a main thread of its own, so N processes take about 1/N of the time.
#
# How: build once; list each test target's tests; cut TranscribeKitTests into its leaf suites (the other targets
# stay whole); share them out over N shards, heaviest first onto the lightest shard; run the shards at once. Each
# shard launches the built test bundles itself, as `swift test` does (swiftpm-testing-helper, same environment),
# because concurrent `swift test` processes wait on each other's .build lock, and skips the suites of the other
# shards. At the end it reads every process's event stream and fails unless every listed test ran (or was
# skipped) exactly once.
#
# usage: scripts/test-fast.sh [-n SHARDS] [--skip-build] [--filter REGEX]... [--skip REGEX]...
#   -n N             processes at once (default 4)
#   --filter/--skip  passed to every test process, as `swift test --filter/--skip`
set -u
shards=4; build=1; user=()
while [ $# -gt 0 ]; do
    case "$1" in
        -n) shards=$2; shift 2 ;;
        --skip-build) build=0; shift ;;
        --filter|--skip) user+=("$1" "$2"); shift 2 ;;
        *) sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 2 ;;
    esac
done
case "$shards" in ''|*[!0-9]*|0) echo "test-fast: -n needs a number from 1" >&2; exit 2 ;; esac
start=$(date +%s)
cd "$(dirname "$0")/../TranscribeKit" || exit 2
if [ $build = 1 ]; then swift build --build-tests || exit 1; fi
bin=$(swift build --show-bin-path) || exit 2
helper="$(dirname "$(xcrun --find swift-test)")/../libexec/swift/pm/swiftpm-testing-helper"
platform="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"
export DYLD_FRAMEWORK_PATH="$platform/Library/Frameworks:$platform/Library/PrivateFrameworks"
export DYLD_LIBRARY_PATH="$bin:$platform/usr/lib" SWIFT_TESTING_XCTEST_INTEROP_MODE=complete NO_COLOR=1
work=$(mktemp -d /tmp/test-fast.XXXXXX)
run() { local t=$1; shift; "$helper" --test-bundle-path "$bin/$t.xctest/Contents/MacOS/$t" "$@" \
    "$bin/$t.xctest/Contents/MacOS/$t" --testing-library swift-testing; }

# Units: "<seconds>\t<target>\t<leaf suite, or * for the whole target>". Weights: measured serial seconds of the
# heavy units (2026-12-10); any other suite counts 0.08 s a test.
targets=""
for dir in Tests/*/; do
    t=$(basename "$dir")
    [ -x "$bin/$t.xctest/Contents/MacOS/$t" ] || continue
    run "$t" --list-tests > "$work/$t.list" 2>&1 || { cat "$work/$t.list"; echo "test-fast: cannot list $t"; exit 2; }
    targets="$targets $t"
done
awk -F'\t' -v OFS='\t' '
    FNR == 1 { t = FILENAME; sub(/.*\//, "", t); sub(/\.list$/, "", t) }
    t != "TranscribeKitTests" { n[t "\t*"]++; next }
    { s = $0; sub(/\/[^\/]*$/, "", s); n[t "\t" s]++ }
    END {
        m = split("TranscribeMCPHostTests 33 TranscribeCoreTests 16 TranscribeMCPTests 5 TranscribeCloudKitTests 5 " \
              "TranscribeLocalModelTests 2 TranscribeFluidTests 1 TranscribeDesignTests 0.1 TranscribeAppleModelTests 0.2 " \
              "AlwaysOnKeepGoingTests 42 SharedWithMeTests 39 SyncAudioCompatTests 18 ShareOwnerTests 17 " \
              "AlwaysOnSaverTests 16 SyncMassDeleteTests 15 ShareOwnerAudioTests 13 SyncConvergenceTests 13 " \
              "AlwaysOnControllerTests 12 SyncAudioConvergenceTests 11 SyncRandomRunTests 9 ShareConvergenceTests 9 " \
              "ProcessingPipelineTests 9 FakeSpeechEnginePrepareTests 9 SyncAudioDeleteTests 9 " \
              "MixedRecordingStoreTests 9 RecorderControllerTests 8 AlwaysOnPrivacyTests 6", w, " ")
        for (i = 1; i < m; i += 2) weight[w[i]] = w[i + 1]
        for (k in n) {
            split(k, p, "\t"); key = (p[2] == "*") ? p[1] : p[2]; sub(/.*[.\/]/, "", key)
            printf "%s\t%s\n", (key in weight) ? weight[key] : 0.08 * n[k], k
        }
    }' "$work"/*.list | sort -g -r | awk -F'\t' -v n="$shards" -v OFS='\t' '
    { b = 0; for (i = 1; i < n; i++) if (load[i] < load[b]) b = i; load[b] += $1; print b, $2, $3 }' > "$work/plan"

# One shard: each of its targets in turn, a split target skipping the other shards' suites.
shard() {
    local k=$1 t skips
    for t in $(awk -F'\t' -v k="$k" '$1 == k { print $2 }' "$work/plan" | sort -u); do
        skips=()
        while IFS= read -r s; do skips+=(--skip "^$s/"); done < <(awk -F'\t' -v k="$k" -v t="$t" \
            '$1 != k && $2 == t && $3 != "*" { print $3 }' "$work/plan" | sed 's/[][\\.^$|?*+(){}]/\\&/g')
        run "$t" --parallel ${skips[@]+"${skips[@]}"} ${user[@]+"${user[@]}"} \
            --event-stream-output-path "$work/$k.$t.jsonl" --event-stream-version 0 > "$work/$k.$t.log" 2>&1
        echo "$?" > "$work/$k.$t.rc"
    done
}
k=0; while [ $k -lt "$shards" ]; do shard $k & k=$((k + 1)); done; wait

# Report: failures, crashes, and every listed test ended or skipped exactly once.
status=0
for log in "$work"/*.log; do
    name=$(basename "$log" .log); rc=$(cat "$work/$name.rc")
    if grep -qE '^✘' "$log"; then
        echo "test-fast: failures in shard ${name%%.*}, ${name#*.}:"
        awk '/^✘/ { s = 1; print; next } /^(◇|✔|━)/ { s = 0 } s && /^ *↳/' "$log" | sed 's/^/    /'; status=1
    elif [ "$rc" != 0 ] && ! { [ "$rc" = 69 ] && [ ! -s "$log" ]; }; then   # 69: the filters left it no test
        echo "test-fast: shard ${name%%.*}, ${name#*.} ended with status $rc; its last lines:"
        tail -15 "$log" | sed 's/^/    | /'; status=1
    fi
done
total=0
for t in $targets; do
    cat "$work"/*."$t".jsonl 2>/dev/null | grep -E '"kind":"test(Ended|Skipped)"' | grep -o '"testID":"[^"]*"' \
        | sed -e 's/^"testID":"//' -e 's/"$//' -e 's#\\/#/#g' | grep -E '\.swift:[0-9]+:[0-9]+$' \
        | sed 's#/[^/]*$##' | sort > "$work/$t.ran"
    sort "$work/$t.list" > "$work/$t.sorted"
    dups=$(uniq -d "$work/$t.ran"); extra=$(sort -u "$work/$t.ran" | comm -13 "$work/$t.sorted" -)
    missing=""; [ ${#user[@]} -gt 0 ] || missing=$(sort -u "$work/$t.ran" | comm -23 "$work/$t.sorted" -)
    if [ -n "$dups$extra$missing" ]; then
        echo "test-fast: $t did not run each test exactly once:"
        printf '%s\n' "$dups" "$extra" "$missing" | grep . | head -10 | sed 's/^/    /'; status=1
    fi
    total=$((total + $(wc -l < "$work/$t.ran")))
done
[ $status = 0 ] && rm -rf "$work" || echo "test-fast: logs in $work"
echo "test-fast: $total tests, $shards shards, $(( $(date +%s) - start )) s, $([ $status = 0 ] && echo passed || echo FAILED)"
exit $status
