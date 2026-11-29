#!/usr/bin/env bash
# Behavioral test for verify_claims.py: builds a throwaway repo with a bug, a fix
# and a mutation, then checks every status the verifier can report, the digest
# pin, the time budget and the vendored vacuity block.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERIFY="$HERE/../verify_claims.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
unset OMAMA_CARD OMAMA_VERIFY_TIMEOUT

mkdir -p "$WORK/repo"
cd "$WORK/repo"
git init -q
git config user.email test@example.com
git config user.name test
printf 'def add(a, b):\n    return a - b\n' > calc.py
printf 'from calc import add\nassert add(2, 2) == 4\n' > test_calc.py
echo untouched > notes.txt
git add -A && git commit -qm base && git tag base
sed -i 's/a - b/a + b/' calc.py && git commit -qam fix

cat > "$WORK/mut.diff" <<'EOF'
--- a/calc.py
+++ b/calc.py
@@ -1,2 +1,2 @@
 def add(a, b):
-    return a + b
+    return a * b + 1
EOF

cat > "$WORK/claims.json" <<'EOF'
{"repo": "repo", "base": "base", "head": "HEAD",
 "claims": [
  {"id": "A1", "text": "Today add subtracts", "type": "current", "command": "python3 -c 'from calc import add; assert add(3, 1) == 2'", "expected": {"base": "pass"}, "observed": {"base": "pass"}},
  {"id": "A2", "text": "The test goes green only with the fix", "type": "changed", "command": "python3 test_calc.py", "expected": {"base": "fail", "head": "pass"}},
  {"id": "A3", "text": "The test guards add", "type": "guards", "command": "python3 test_calc.py", "mutation": "mut.diff", "expected": {"head": "pass", "mutant": "fail"}},
  {"id": "A4", "text": "notes.txt is untouched", "type": "untouched", "paths": ["notes.txt"]},
  {"id": "A5", "text": "We chose to fix instead of document", "type": "decision", "source": "conversation"},
  {"id": "A6", "text": "Vacuous command", "type": "other", "command": "pytest -q || true", "expected": {"head": "pass"}},
  {"id": "A7", "text": "Agent record disagrees", "type": "current", "command": "python3 -c 'from calc import add; assert add(3, 1) == 2'", "expected": {"base": "pass"}, "observed": {"base": "fail"}},
  {"id": "A8", "text": "Wrong expectation", "type": "other", "command": "python3 test_calc.py", "expected": {"base": "pass"}},
  {"id": "A9", "text": "Vacuous: a glued & runs echo last", "type": "other", "command": "python3 test_calc.py&echo ok", "expected": {"head": "pass"}},
  {"id": "A10", "text": "Vacuous: a group around true", "type": "other", "command": "{ true; }", "expected": {"head": "pass"}},
  {"id": "A11", "text": "Vacuous: true spelled with quotes", "type": "other", "command": "'tr'\"ue\"", "expected": {"head": "pass"}},
  {"id": "A12", "text": "Vacuous: printf cannot fail", "type": "other", "command": "python3 test_calc.py; printf ok", "expected": {"head": "pass"}},
  {"id": "A13", "text": "A pipe must not hide a failing base", "type": "preserved", "command": "python3 test_calc.py 2>&1 | tail -3", "expected": {"base": "pass", "head": "pass"}},
  {"id": "A14", "text": "A pipe under pipefail keeps the real status", "type": "preserved", "command": "set -o pipefail; python3 test_calc.py 2>&1 | tail -3", "expected": {"base": "pass", "head": "pass"}},
  {"id": "A15", "text": "A pipe whose status is read from PIPESTATUS", "type": "other", "command": "python3 -c 'raise SystemExit(4)' 2>&1 | tail -1; exit ${PIPESTATUS[0]}", "expected": {"head": "fail"}},
  {"id": "A16", "text": "|| is not a pipe", "type": "other", "command": "python3 test_calc.py || exit 3", "expected": {"head": "pass"}},
  {"id": "A17", "text": "|& is a pipe too: pipefail sees the failure", "type": "other", "command": "python3 -c 'raise SystemExit(2)' |& tail -1", "expected": {"head": "pass"}},
  {"id": "A18", "text": "Vacuous: a pipe in a nested shell is out of pipefail's reach", "type": "other", "command": "set -o pipefail; bash -c 'python3 test_calc.py | tail -1'", "expected": {"head": "pass"}},
  {"id": "A19", "text": "Shell variables expand in the claim's shell", "type": "other", "command": "s=3; exit $s", "expected": {"head": "fail"}}
 ]}
