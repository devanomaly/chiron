# Executable proofs

No factual claim in the start and end descriptions, or in a round consolidation, reaches the human without a proof. A proof is a **command** the human can run, the **expected outcome**, and the **outcome the agent observed**, pinned to the base and head SHAs.

A proof is executable, not necessarily deterministic. The verifier records one run of each command; a flaky test, the network, the clock or a shared database can give another outcome next time.

`$PLUGIN` below is the plugin root the skill resolved (`${CLAUDE_SKILL_DIR}/../..`).

## Claim types

| Type | Claims | Proof |
|---|---|---|
| `current` | "Today it works like this" | A characterization test or repro that **passes on base** and shows the current behavior |
| `changed` | "This changed" | A command **red on base and green on head** |
| `preserved` | "This still behaves the same" | A command that **passes on both** (a differential test) |
| `guards` | "This test protects X" | A mutation patch removing X: the test passes on head and **fails on the mutant** |
| `performance` | "Performance did not regress" | A query-count test with a budget independent of N |
| `untouched` | "I did not touch Y" | No difference between base and the evaluated head on paths Y. With `head: "WORKTREE"` that is the snapshot: untracked files count, ignored files do not |
| `decision` | "The human decided Z" | Source: the hub record or the human's message. Does not execute |
| `risk` | "Risk R remains" | How to observe it: the query, log, or metric that would show R happening. Does not execute |
| `other` | Any other executable claim | A command with its declared expectation |

The verifier enforces these contracts exactly: `current` expects base pass; `changed` base fail and head pass; `preserved` pass on both; `guards` head pass and mutant fail, with a `mutation` patch. A manifest that gives a typed claim any other expectation is refused (`MANIFEST-ERROR`). Use `other` for any other combination: it checks only what it declares. `performance` works the same way; the verifier does not check that its test really bounds anything. Whether a command actually proves its claim's text stays a human and skeptic judgment.

A claim with no possible proof goes into the text marked **unverified**. Recommendations and opinions are marked **recommendation** and stay out of the manifest.

## The manifest

`claims.json` in the run's working directory (the coordinator's scratchpad; with a hub, also mirrored into the `claims` collection). The full format is in the header of `$PLUGIN/scripts/verify_claims.py`. Example:

```json
{
  "repo": "/path/to/repo",
  "base": "origin/main",
  "head": "WORKTREE",
  "setup": "export DB_HOST=127.0.0.1; source \"$VENV/bin/activate\"",
  "links": ["node_modules"],
  "claims": [
    {"id": "A1", "type": "current",
     "text": "Today, an expired coupon still takes 10% off at checkout (100 -> 90)",
     "command": "pytest tests/chiron/test_repro_expired_coupon.py -q",
     "expected": {"base": "pass"}, "observed": {"base": "pass"}},
    {"id": "A2", "type": "changed",
     "text": "With the fix, an expired coupon is refused with 422 and the total stays 100",
     "command": "pytest tests/checkout/test_coupon_expiry.py -q",
     "expected": {"base": "fail", "head": "pass"}},
    {"id": "A3", "type": "guards",
     "text": "The 422 test guards the expiry check",
     "command": "pytest tests/checkout/test_coupon_expiry.py -q",
     "mutation": "mutations/a3-drop-expiry-check.diff",
     "expected": {"head": "pass", "mutant": "fail"}}
  ]
}
```

Writing rules:

