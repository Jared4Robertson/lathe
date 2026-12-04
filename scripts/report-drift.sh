#!/usr/bin/env bash
# The nightly run's verdict (.github/workflows/nightly.yml): compares what the full local checks found on main's head in
# CI with the signed pass for that head's tree (scripts/check-attestation.sh). Drift is either
#   - a local check failed in CI though a pass was signed for the same tree, or
#   - main's head has no signed pass at all.
# It prints the verdict, adding it to $GITHUB_STEP_SUMMARY when set, and exits 1 on drift so the nightly run fails; the
# merge queue sees the failed run and tells the owner on duty. It files nothing itself and uses no secret. Usage:
#   GATE_OUTCOME=success|failure scripts/report-drift.sh
# GATE_OUTCOME is the outcome of scripts/ci.sh, as the workflow's step reports it. The browser batch is not compared:
# a signed pass never runs it, and it never gates.
# Exit: 0 no drift; 1 drift; 2 the signed pass cannot be checked, so drift is unknown (it fails closed).
set -u
cd "$(dirname "$0")/.."
gate="${GATE_OUTCOME:?set GATE_OUTCOME to the outcome of scripts/ci.sh}"
head=$(git rev-parse HEAD)
tree=$(git rev-parse 'HEAD^{tree}')

attestation=$(scripts/check-attestation.sh "$head" 2>&1)
signed=$?
drift=""
case "$signed" in
  0) [ "$gate" = success ] || drift="The local checks failed in CI ($gate) though a pass was signed for this tree: the signed pass and CI disagree." ;;
  1) drift="Main's head has no valid signed pass: it reached main without one." ;;
esac

{
  echo "## Nightly drift check of $head"
  echo
  echo "Tree $tree. Local checks in CI: $gate."
  echo
  echo '```'
  echo "$attestation"
  echo '```'
  echo
  if [ "$signed" -ge 2 ]; then
    echo "**Not checked**: the signed pass could not be read, so drift is unknown. Failing closed."
  elif [ -n "$drift" ]; then
    echo "**DRIFT.** $drift See ci-result.md and the logs in this run's artifact."
  else
    echo "No drift: CI agrees with the signed pass."
  fi
} | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"

[ "$signed" -ge 2 ] && exit 2
[ -n "$drift" ] && exit 1
exit 0