EOF

cd "$WORK"
set +e
out="$(python3 "$VERIFY" claims.json)"
code=$?
set -e
echo "$out"

fail=0
expect() {
  if ! grep -qE "^$1 +$2 " <<<"$out"; then
    echo "FAIL: expected $2 to be $1"
    fail=1
  fi
}
refused() { # refused <code> <stderr> <description>
  if [ "$rc" != 2 ] || ! grep -q "$1" <<<"$err"; then
    echo "FAIL: $2 (exit $rc, wanted 2 with $1)"
    fail=1
  fi
}
expect MATCH A1
expect MATCH A2
expect MATCH A3
expect MATCH A4
expect NOT-EXECUTABLE A5
expect VACUOUS A6
expect AGENT-DIVERGES A7
expect DIVERGES A8
expect VACUOUS A9
expect VACUOUS A10
expect VACUOUS A11
expect VACUOUS A12
# base fails; pipefail is in force, so tail's status cannot turn that into MATCH
expect DIVERGES A13
expect DIVERGES A14
expect MATCH A15
expect MATCH A16
expect DIVERGES A17
expect VACUOUS A18
expect MATCH A19   # fails under WSL bash, which Windows finds before PATH
[ "$code" = 1 ] || { echo "FAIL: exit code $code, expected 1"; fail=1; }
[ -z "$(git -C repo worktree list | sed 1d)" ] || { echo "FAIL: worktrees left behind"; fail=1; }
[ -z "$(git -C repo status --short)" ] || { echo "FAIL: repo left dirty"; fail=1; }
grep -q '"verdict": "DOES-NOT-MATCH"' claims.receipt.json || { echo "FAIL: receipt verdict"; fail=1; }

python3 - "$WORK/claims.json" <<'EOF'
import json, sys
m = json.load(open(sys.argv[1]))
m["claims"] = [c for c in m["claims"] if c["id"] in ("A1", "A2", "A3", "A4", "A5")]
json.dump(m, open(sys.argv[1], "w"))
EOF
python3 "$VERIFY" claims.json >/dev/null || { echo "FAIL: clean manifest should exit 0"; fail=1; }

echo '{"base": "base", "claims": [{"id": "X", "text": "t", "type": "nope"}]}' > bad.json
set +e; python3 "$VERIFY" bad.json 2>/dev/null; code=$?; set -e
[ "$code" = 2 ] || { echo "FAIL: invalid manifest should exit 2, got $code"; fail=1; }
set +e; python3 "$VERIFY" claims.json --only ZZ >/dev/null 2>&1; code=$?; set -e
[ "$code" = 2 ] || { echo "FAIL: --only with an unknown id should exit 2, got $code"; fail=1; }

# --- The vendored vacuity block is upstream's bytes, unchanged ---
block_sha() { # block_sha <file> <first-line prefix> <end-line prefix> <keep-first: 1|0>
  python3 - "$@" <<'EOF'
import hashlib, sys
path, begin, end, keep = sys.argv[1:5]
lines = open(path, encoding="utf-8").read().splitlines(keepends=True)
b = next(i for i, l in enumerate(lines) if l.startswith(begin))
e = next(i for i, l in enumerate(lines) if l.startswith(end))
block = lines[b if keep == "1" else b + 1:e]
while block and not block[-1].strip():
    block.pop()
print(hashlib.sha256("".join(block).encode()).hexdigest())
EOF
}
want="$(grep -oE '[0-9a-f]{64}' "$HERE/../VENDORED.md" | head -1)"
got="$(block_sha "$HERE/../omama_vacuity.py" "# --- BEGIN VENDORED BLOCK" "# --- END VENDORED BLOCK" 0)"
[ "$got" = "$want" ] || { echo "FAIL: the vendored vacuity block was edited ($got, VENDORED.md says $want)"; fail=1; }
if [ -n "${OMAMA_SRC:-}" ]; then
  up="$(block_sha "$OMAMA_SRC/work-order/validate_work_order.py" "# Vacuous first tokens" "class StrictLoader" 1)"
  [ "$up" = "$want" ] || echo "WARN: Omama's vacuity block changed upstream ($up); re-vendor it (see VENDORED.md)"
