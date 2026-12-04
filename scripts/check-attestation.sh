#!/usr/bin/env bash
# Verify batch: checks that a commit's tree has a signed pass, CI's only required check. It follows the work tracker's
# attestation contract (sdlc.attestation/1): it fetches the attestations stored for this repo and tree, then verifies
# each one offline, trusting none of the summary fields beside it. A pass counts when
#   - its DSSE v1 envelope is signed, over the pre-authentication encoding of its payload, by a published ed25519 key
#     (GET /v1/sdlc/signers, no auth) that was valid when the pass finished, and names that key's signer;
#   - its statement is for this repo and this exact tree (git rev-parse '<commit>^{tree}'), with outcome pass and scope
#     batch or local, and names the agent that ran it;
#   - its settings_digest is the sha256 of sdlc.yaml at that tree, and every check id in that sdlc.yaml passed.
# This is the contract's reference verifier. TODO: switch to `sdlc-verify` (a static binary attached to each Cockpit
# release) once it is published; it checks the same things.
# Usage:
#   scripts/check-attestation.sh [<commit>]     default HEAD
# In GitHub Actions it fetches with the job's OIDC token (audience cockpit-sdlc; the job needs id-token: write). It uses
# no secret and no repo variable. COCKPIT_URL overrides the work tracker's address. To verify an envelope already at
# hand (Conveyor's check-run output, or a test), SDLC_SIGNERS_FILE and SDLC_ATTESTATIONS_FILE name the two answers'
# JSON in place of fetching them.
# Exit: 0 a valid signed pass; 1 none; 2 the attestations or keys cannot be read. Either failure fails closed.
set -euo pipefail
commit="${1:-HEAD}"
cockpit="${COCKPIT_URL:-https://cockpit.jsksell.com}"
repo="${GITHUB_REPOSITORY:-$(git remote get-url origin | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')}"
tree=$(git rev-parse "$commit^{tree}")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git show "$commit:sdlc.yaml" > "$work/sdlc.yaml" 2> /dev/null || { echo "::error::$commit has no sdlc.yaml, so no check can be attested."; exit 1; }

if [ -n "${SDLC_SIGNERS_FILE:-}" ]; then
  cp "$SDLC_SIGNERS_FILE" "$work/signers.json"
else
  curl -fsS --max-time 30 "$cockpit/v1/sdlc/signers" -o "$work/signers.json" ||
    { echo "::error::Cannot read the signers' public keys from $cockpit/v1/sdlc/signers. Failing closed."; exit 2; }
fi
if [ -n "${SDLC_ATTESTATIONS_FILE:-}" ]; then
  cp "$SDLC_ATTESTATIONS_FILE" "$work/attestations.json"
