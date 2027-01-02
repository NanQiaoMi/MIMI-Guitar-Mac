#!/usr/bin/env bash
# Reproducible native macOS performance baseline. See native-macos/PERF-BASELINE.zh-CN.md.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NATIVE_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
ROUNDS=3
SCENARIOS="launch search-typing route-cycle home-revisit"
OUT_DIR=""
CONTENT_DIR=""
BUILD_DIR=""
ARCH="$(uname -m)"
RUN_TIMEOUT=150
PERF_BUNDLE_ID="com.mimi.guitar.mac.perf"

usage() {
  cat <<'EOF'
Usage: native-macos/tools/perf/run_perf_baseline.sh [options]

Builds the app with product compiler flags, launches it in isolated temporary folders and runs
scripted scenarios through the opt-in PerfProbe. Prints a median summary and writes
summary.json plus one JSON file per run.

Options:
  --rounds <n>         Rounds per scenario (default: 3).
  --scenarios "<list>" Space-separated: launch search-typing route-cycle home-revisit (default: all).
                       search-results (not in the default set) measures replacing a page of results.
                       score-snapshot records the exact pixels of fixed scores; compare two runs
                       with compare_score_snapshots.py.
                       page-tour saves pictures of the main pages in light, dark and minimum-size
                       windows (use --rounds 1); they land in runs/page-tour-1/.
  --build <dir>        Reuse a folder made by verify_macos_compile.sh --output instead of compiling.
  --content <dir>      Content root with a real catalog.sqlite (default: generate a synthetic
                       16,233-score catalog in the output folder).
  --out <dir>          Output folder (default: a new folder under $TMPDIR).
  --arch <arch>        x86_64 or arm64 (default: this Mac's architecture).
  --help, -h           Show this help.

Keep the app window visible while it runs: the app sleeps when occluded, and such runs are
marked invalid. Personal data, preferences and the catalog all live in the output folder; the
real Application Support data is never touched.
EOF
}

while (($# > 0)); do
  case "$1" in
    --rounds) ROUNDS="$2"; shift ;;
    --scenarios) SCENARIOS="$2"; shift ;;
    --content) CONTENT_DIR="$2"; shift ;;
    --out) OUT_DIR="$2"; shift ;;
    --arch) ARCH="$2"; shift ;;
    --build) BUILD_DIR="$(cd "$2" && pwd)"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if [[ ! "$ROUNDS" =~ ^[1-9][0-9]*$ ]]; then
  printf -- '--rounds must be a positive integer\n' >&2
  exit 2
fi

OUT_DIR="${OUT_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/mimi-perf.XXXXXX")}"
mkdir -p "$OUT_DIR/runs"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
printf 'Output: %s\n' "$OUT_DIR"

# 1. Catalog
if [[ -n "$CONTENT_DIR" ]]; then
  CONTENT_DIR="$(cd "$CONTENT_DIR" && pwd)"
  [[ -f "$CONTENT_DIR/catalog.sqlite" ]] || { printf 'No catalog.sqlite in %s\n' "$CONTENT_DIR" >&2; exit 1; }
  CATALOG_KIND="real"
else
  CONTENT_DIR="$OUT_DIR/content"
  python3 -I "$SCRIPT_DIR/generate_synthetic_catalog.py" --out "$CONTENT_DIR" --force >/dev/null
  CATALOG_KIND="synthetic"
fi
printf 'Catalog: %s (%s)\n' "$CONTENT_DIR/catalog.sqlite" "$CATALOG_KIND"

# Fixed scores for score-snapshot: two Guitar Pro files, one ibe and one chord text.
mkdir -p "$OUT_DIR/scores"
cp "$NATIVE_ROOT/../tests/fixtures/"{canon.gp5,chords.gp5,qingtian.ibe} "$SCRIPT_DIR/scores/chord-text.xhe" "$OUT_DIR/scores/"

# 2. Build with product flags (MIMICore -O, MIMIGuitarMac -Osize)
if [[ -z "$BUILD_DIR" ]]; then
  BUILD_DIR="$OUT_DIR/build"
  bash "$NATIVE_ROOT/tools/verify_macos_compile.sh" --arch "$ARCH" --output "$BUILD_DIR" >"$OUT_DIR/build.log" 2>&1 \
    || { tail -20 "$OUT_DIR/build.log" >&2; printf 'Build failed; see %s\n' "$OUT_DIR/build.log" >&2; exit 1; }
fi

# 3. Minimal test bundle (separate bundle id, so real preferences are never touched)
APP="$OUT_DIR/MIMI Perf.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/$ARCH/MIMIGuitarMac" "$APP/Contents/MacOS/MIMIGuitarMac"
for resource in Design Player Studio; do
  ditto "$NATIVE_ROOT/Resources/$resource" "$APP/Contents/Resources/$resource"