- **`observed` is filled in by the agent that ran the command.** The verifier compares it with what it gets now and reports `AGENT-DIVERGES` on mismatch.
- **A command that cannot fail is rejected**: status `VACUOUS`. The check is Omama's, vendored in `scripts/omama_vacuity.py`, so it also catches `pytest -q&echo ok`, `{ true; }` and `'tr'"ue"`. Chiron adds `printf`, and pipes that `pipefail` cannot reach. Every command runs with `pipefail` on, so `pytest -q | tail -3` fails when pytest fails, with no guard of your own. A command is `VACUOUS` when it may turn `pipefail` off (`set +o pipefail`, any `+o` flag, or `pipefail` named anywhere except in `set -o pipefail`), or when it has a `|` that is quoted, escaped or after a heredoc: that `|` is data, often for another shell (`bash -c 'a | b'`), which does not inherit `pipefail`. So `grep -E 'a|b'` is rejected too; write `grep -e a -e b`. Only a command's last statement decides its status: `pytest; x=1` passes, and no check catches it.
- A test written only to prove current behavior (a repro) must exist in both trees. If it lives only in the scratchpad, the command copies it into the tree before running (each tree is disposable) and the file goes in `inputs`.
- **Every file outside the repository that a command reads goes in `inputs`** (a scratchpad repro, a fixture), relative to the manifest. Mutation patches are covered without listing them. Both are part of the digest.
- **Keep the manifest outside the repository** (the scratchpad). The verifier writes its receipt next to it, and under Omama's gate a new file in the tree is an `UNEXPECTED-CHANGE`.
- `setup` resolves the worktrees' environment. It must run to its end with status 0: if a command in it fails, its last statement fails, or it exits early, the claim is `ERROR` (setup failed), not a pass or a fail. A broken environment never decides a claim. Bash runs on past a failure on the left of `&&` or `||` (or in a condition) that is not the last statement, so that one is not seen; and a final `[ -f .env ] && . .env` is an `ERROR` when the file is missing, so write conditions as `if`. The command runs after `setup` in a subshell, and its own status is the outcome: an `exit` or an EXIT trap in `setup` cannot change it. `setup` is still trusted code: it can redefine what a command calls. For a Python project with a managed virtualenv, activate the main checkout's environment (compute its path first). For a Node project, use `links: ["node_modules"]`.
- **Each command runs in a fresh worktree of its tree**, and a mutation is applied to its own copy of head. Nothing a claim changes in the files reaches a later claim or your checkout; the receipt lists tracked files a command changed (`changed_tracked_files`). Files a claim generates do not carry over either: a build step goes in `setup`.
- **What is not isolated:** paths in `links` (they point into the main checkout), databases, services, caches outside the tree, and the network. Test databases are usually one per machine: the verifier runs everything sequentially, in manifest order. A claim that writes shared state can still affect later claims; reset it in `setup`.
- **`head: "WORKTREE"` evaluates a snapshot** of your working tree: HEAD, tracked changes, and untracked files that `.gitignore` does not exclude, committed into git's object store without touching your files, index or refs. Ignored files (a virtualenv, build output) are not in it; reach them through `setup` or `links`. It holds what `git add` would store, so clean filters and line-ending normalization apply. A working tree with changes or untracked files inside a submodule, or with an untracked nested repository at any depth, is refused (`UNSUPPORTED-WORKTREE`): the snapshot would record only a commit pointer for them. Commit those changes, or verify a committed head. The receipt names the snapshot commit, its tree and the paths it adds to HEAD.

## Run it

```bash
python3 "$PLUGIN/scripts/verify_claims.py" /abs/path/claims.json
python3 "$PLUGIN/scripts/verify_claims.py" /abs/path/claims.json --only A2,A3
python3 "$PLUGIN/scripts/verify_claims.py" /abs/path/claims.json --digest
python3 "$PLUGIN/scripts/verify_claims.py" /abs/path/claims.json --pin <digest>
```

It prints one line per claim (`MATCH`, `DIVERGES`, `AGENT-DIVERGES`, `VACUOUS`, `ERROR`, `NOT-RUN`, `NOT-EXECUTABLE`) and writes `claims.receipt.json` with base, head, the diff hash, the digest, the budget, and every run. It exits 0 only when every claim in the manifest ran and matched. It refuses to run, with exit 2, on `MANIFEST-ERROR`, `MANIFEST-CHANGED`, `PIN-REQUIRED`, `BAD-BUDGET`, `NO-BASH` or `UNSUPPORTED-WORKTREE`.