fi

# --- The pin: approved claims, patches and inputs cannot change afterwards ---
set +e; digest="$(python3 "$VERIFY" claims.json --digest 2>/dev/null)"; set -e
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || { echo "FAIL: --digest should print one sha256, got: ${digest:0:60}"; fail=1; }
python3 "$VERIFY" claims.json --pin "$digest" >/dev/null 2>&1 || { echo "FAIL: an unchanged manifest should pass its own pin"; fail=1; }
cp claims.json claims.approved
python3 - claims.json <<'EOF'
import json, sys
m = json.load(open(sys.argv[1]))
m["claims"] = [c for c in m["claims"] if c["id"] != "A2"]
json.dump(m, open(sys.argv[1], "w"))
EOF
set +e; err="$(python3 "$VERIFY" claims.json --pin "$digest" 2>&1 >/dev/null)"; rc=$?; set -e
refused MANIFEST-CHANGED "a claim dropped after approval"
cp claims.approved claims.json
cp mut.diff mut.approved
sed -i 's/a \* b + 1/a * b/' mut.diff
set +e; err="$(python3 "$VERIFY" claims.json --pin "$digest" 2>&1 >/dev/null)"; rc=$?; set -e
refused MANIFEST-CHANGED "a mutation patch edited after approval"
cp mut.approved mut.diff
echo 'HELPER = 1' > helper.py
python3 - claims.json <<'EOF'
import json, sys
m = json.load(open(sys.argv[1]))
m["inputs"] = ["helper.py"]
json.dump(m, open(sys.argv[1], "w"))
EOF
set +e; digest2="$(python3 "$VERIFY" claims.json --digest 2>/dev/null)"; set -e
[ "$digest2" != "$digest" ] || { echo "FAIL: a declared input should change the digest"; fail=1; }
echo 'HELPER = 2' > helper.py
set +e; err="$(python3 "$VERIFY" claims.json --pin "$digest2" 2>&1 >/dev/null)"; rc=$?; set -e
refused MANIFEST-CHANGED "a declared input edited after approval"
rm helper.py
set +e; err="$(python3 "$VERIFY" claims.json --digest 2>&1 >/dev/null)"; rc=$?; set -e
refused MANIFEST-ERROR "a declared input that is missing"
cp claims.approved claims.json

# --- A repository with an Omama card must say pinned or unpinned ---
touch repo/CARD.yaml
set +e; err="$(python3 "$VERIFY" claims.json 2>&1 >/dev/null)"; rc=$?; set -e
refused PIN-REQUIRED "a run in a carded repository without --pin or --unpinned"
python3 "$VERIFY" claims.json --pin "$digest" >/dev/null 2>&1 || { echo "FAIL: --pin should satisfy a carded repository"; fail=1; }
python3 "$VERIFY" claims.json --unpinned >/dev/null 2>&1 || { echo "FAIL: --unpinned should satisfy a carded repository"; fail=1; }
python3 - claims.receipt.json <<'EOF' || { echo "FAIL: a carded repository should default to the gate's 600s budget"; fail=1; }
import json, sys
budget = json.load(open(sys.argv[1])).get("budget") or {}
sys.exit(0 if budget.get("seconds") == 600 else 1)
EOF
rm repo/CARD.yaml
set +e; err="$(OMAMA_CARD=/nowhere/CARD.yaml python3 "$VERIFY" claims.json 2>&1 >/dev/null)"; rc=$?; set -e
refused PIN-REQUIRED "OMAMA_CARD set counts as a card"

