#!/usr/bin/env bash
# Illustrative demo: builds a tiny shop repository (a bug, then a fix) and runs
# the verifier on the claims of a constructed Chiron run. Nothing here comes from
# a real run; see README.md next to this file for the walkthrough.
#
# Usage: bash examples/demo/run.sh [workdir]   (default: a temporary directory)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERIFY="$HERE/../../plugins/chiron/scripts/verify_claims.py"
if [ $# -gt 0 ]; then WORK="$1"; mkdir -p "$WORK"; else WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT; fi

mkdir -p "$WORK/shop"
cd "$WORK/shop"
git init -q
git config user.email demo@example.com
git config user.name demo
git config core.autocrlf false

# --- base: the shop as the ticket found it ---
cat > config.py <<'EOF'
FREE_SHIPPING_FROM = 100.00
SHIPPING = 9.90
EOF
cat > shop.py <<'EOF'
from config import FREE_SHIPPING_FROM, SHIPPING


def order_total(prices):
    total = 0.0
    for price in prices:
        total += price
    return total


def shipping(prices):
    return 0.0 if order_total(prices) >= FREE_SHIPPING_FROM else SHIPPING
EOF
cat > test_threshold.py <<'EOF'
from shop import shipping

assert shipping([100.00]) == 0.0, "an order of exactly 100.00 ships free"
assert shipping([99.99]) == 9.90, "an order under 100.00 pays shipping"
EOF
git add -A && git commit -qm "shop" && git tag base

# --- head: the fix the human chose (sum in integer cents) ---
cat > shop.py <<'EOF'
from config import FREE_SHIPPING_FROM, SHIPPING


def order_total_cents(prices):
    return sum(round(price * 100) for price in prices)


def shipping(prices):
    return 0.0 if order_total_cents(prices) >= round(FREE_SHIPPING_FROM * 100) else SHIPPING
EOF
cat > "$WORK/test_cents.py" <<'EOF'
from shop import shipping

# ten items that add up to 100.00 on paper
assert shipping([10.10] * 9 + [9.10]) == 0.0, "a 100.00 order in ten items ships free"
EOF
cp "$WORK/test_cents.py" test_cents.py
git add -A && git commit -qm "sum order totals in cents"

# --- files outside the repository that the claims read ---
cat > "$WORK/repro_ten_items.py" <<'EOF'
from shop import shipping

# today's wrong behavior: a 100.00 order in ten items is charged shipping
assert shipping([10.10] * 9 + [9.10]) == 9.90
EOF
cat > "$WORK/mut-float-total.diff" <<'EOF'
--- a/shop.py
+++ b/shop.py
@@ -2,7 +2,10 @@ from config import FREE_SHIPPING_FROM, SHIPPING


 def order_total_cents(prices):
-    return sum(round(price * 100) for price in prices)
+    total = 0.0
+    for price in prices:
+        total += price
+    return int(total * 100)


 def shipping(prices):
EOF

cat > "$WORK/claims.json" <<EOF
{"repo": "shop", "base": "base", "head": "HEAD",
 "setup": "export DEMO='$WORK'",
 "inputs": ["repro_ten_items.py", "test_cents.py"],
 "claims": [
  {"id": "A1", "type": "current", "text": "Today, a 100.00 order in ten items is charged shipping",
   "command": "cp \"\$DEMO/repro_ten_items.py\" . && python3 repro_ten_items.py",
   "expected": {"base": "pass"}, "observed": {"base": "pass"}},
  {"id": "A2", "type": "current", "text": "Today, the threshold already includes 100.00 (the ticket blamed the comparison)",
   "command": "python3 test_threshold.py",
   "expected": {"base": "pass"}, "observed": {"base": "pass"}},
  {"id": "A3", "type": "current", "text": "Today, the ten prices add up to just under 100 as floats",
   "command": "python3 -c 'from shop import order_total; assert order_total([10.10] * 9 + [9.10]) < 100'",
   "expected": {"base": "pass"}, "observed": {"base": "pass"}},
  {"id": "A4", "type": "changed", "text": "With the fix, the ten-item order ships free",
   "command": "cp \"\$DEMO/test_cents.py\" test_cents.py && python3 test_cents.py",
   "expected": {"base": "fail", "head": "pass"}, "observed": {"base": "fail", "head": "pass"}},
  {"id": "A5", "type": "preserved", "text": "Orders under 100.00 still pay shipping, and 100.00 still ships free",
   "command": "python3 test_threshold.py",
   "expected": {"base": "pass", "head": "pass"}},
  {"id": "A6", "type": "guards", "text": "The cents test fails if totals go back to floats",
   "command": "python3 test_cents.py", "mutation": "mut-float-total.diff",
   "expected": {"head": "pass", "mutant": "fail"}},
  {"id": "A7", "type": "untouched", "text": "The threshold itself did not change", "paths": ["config.py"]},
  {"id": "D1", "type": "decision", "text": "Sum in integer cents rather than lower the threshold to 99.99",
   "source": "illustrative: the human's decision in examples/demo/README.md, step 3"},
  {"id": "R1", "type": "risk", "text": "Other totals in the codebase may still add floats",
   "how_to_observe": "grep -rn 'total += ' . (the demo repo has none left; a real one may)"}
 ]}
EOF

cd "$WORK"
python3 "$VERIFY" claims.json