else
  if [ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] || [ -z "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ]; then
    echo "::error::No GitHub OIDC token to read the attestations with: the job needs 'permissions: id-token: write'. Failing closed."
    exit 2
  fi
  oidc=$(curl -fsS --max-time 30 -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
    "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=cockpit-sdlc" | python3 -c 'import sys, json; print(json.load(sys.stdin)["value"])') ||
    { echo "::error::Cannot get a GitHub OIDC token. Failing closed."; exit 2; }
  curl -fsS --max-time 30 -G -H "Authorization: Bearer $oidc" "$cockpit/v1/sdlc/attestations" \
    --data-urlencode "repo=$repo" --data-urlencode "tree=$tree" --data-urlencode "outcome=pass" -o "$work/attestations.json" ||
    { echo "::error::Cannot read the attestations for tree $tree from $cockpit. Failing closed."; exit 2; }
fi

python3 - "$repo" "$tree" "$work" <<'PY'
import base64, hashlib, json, re, subprocess, sys
repo, tree, work = sys.argv[1:4]
settings = open(f"{work}/sdlc.yaml", "rb").read()
digest = "sha256:" + hashlib.sha256(settings).hexdigest()
want = set(re.findall(r"^\s*-\s*id:\s*([a-z0-9][a-z0-9-]*)\s*$", settings.decode(), re.M))
try:
    keys = {k["keyid"]: k for k in json.load(open(f"{work}/signers.json"))["signers"]}
    attestations = json.load(open(f"{work}/attestations.json"))["attestations"]
except (ValueError, KeyError, TypeError) as error:
    print(f"::error::The signers or attestations answer is not as the contract says ({error}). Failing closed.")
    sys.exit(2)

def pae(payload_type, body):
    """DSSE v1's pre-authentication encoding: what the signer signed."""
    return b"DSSEv1 %d %s %d %s" % (len(payload_type.encode()), payload_type.encode(), len(body), body)

def verified(key, message, signature):
    with open(f"{work}/k.pem", "w") as f: f.write(key["public_key_pem"])
    with open(f"{work}/m", "wb") as f: f.write(message)
    with open(f"{work}/s", "wb") as f: f.write(signature)
    return subprocess.run(["openssl", "pkeyutl", "-verify", "-pubin", "-inkey", f"{work}/k.pem", "-rawin",
                           "-in", f"{work}/m", "-sigfile", f"{work}/s"], capture_output=True).returncode == 0

def problem(attestation):
    """Why one stored attestation is no signed pass for this tree, or None when it is one."""
    envelope = attestation.get("envelope") or {}
    if envelope.get("payloadType") != "application/vnd.910.sdlc.attestation+json": return "its payload type is not an sdlc attestation"
    body = base64.b64decode(envelope.get("payload", ""))
    statement = json.loads(body)
    signers = [keys[s["keyid"]] for s in envelope.get("signatures", []) if s.get("keyid") in keys
               and verified(keys[s["keyid"]], pae(envelope["payloadType"], body), base64.b64decode(s.get("sig", "")))]
    if not signers: return "no signature verifies against a published key"
    key = signers[0]
    finished = statement.get("finished_at") or ""
    if key.get("alg", "ed25519") != "ed25519": return f"its key {key['keyid']} is not ed25519"
    if finished < (key.get("valid_from") or "") or (key.get("valid_to") and finished > key["valid_to"]): return f"its key {key['keyid']} was not valid at {finished}"
    if statement.get("schema") != "sdlc.attestation/1": return f"its schema is {statement.get('schema')}"
    if statement.get("signer") != key["signer"]: return f"it names the signer {statement.get('signer')}, signed by {key['signer']}"
    if statement.get("repo") != repo: return f"it is for the repo {statement.get('repo')}"
    if statement.get("tree") != tree: return f"it is for the tree {statement.get('tree')}"
    if statement.get("outcome") != "pass": return f"its outcome is {statement.get('outcome')}"
    if statement.get("scope") not in ("batch", "local"): return f"its scope is {statement.get('scope')}"
    if not statement.get("agent"): return "it names no agent"
    if statement.get("settings_digest") != digest: return "it was made under another sdlc.yaml"
    passed = {c["id"] for c in statement.get("checks", []) if c.get("result") == "pass"}
    if want - passed: return "these checks did not pass: " + ", ".join(sorted(want - passed))
    print(f"Signed pass for tree {tree}: {statement['scope']}, signed by {key['signer']} ({key['keyid']}) for {statement['agent']}, "
          f"work items {', '.join(statement.get('work_items', []))}, checks {', '.join(sorted(passed))}, finished {finished}")
    return None

reasons = []
for attestation in attestations:
    try:
        reason = problem(attestation)
    except (ValueError, KeyError, TypeError) as error:
        reason = f"it cannot be read ({error})"
    if reason is None: sys.exit(0)
    reasons.append(f"{attestation.get('id', '?')}: {reason}")
for reason in reasons: print(f"  not a pass: {reason}")
print(f"::error::No valid signed pass for tree {tree} of {repo}. Run sdlc_check on this exact tree (Check batch locally for a batch).")
sys.exit(1)
PY