# --- The budget: stop in time, report what did not run ---
cat > slow.json <<'EOF'
{"repo": "repo", "base": "base", "head": "HEAD", "claims": [
  {"id": "B1", "text": "quick", "type": "other", "command": "sleep 0.2 && python3 test_calc.py", "expected": {"head": "pass"}},
  {"id": "B2", "text": "slow, with a second command so bash keeps a child", "type": "other", "command": "sleep 20 && python3 test_calc.py", "expected": {"head": "pass"}},
  {"id": "B3", "text": "never reached", "type": "other", "command": "python3 test_calc.py", "expected": {"head": "pass"}}
]}
EOF
SECONDS=0
set +e; out="$(python3 "$VERIFY" slow.json --budget 4 2>&1)"; code=$?; set -e
took=$SECONDS
echo "$out"
[ "$code" = 1 ] || { echo "FAIL: a budget stop should exit 1, got $code"; fail=1; }
expect MATCH B1
expect NOT-RUN B2
expect NOT-RUN B3
[ "$took" -lt 12 ] || { echo "FAIL: the run took ${took}s against a 4s budget"; fail=1; }
set +e; out="$(OMAMA_VERIFY_TIMEOUT=4 python3 "$VERIFY" slow.json 2>&1)"; set -e
expect NOT-RUN B2
set +e; err="$(OMAMA_VERIFY_TIMEOUT=soon python3 "$VERIFY" slow.json 2>&1 >/dev/null)"; rc=$?; set -e
refused BAD-BUDGET "a malformed OMAMA_VERIFY_TIMEOUT"
[ -z "$(git -C repo worktree list | sed 1d)" ] || { echo "FAIL: worktrees left behind after a budget stop"; fail=1; }

# --- Claim-type contracts: a typed claim declares exactly its contract ---
contract_bad() { # contract_bad <description> <claim json>
  printf '{"repo": "repo", "base": "base", "head": "HEAD", "claims": [%s]}\n' "$2" > contract.json
  set +e; err="$(python3 "$VERIFY" contract.json --no-receipt 2>&1 >/dev/null)"; rc=$?; set -e
  if [ "$rc" != 2 ] || ! grep -q "MANIFEST-ERROR" <<<"$err"; then
    echo "FAIL: $1 should be refused as MANIFEST-ERROR (exit $rc: ${err:0:100})"; fail=1
  fi
}
C='"id": "X", "text": "t", "command": "python3 test_calc.py"'
contract_bad "changed without a base expectation" "{$C, \"type\": \"changed\", \"expected\": {\"head\": \"pass\"}}"
contract_bad "changed with a passing base" "{$C, \"type\": \"changed\", \"expected\": {\"base\": \"pass\", \"head\": \"pass\"}}"
contract_bad "preserved without a base expectation" "{$C, \"type\": \"preserved\", \"expected\": {\"head\": \"pass\"}}"
contract_bad "current failing on base" "{$C, \"type\": \"current\", \"expected\": {\"base\": \"fail\"}}"
contract_bad "current with an extra head expectation" "{$C, \"type\": \"current\", \"expected\": {\"base\": \"pass\", \"head\": \"pass\"}}"
contract_bad "guards without a mutant expectation" "{$C, \"type\": \"guards\", \"mutation\": \"mut.diff\", \"expected\": {\"head\": \"pass\"}}"
contract_bad "guards with a passing mutant" "{$C, \"type\": \"guards\", \"mutation\": \"mut.diff\", \"expected\": {\"head\": \"pass\", \"mutant\": \"pass\"}}"
contract_bad "guards without a mutation patch" "{$C, \"type\": \"guards\", \"expected\": {\"head\": \"pass\", \"mutant\": \"fail\"}}"
contract_bad "a mutation patch with no mutant expectation" "{$C, \"type\": \"other\", \"mutation\": \"mut.diff\", \"expected\": {\"head\": \"pass\"}}"
contract_bad "observed for a tree the claim does not run" "{$C, \"type\": \"other\", \"expected\": {\"head\": \"pass\"}, \"observed\": {\"base\": \"pass\"}}"

# --- Isolation: every claim runs on a clean tree, whatever ran before it ---
mkrepo() { # mkrepo <dir>: correct add, its test, and helpers that rewrite calc.py
  mkdir -p "$1"; git -C "$1" init -q
  git -C "$1" config user.email test@example.com; git -C "$1" config user.name test
  git -C "$1" config core.autocrlf false
  printf 'def add(a, b):\n    return a + b\n' > "$1/calc.py"
  printf 'from calc import add\nassert add(2, 2) == 4\n' > "$1/test_calc.py"
  printf "open('calc.py', 'w', newline='').write('def add(a, b):\\\\n    return 0\\\\n')\n" > "$1/clobber.py"
  printf "p = 'calc.py'\nt = open(p, newline='').read()\nu = t.replace('a * b + 1', 'a * b + 2')\nif u != t:\n    open(p, 'w', newline='').write(u)\n" > "$1/rewrite.py"
  printf '__pycache__/\n*.log\n' > "$1/.gitignore"
  git -C "$1" add -A; git -C "$1" commit -qm base
}
mkrepo iso
K1='{"id": "K1", "text": "a command that rewrites calc.py on base", "type": "other", "command": "python3 clobber.py", "expected": {"base": "pass"}}'
K2='{"id": "K2", "text": "red on base, green on head", "type": "changed", "command": "python3 test_calc.py", "expected": {"base": "fail", "head": "pass"}}'
for order in "$K1, $K2" "$K2, $K1"; do
  printf '{"repo": "iso", "base": "HEAD", "head": "HEAD", "claims": [%s]}\n' "$order" > iso.json
  set +e; out="$(python3 "$VERIFY" iso.json --no-receipt 2>&1)"; set -e
  # base == head and the code is correct, so K2 cannot be red on base: it must diverge in either order
  expect DIVERGES K2
