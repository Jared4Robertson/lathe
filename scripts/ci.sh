#!/usr/bin/env bash
# The checks, one definition of each: run them here, in a cloud session, or on any CI runner. sdlc.yaml names them.
#   scripts/ci.sh            the local checks a signed pass attests: the branch's commits, types, knip, every
#                            package's unit tests and lathe check.
#   scripts/ci.sh --title "feat(server): ..."  also checks the planned squash commit's title carries a type.
#   scripts/ci.sh --browser  the browser batch: the stability, accessibility and phone suites, run nightly, on each
#                            release and by hand (.github/workflows/e2e.yml), never as a gate.
#   scripts/ci.sh --only "<step>"  runs only the named step (repeatable), with no install: one check of sdlc.yaml,
#                            whose setup runs --only "Node 26" --only Install first.
# It installs what it needs, records each step's real exit code (never through a pipe) and writes a summary
# to $CI_RESULT (default: ci-result.md in the repo root). It exits non-zero if any step failed. The
# performance suites (timing budgets need a quiet machine) and the desktop smoke test (macOS only) run locally.
set -u
cd "$(dirname "$0")/.."
result="${CI_RESULT:-ci-result.md}"
logs="${CI_LOGS:-ci-logs}"
mkdir -p "$logs"
export ELECTRON_SKIP_BINARY_DOWNLOAD=1

# Each failed browser test's heading, its first Error: line and what follows it up to the code frame: the locator and
# the expected and received lines, a diff's lines included. Bounded per test and overall, so the job log stays readable.
first_errors() {
  awk '
    function flush_line(text) { if (printed < 12) { print "    " substr(text, 1, 300); printed++ } }
    { gsub(/\033\[[0-9;]*m/, "") }
    /^  [0-9]+\) / && index($0, " › ") {
      if (++tests > 40) { print "  (only the first 40 failed tests are shown)"; exit }
      cut = index($0, " ──"); print (cut ? substr($0, 1, cut - 1) : $0)
      state = "before"; printed = 0; next
    }
    state == "before" && /^    Test timeout of / { sub(/^    /, ""); flush_line($0); next }
    state == "before" && /^    Error: / { sub(/^    /, ""); flush_line($0); state = "in"; next }
    state == "in" && (/^ +>? *[0-9]+ \|/ || /^    Call [Ll]og/ || /^    Error Context/ || /^ +at /) { state = "done"; next }
    state == "in" && /^    (Locator: |Expected|Received|Timeout: |Error: |[-+] )/ { sub(/^    /, ""); flush_line($0) }
    state == "in" && /^ +[0-9]+\) </ { sub(/^ +/, ""); flush_line("  " $0) }
  ' "$1"
}

failed=0
rows=()
only=()
step() {
  local name="$1"; shift
  if [ ${#only[@]} -gt 0 ] && ! printf '%s\n' "${only[@]}" | grep -qxF "$name"; then return 0; fi
  local log="$logs/$(echo "$name" | tr ' A-Z' '-a-z').log"
  local start=$SECONDS
  bash -c "$*" > "$log" 2>&1
  local code=$?
  rows+=("| $name | $code | $((SECONDS - start))s |")
  if [ $code -ne 0 ]; then
    failed=1
    echo "FAIL $name (exit $code), last lines of $log:"
    tail -20 "$log"
    # A browser suite prints its measures after its summary, so the tests that failed are listed here on their own.
    grep -E '^[[:space:]]+([0-9]+ (failed|flaky)$|\[[^]]+\] › )' "$log" | sort -u | head -80
    first_errors "$log"
  else
    echo "ok   $name"
  fi
}

mode=gate
title=""
while [ $# -gt 0 ]; do
  case "$1" in
    --browser) mode=--browser; shift ;;
    --title) title="${2:?--title needs the title}"; shift 2 ;;
    --only) only+=("${2:?--only needs a step name}"); shift 2 ;;
    *) echo "Unknown option $1: scripts/ci.sh [--browser] [--title \"type(scope): summary\"] [--only \"<step>\"]..."; exit 2 ;;
  esac
done

step "Node 26" 'node --version | grep -q "^v26\."'
step "Install" 'npm ci --prefix lathe && npm ci --prefix app && npm ci --prefix desktop && npm ci --prefix examples/tool-library'
if [ "$mode" = "--browser" ]; then
step "Install Chromium" 'cd app && npx playwright install --with-deps chromium'
step "Stability suite" 'npm --prefix app run test:stability'
step "Accessibility suite" 'npm --prefix app run test:a11y'
step "Phone suite" 'npm --prefix app run test:mobile'

else
if [ -n "$title" ]; then
  export SQUASH_TITLE="$title"
  step "Squash title" 'node lathe/scripts/check-commits.ts --title "$SQUASH_TITLE"'
else
  echo "note Squash title not checked: pass --title \"type(scope): summary\" to check the title the change lands on main with."
fi
# On a branch: every commit it adds to main names its work item and is signed off, and a work item's branch is
# wi/<work item id> (check-commits.ts). A merge batch's branch, batch/<batch id>, is the merge queue's: only its commits
# are checked. On main, or a detached HEAD with no branch to read, there is nothing to check.
branch=$(git rev-parse --abbrev-ref HEAD)
base=origin/main
git rev-parse --quiet --verify "$base" > /dev/null || base=main
export BRANCH="$branch" BASE="$base"
case "$branch" in
  main|HEAD) echo "note Commits not checked: on $branch, not on a work item's or a batch's branch." ;;
  batch/*) step "Commits" 'node lathe/scripts/check-commits.ts --range "$BASE...HEAD"' ;;
  *) step "Commits" 'node lathe/scripts/check-commits.ts --branch "$BRANCH" && node lathe/scripts/check-commits.ts --range "$BASE...HEAD"' ;;
esac
step "Lathe types" 'npm --prefix lathe run typecheck'
step "App types" 'cd app && npx tsc --noEmit'
step "Desktop types" 'npm --prefix desktop run typecheck'
step "Tool Library types" 'npm --prefix examples/tool-library run typecheck'
step "Knip" 'npm --prefix lathe run knip && npm --prefix app run knip && npm --prefix desktop run knip'
step "Lathe tests" 'npm --prefix lathe test'
step "App tests" 'npm --prefix app test'
step "Desktop tests" 'npm --prefix desktop test'
step "Tool Library tests" 'npm --prefix examples/tool-library test'
step "lathe check" 'npm --prefix lathe run check'
fi
{
  echo "# $([ "$mode" = "--browser" ] && echo "Browser batch" || echo "Local checks") of $(git rev-parse HEAD)"
  echo
  echo "Branch: $(git rev-parse --abbrev-ref HEAD). Result: $([ $failed -eq 0 ] && echo PASSED || echo FAILED)."
  echo
  echo "| Step | Exit | Time |"
  echo "| --- | --- | --- |"
  printf '%s\n' "${rows[@]}"
} > "$result"
cat "$result"
exit $failed