done
# Same player files as build_macos_app.sh; without all of them the app refuses to open any score.
PUBLIC_DIR="$NATIVE_ROOT/../public"
PLAYER_STAGE="$APP/Contents/Resources/Player"
mkdir -p "$PLAYER_STAGE/_astro"
ditto "$PUBLIC_DIR/font" "$PLAYER_STAGE/font"
cp "$PUBLIC_DIR/alphaTab.js" "$NATIVE_ROOT/../src/lib/vendor/ar.es.js" "$PLAYER_STAGE/"
cp "$PUBLIC_DIR/_astro/"alphaTab.{core,worker,worklet}.mjs "$PLAYER_STAGE/_astro/"
cat >"$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>MIMIGuitarMac</string>
  <key>CFBundleIdentifier</key><string>com.mimi.guitar.mac.perf</string>
  <key>CFBundleName</key><string>MIMI Perf</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
EOF
codesign -s - --force "$APP" >/dev/null 2>&1 || true

# CFFIXED_USER_HOME isolates Application Support files but not preferences (cfprefsd). The test
# bundle has its own domain, so clearing it never touches the real app's settings; clearing it
# before every run stops one run's restored route (e.g. last page = catalog) leaking into the next.
reset_test_preferences() {
  defaults delete "$PERF_BUNDLE_ID" >/dev/null 2>&1 || true
}
trap reset_test_preferences EXIT
if pgrep -f "MIMI Perf.app/Contents/MacOS/MIMIGuitarMac" >/dev/null; then
  printf 'A MIMI Perf instance is already running; quit it first.\n' >&2
  exit 1
fi

# One launch at a time, through LaunchServices so the window comes to the front normally.
# Usage: launch_once <scenario> <home> <result> <log>; returns 0 if the app exited by itself.
launch_once() {
  local scenario="$1" home="$2" result="$3" log="$4" opener waited
  reset_test_preferences
  rm -rf "$home" "$result" "$result.trace"
  mkdir -p "$home"
  open -n -W -o "$log" --stderr "$log" \
    --env "CFFIXED_USER_HOME=$home" \
    --env "MIMI_CONTENT_ROOT=$CONTENT_DIR" \
    --env "MIMI_PERF_OUTPUT=$result" \
    --env "MIMI_PERF_SCENARIO=$scenario" \
    --env "MIMI_DISABLE_LAUNCH_ANIMATION=1" \
    --env "MIMI_PERF_SCORES=$OUT_DIR/scores" \
    "$APP" &
  opener=$!
  waited=0
  local limit=$RUN_TIMEOUT
  [[ "$scenario" == page-tour ]] && limit=300
  while kill -0 "$opener" 2>/dev/null && ((waited < limit)); do sleep 1; waited=$((waited + 1)); done
  if kill -0 "$opener" 2>/dev/null; then
    # Match by bundle name: LaunchServices may report /tmp instead of /private/tmp in the path.
    pkill -f "MIMI Perf.app/Contents/MacOS/MIMIGuitarMac" 2>/dev/null || true
    kill "$opener" 2>/dev/null || true
    wait "$opener" 2>/dev/null || true
    return 1
  fi
  wait "$opener" 2>/dev/null || true
  return 0
}

# 4. Warm-up: the first launch of a freshly signed binary includes a one-off system security
# scan (seen as ~30 s before didFinishLaunching), so it is run once and discarded.
# A sleeping display hides every window, which throttles the app and leaves the score half-scrolled.
caffeinate -d -i -u -w $$ &
printf 'Keep the MIMI Perf window visible until all runs finish.\n'
printf '  warm-up (discarded) ... '
launch_once launch "$OUT_DIR/homes/warmup" "$OUT_DIR/warmup.json" "$OUT_DIR/warmup.log" && printf 'done\n' || printf 'timed out\n'

# 5. Runs
for scenario in $SCENARIOS; do
  for round in $(seq 1 "$ROUNDS"); do
    home="$OUT_DIR/homes/$scenario-$round"
    result="$OUT_DIR/runs/$scenario-$round.json"
    printf '  %-14s round %d/%d ... ' "$scenario" "$round" "$ROUNDS"
    if ! launch_once "$scenario" "$home" "$result" "$OUT_DIR/runs/$scenario-$round.log"; then
      printf 'timed out (last step: %s)\n' "$(tail -1 "$result.trace" 2>/dev/null || printf 'none')"
      continue
    fi
    if [[ -f "$result" ]]; then
      python3 -I -c 'import json,sys; r=json.load(open(sys.argv[1])); print("ok" if r.get("ok") else "invalid: " + r.get("error",""))' "$result"
    else
      printf 'no result (last step: %s)\n' "$(tail -1 "$result.trace" 2>/dev/null || printf 'none')"
    fi
  done
done

# 6. Summary
python3 -I "$SCRIPT_DIR/summarize_perf.py" --runs "$OUT_DIR/runs" --catalog-kind "$CATALOG_KIND" --out "$OUT_DIR/summary.json"