done
[ -z "$(git -C iso worktree list | sed 1d)" ] || { echo "FAIL: isolation left worktrees behind"; fail=1; }
[ -z "$(git -C iso status --porcelain)" ] || { echo "FAIL: isolation changed the repository's checkout"; fail=1; }

# --- head WORKTREE: a mutation never reaches the live checkout ---
mkrepo wt
cat > "$WORK/mut-wt.diff" <<'EOF'
--- a/calc.py
+++ b/calc.py
@@ -1,2 +1,2 @@
 def add(a, b):
-    return a + b
+    return a * b + 1
EOF
cat > wt.json <<'EOF'
{"repo": "wt", "base": "HEAD", "head": "WORKTREE", "claims": [
 {"id": "G1", "text": "the test guards add, and rewrites the patched line", "type": "guards", "mutation": "mut-wt.diff",
  "command": "python3 test_calc.py; s=$?; python3 rewrite.py; exit $s", "expected": {"head": "pass", "mutant": "fail"}}]}
EOF
before="$(git -C wt status --porcelain; sha256sum wt/calc.py)"
set +e; out="$(python3 "$VERIFY" wt.json --no-receipt 2>&1)"; set -e
expect MATCH G1
after="$(git -C wt status --porcelain; sha256sum wt/calc.py)"
[ "$before" = "$after" ] || { echo "FAIL: a WORKTREE mutation changed the live checkout: $after"; fail=1; }
[ -z "$(git -C wt worktree list | sed 1d)" ] || { echo "FAIL: WORKTREE mutation left worktrees behind"; fail=1; }

# --- head WORKTREE: the evaluated state includes untracked files, not ignored ones ---
cat > wtu.json <<'EOF'
{"repo": "wt", "base": "HEAD", "head": "WORKTREE", "claims": [
 {"id": "U1", "text": "new.py is untouched", "type": "untouched", "paths": ["new.py"]},
 {"id": "U2", "text": "calc.py is untouched", "type": "untouched", "paths": ["calc.py"]},
 {"id": "U3", "text": "the untracked file is in the evaluated tree", "type": "other", "command": "python3 new.py", "expected": {"head": "pass"}}]}
EOF
receipt_field() { python3 -c "import json,sys; r=json.load(open(sys.argv[1])); print(eval(sys.argv[2], {}, {'r': r}))" wtu.receipt.json "$1"; }
set +e; python3 "$VERIFY" wtu.json >/dev/null 2>&1; set -e
clean_hash="$(receipt_field "r['diff_sha256']")"
echo 'print("added")' > wt/new.py
set +e; out="$(python3 "$VERIFY" wtu.json 2>&1)"; set -e
expect DIVERGES U1
expect MATCH U2
expect MATCH U3
added_hash="$(receipt_field "r['diff_sha256']")"
[ "$clean_hash" != "$added_hash" ] || { echo "FAIL: an untracked file did not change the diff hash"; fail=1; }
[ "$(receipt_field "r['head_source']")" = "working-tree-snapshot" ] || { echo "FAIL: the receipt should say it evaluated a working-tree snapshot"; fail=1; }
echo noise > wt/debug.log
set +e; python3 "$VERIFY" wtu.json >/dev/null 2>&1; set -e
[ "$(receipt_field "r['diff_sha256']")" = "$added_hash" ] || { echo "FAIL: an ignored file changed the diff hash"; fail=1; }
[ "$(git -C wt status --porcelain)" = "?? new.py" ] || { echo "FAIL: the snapshot touched the live index or files: $(git -C wt status --porcelain)"; fail=1; }
rm wt/new.py wt/debug.log