**`--only` is a partial run**, for debugging or sampling. Its receipt says `PARTIAL-MATCH` and lists the selected and omitted claims, and a matching subset exits 3, never 0. Never present a partial run as verification of the manifest.

**Pin the approved claims.** Once the human has approved the claims (the pre-commit stop in execution, the close in review), print the digest with `--digest` and run with `--pin <digest>` from then on. The digest covers the manifest, its mutation patches and its `inputs`. Any later change refuses with `MANIFEST-CHANGED` instead of quietly running a different set of claims under the same command. Paste the digest literally: `--pin $(...)` would recompute it at run time and pin nothing. In a repository with an Omama card, every run says `--pin` or `--unpinned` (a run before approval); a run with neither refuses with `PIN-REQUIRED`.

**Time budget.** The verifier stops itself at a total budget and marks what it could not finish `NOT-RUN` (exit 1), instead of being killed from outside. The budget is `--budget`, else `OMAMA_VERIFY_TIMEOUT`, else 600 s when the repository has an Omama card (the gate's default), else none (each command keeps its own `timeout`). `NOT-RUN` is a time-budget stop, not a failed claim: raise the budget or split the run with `--only`.

Give the human the exact command with the manifest's absolute path, so they can run it themselves. Suggest they pick two claims and run them by hand: the table makes that sampling easy.

## The honest limit

The verifier proves the command's outcome, not that the command tests what the text claims. Two things narrow that gap:

- **mutation:** an irrelevant test stays green when the mutation removes the behavior;
- **each round's skeptic** checks that every command really proves its claim.

The rest is the human's sampling.

The digest pins the manifest, its patches and its declared `inputs`. A file a command reads without declaring it is not pinned.

The vacuity check is a deny-list. `exit 0` and `python3 -c pass` still get through; for `changed` and `guards` claims, red on base or on the mutant catches them, for `preserved` and `current` claims nothing does.

## Omama

Omama (`tools/omama/` in repos that adopted it) binds a `verify` command to the tree's hash, and only its gate emits VERIFIED.

Detect it in the ticket's repo:

```bash
test -d .omama && [ "$(git config core.hooksPath)" = ".githooks" ] && echo omama
```

**A card is the human's choice, per ticket.** In a repository with Omama, the execution proposal asks whether this ticket gets a card (default: yes). The answer is the human's, never an agent's. If the repo's `CLAUDE.md` requires a card for every task, that rule wins.

- **With a card:** follow the repo's card convention (read its `tools/omama/work-order/README.md` and its `CLAUDE.md`). When the human approves the claims, the card's `verify` becomes the verifier with the manifest's absolute path and the pinned digest:

  ```text
  verify: python3 <absolute $PLUGIN>/scripts/verify_claims.py /abs/path/claims.json --pin <digest>
  ```

  The human approves that line like any change to a card's `verify`, and the receipt's `command` then names the exact claim set that ran. Never put `--only` in a card's `verify`: a partial run exits 3, so the gate stays red. In a carded repository the verifier refuses to run without `--pin` or `--unpinned`, so a forgotten pin blocks the close instead of passing it. It also stays inside the gate's time budget (`OMAMA_VERIFY_TIMEOUT`, 600 s by default). Closing follows the repo's rule: write `CLOSE` to the card's close file and stop; the gate emits VERIFIED. Never route around a gate block.
- **Without a card** (no Omama in the repo, or the human said no): the verifier's receipt is the evidence. The end description cites its verdict, digest and diff hash, and says the ticket is **ungated**. It never calls it VERIFIED.

Under the gate, a verifier refusal or a budget stop shows as `VERIFY-RED`. Read the output tail: `MANIFEST-CHANGED` is the pin doing its job; `PIN-REQUIRED`, `BAD-BUDGET` and `NOT-RUN` are setup to fix, not a failed claim.