# --- A failed cleanup is never a successful verification (POSIX permissions) ---
if [ "$(uname -o 2>/dev/null)" = "Msys" ] || [ "$(id -u 2>/dev/null)" = 0 ]; then
  echo "SKIP: cleanup-failure case needs POSIX permissions and a non-root user"
else
  cat > lock.json <<'EOF'
{"repo": "iso", "base": "HEAD", "head": "HEAD", "claims": [
 {"id": "L1", "text": "leaves a directory nobody can delete", "type": "other", "command": "mkdir -p locked && touch locked/f && chmod 555 locked", "expected": {"head": "pass"}}]}
EOF
  set +e; out="$(python3 "$VERIFY" lock.json --no-receipt 2>&1)"; code=$?; set -e
  expect ERROR L1
  [ "$code" = 1 ] || { echo "FAIL: a failed cleanup should exit 1, got $code"; fail=1; }
  for d in $(git -C iso worktree list --porcelain | awk '/^worktree /{print $2}' | sed 1d); do
    chmod -R u+w "$d"; rm -rf "$d"
  done
  git -C iso worktree prune
fi

# --- --only is a partial run: it can never pass as a verification of the manifest ---
python3 - "$WORK/claims.json" <<'EOF'
import json, sys
m = json.load(open(sys.argv[1]))
m["claims"] = [c for c in m["claims"] if c["id"] in ("A1", "A2", "A3", "A4", "A5")]
json.dump(m, open(sys.argv[1], "w"))
EOF
set +e; python3 "$VERIFY" claims.json >/dev/null 2>&1; code=$?; set -e
[ "$code" = 0 ] || { echo "FAIL: the complete clean manifest should exit 0, got $code"; fail=1; }
python3 - claims.receipt.json <<'EOF' || { echo "FAIL: a complete run should record complete coverage"; fail=1; }
import json, sys
cov = json.load(open(sys.argv[1])).get("coverage") or {}
sys.exit(0 if cov.get("complete") is True and cov.get("omitted") == [] else 1)
EOF
set +e; out="$(python3 "$VERIFY" claims.json --only A1,A2 2>&1)"; code=$?; set -e
[ "$code" = 3 ] || { echo "FAIL: a matching --only subset should exit 3 (partial), got $code"; fail=1; }
python3 - claims.receipt.json <<'EOF' || { echo "FAIL: a --only receipt should say PARTIAL-MATCH and list the omitted claims"; fail=1; }
import json, sys
r = json.load(open(sys.argv[1]))
cov = r.get("coverage") or {}
ok = (r["verdict"] == "PARTIAL-MATCH" and cov.get("complete") is False
      and cov.get("selected") == ["A1", "A2"] and cov.get("omitted") == ["A3", "A4", "A5"])
sys.exit(0 if ok else 1)
EOF

# --- head WORKTREE: state the snapshot cannot represent is refused, never certified ---
mkrepo subsrc
mkrepo parent
git -C parent -c protocol.file.allow=always submodule add -q "$WORK/subsrc" lib
git -C parent commit -qm "add lib"
cat > sub.json <<'EOF'
{"repo": "parent", "base": "HEAD", "head": "WORKTREE", "claims": [
 {"id": "S1", "text": "lib is untouched", "type": "untouched", "paths": ["lib"]}]}
EOF
not_certified() { # not_certified <description>: the run must not exit 0 nor print MATCH S1
  set +e; out="$(python3 "$VERIFY" sub.json --no-receipt 2>&1)"; code=$?; set -e
  if [ "$code" = 0 ] || grep -qE "^MATCH +S1 " <<<"$out"; then echo "FAIL: $1 was certified (exit $code)"; fail=1; fi
}
echo dirty >> parent/lib/calc.py
not_certified "a tracked change inside a submodule"
git -C parent/lib checkout -q -- calc.py
echo 'x = 1' > parent/lib/extra.py
not_certified "an untracked file inside a submodule"
rm parent/lib/extra.py
mkrepo parent/nested
sed -i 's/"paths": \["lib"\]/"paths": ["nested"]/' sub.json
not_certified "an untracked nested repository"
rm -rf parent/nested
# git status lists only `? packages/`, so the repository below it must be found in the snapshot itself
mkdir parent/packages
mkrepo parent/packages/child
sed -i 's/"paths": \["nested"\]/"paths": ["lib"]/' sub.json
not_certified "an untracked repository below an untracked directory"
grep -q "UNSUPPORTED-WORKTREE: .*packages/child" <<<"$out" && [ "$code" = 2 ] \
  || { echo "FAIL: a repository below an untracked directory should be UNSUPPORTED-WORKTREE, exit 2 (exit $code)"; fail=1; }
rm -rf parent/packages

# --- One claim on the head of `repo`, with its own setup ---
one_claim() { # one_claim <status> <description> <setup> <command> <expected head>
  python3 - "$3" "$4" "$5" > one.json <<'EOF'
import json, sys
setup, command, expected = sys.argv[1:4]
print(json.dumps({"repo": "repo", "base": "base", "head": "HEAD", "setup": setup,
                  "claims": [{"id": "Q1", "text": "t", "type": "other", "command": command,
                              "expected": {"head": expected}}]}))
EOF
  set +e; out="$(python3 "$VERIFY" one.json --no-receipt 2>&1)"; set -e
  grep -qE "^$1 +Q1 " <<<"$out" || { echo "FAIL: $2 should be $1: $(grep -E ' Q1 ' <<<"$out")"; fail=1; }
}

# --- Pipelines: pipefail is in force for every command; what it cannot reach is VACUOUS ---
one_claim MATCH "a failing pipe, expected to fail" "" 'false | cat' fail
one_claim DIVERGES "a failing pipe, expected to pass" "" 'false | cat' pass
one_claim DIVERGES "a quoted # before the pipe" "" "python3 -c 'import sys; sys.exit(1) # explain' | cat" pass
one_claim DIVERGES "pipefail set only in a subshell" "" '(set -o pipefail); false | cat' pass
one_claim DIVERGES "pipefail set only in a nested shell" "" "bash -c 'set -o pipefail; false' | cat" pass
one_claim DIVERGES "an exit \${PIPESTATUS} inside quotes" "" 'false | test -n "; exit ${PIPESTATUS[0]}"' pass
one_claim DIVERGES "pipefail only in a setup comment" '# set -o pipefail' 'false | cat' pass
one_claim DIVERGES "PIPESTATUS only in a comment" "" 'false | cat # PIPESTATUS' pass
one_claim DIVERGES "setup turning pipefail off" 'set +o pipefail' 'false | cat' pass
one_claim VACUOUS "pipefail turned off before the pipe" "" 'set +o pipefail; false | cat' pass
one_claim VACUOUS "pipefail turned on, then off again" "" 'set -o pipefail; set +o pipefail; false | cat' pass
one_claim VACUOUS "pipefail turned off inside a subshell" "" 'set -o pipefail; (set +o pipefail; false | cat)' pass
one_claim VACUOUS "a pipe in a nested shell" "" "set -o pipefail; bash -c 'false | cat'" pass
one_claim VACUOUS "a pipe in a heredoc fed to a shell" "" $'set -o pipefail\nbash <<\'EOF\'\nfalse | cat\nEOF' pass
one_claim VACUOUS "an escaped pipe" "" 'set -o pipefail; bash -c false\|cat' pass
one_claim MATCH "pipefail set in setup" 'set -euo pipefail' 'false | cat' fail
one_claim MATCH "pipefail set with separate flags" "" 'set -e -o pipefail; false | cat' fail
one_claim MATCH "a pipe status read from PIPESTATUS" "" 'false | cat; exit ${PIPESTATUS[0]}' fail

# --- setup: it must finish and succeed, and it cannot decide the command's status ---
one_claim ERROR "a setup whose && list fails" 'cd /nowhere-chiron-test && export READY=1' 'python3 test_calc.py' pass
one_claim ERROR "a setup that exits before the command" 'exit 0' 'false' pass
grep -q "setup did not finish" <<<"$out" || { echo "FAIL: a setup that exits early should say it did not finish"; fail=1; }
one_claim DIVERGES "a setup EXIT trap rewriting the status" "trap 'exit 0' EXIT" 'false' pass
one_claim MATCH "a setup that works reaches the command" 'export READY=1' 'test "$READY" = 1' pass
one_claim MATCH "set -e from setup still stops the command" 'set -e' 'false; python3 test_calc.py' fail

# --- Output without a trailing newline cannot swallow the verifier's own markers ---
NONL="python3 -c 'import sys; sys.stderr.write(\"progress\")"
one_claim MATCH "stderr without a newline, passing" "" "$NONL'" pass
one_claim MATCH "stderr without a newline, failing" "" "$NONL; sys.exit(7)'" fail
one_claim MATCH "stderr with a newline" "" "python3 -c 'import sys; sys.stderr.write(\"progress\\n\")'" pass
one_claim ERROR "a failing setup whose stderr has no newline" "$NONL'; false" 'python3 test_calc.py' pass
grep -q "setup failed before the command ran: .*progress" <<<"$out" \
  || { echo "FAIL: a failing setup's last output was lost: $(grep -E ' Q1 ' <<<"$out")"; fail=1; }

# --- setup that fails is an error, not a silent prefix ---
cat > setup.json <<'EOF'
{"repo": "repo", "base": "base", "head": "HEAD", "setup": "cd /nowhere-chiron-test; cd ..", "claims": [
 {"id": "E1", "text": "expects a failure", "type": "other", "command": "python3 test_calc.py", "expected": {"head": "fail"}},
 {"id": "E2", "text": "expects a pass", "type": "other", "command": "python3 test_calc.py", "expected": {"head": "pass"}}]}
EOF
set +e; out="$(python3 "$VERIFY" setup.json --no-receipt 2>&1)"; code=$?; set -e
expect ERROR E1
expect ERROR E2
[ "$code" = 1 ] || { echo "FAIL: a failed setup should exit 1, got $code"; fail=1; }

# --- A worktree that cannot be prepared is an error, and leaves nothing registered (POSIX symlinks) ---
if [ "$(uname -o 2>/dev/null)" = "Msys" ]; then
  echo "SKIP: link-failure case needs POSIX symlinks"
else
  mkrepo lnk
  ln -s vendor lnk/modules
  printf 'vendor/\n' >> lnk/.gitignore
  git -C lnk add -A; git -C lnk commit -qm "modules links to vendor"
  mkdir lnk/vendor
  cat > lnk.json <<'EOF'
{"repo": "lnk", "base": "HEAD", "head": "HEAD", "links": ["modules"], "claims": [
 {"id": "N1", "text": "needs the link", "type": "other", "command": "python3 test_calc.py", "expected": {"head": "pass"}}]}
EOF
  set +e; out="$(python3 "$VERIFY" lnk.json --no-receipt 2>&1)"; code=$?; set -e
  expect ERROR N1
  grep -q "Traceback" <<<"$out" && { echo "FAIL: a link failure crashed the verifier"; fail=1; }
  [ "$(git -C lnk worktree list --porcelain | grep -c '^worktree ')" = 1 ] || { echo "FAIL: a link failure left a worktree registered"; fail=1; }
  [ "$code" = 1 ] || { echo "FAIL: a link failure should exit 1, got $code"; fail=1; }
fi

# --- Windows: a command that cannot be contained in a job object never runs ---
if [ "$(uname -o 2>/dev/null)" = "Msys" ]; then
  mkdir -p jobcase
  set +e
  python3 - "$HERE/.." "$(cd jobcase && pwd -W)" <<'EOF'
import ctypes, os, sys, time
sys.dont_write_bytecode = True
real = ctypes.WinDLL
class NoAssign:  # kernel32 whose AssignProcessToJobObject always fails
    def __init__(self, dll): self.dll = dll
    def __getattr__(self, name):
        return (lambda *a: 0) if name == "AssignProcessToJobObject" else getattr(self.dll, name)
ctypes.WinDLL = lambda name, *a, **k: NoAssign(real(name, *a, **k)) if name.lower().startswith("kernel32") else real(name, *a, **k)
sys.path.insert(0, sys.argv[1])
import verify_claims as v
cwd = sys.argv[2]
try:
    # the marker is written by a child process, which outlives a parent-only kill
    result = v.run("bash -c 'sleep 2 && echo late > marker.txt'", cwd, "", 0.5, v.find_bash())
except Exception as e:
    result = ("raised", type(e).__name__)
time.sleep(3)
ran = os.path.exists(os.path.join(cwd, "marker.txt"))
print("result", result, "marker", ran)
sys.exit(1 if ran or (result[0] == 0) else 0)
EOF
  rc=$?; set -e
  [ "$rc" = 0 ] || { echo "FAIL: a command outside its job object ran on after the timeout"; fail=1; }
else
  echo "SKIP: job-object case is Windows-only"
fi

[ "$fail" = 0 ] && echo "ALL PASS"
exit "$fail"
