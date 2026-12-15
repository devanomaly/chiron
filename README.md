<img src="plugins/chiron/.claude-plugin/icon.png" alt="Chiron as a constellation: an archer centaur, the human half drawn as one line, the horse half as a node graph" width="128" align="right">

# Chiron

Chiron is an experimental Claude Code plugin for reviewing and implementing changes while keeping the engineer's understanding explicit, revisable, and connected to executable evidence.

**The human's mental model is a first-class deliverable.** A Chiron run is done when the change is right *and* you can explain why the system now behaves the way it does: what it did before, what corrected that picture along the way, what you decided, and what depends on those decisions. The agents, the claims and the verifier exist to build and check that explanation, not to stand in for it.

It has two commands. `/chiron:review` reviews a PR or assesses an issue. `/chiron:execution` designs, builds and validates a change. One session coordinates. Agents work in parallel and never talk to you; the coordinator does, at planned pauses and when an agent hits something only you can answer. Each run writes down how the system works today, corrects that explanation as evidence comes in, and attaches a command you can rerun to every factual claim. It also ships `verify_claims.py`, a claims verifier that needs only Python, git and bash, not Claude.

## The mental model comes first

AI-written code tends to leave nobody holding the model of why it is shaped the way it is ([The Mental Model Problem of AI-Generated Code](https://dev.to/devanomaly/the-mental-model-problem-of-ai-generated-code-2dle)). On code someone else wrote, or that you wrote a year ago, the model is often missing or wrong before any agent touches it. And an explanation is worth little until something could falsify it ([Confront, Don't Assert](https://dev.to/devanomaly/confront-dont-assert-313n)).

Chiron is an experiment in pointing the agents at your understanding instead of around it. A run is built around five moves:

1. **Today is proven, not narrated.** Before anything changes, the run writes how the system works today as claims, with commands that pass on base; what it cannot prove yet is marked unverified until a lens does. You start from evidence, not from the ticket's story.
2. **Each round leads with what corrected the model.** A consolidation's second section is what changed since the last stop: corrections first, not a pile of findings.
3. **Of the findings, only the disputed ones ask for your judgment**, with the evidence on both sides, a recommendation and a default. Settled items collapse into one line, so your attention goes where your understanding has to do work.
4. **Your decisions are written down with what depends on them.** A decision binds; an opinion can be contested with evidence; when a decision changes, its dependents come back to you.
5. **The run ends with an explanation, not only a diff.** The end description says how the system behaves now, what was decided and rejected, and what is still uncertain.

None of this is measured. Chiron cannot check what is in your head: a consolidation nobody reads builds no model. What it can do is make the explanation explicit enough to be wrong, and keep it next to evidence you can rerun.

## Status

Chiron is a toy model, built to be evolved. It starts small on purpose. It makes no claim of efficacy. There is no benchmark, no study, and no measurement that it improves anyone's understanding or speed. A green test suite shows that the verifier does what its tests say. That says nothing about whether Chiron works as a practice.

## What is enforced, and what is only prescribed

| Mechanically enforced by `verify_claims.py` (tested in `scripts/tests/run-tests.sh`) | Prescribed to the model by the skills (instructions, not code) |
|---|---|
| Each claim type's expected outcomes (`changed` must be red on base and green on head, and so on) | Lenses only where the ticket has a concrete hazard; a skeptic per lens |
| Each command runs in a fresh, disposable worktree; no claim sees another's changes | No agent before you confirm the proposal |
| `head: WORKTREE` is evaluated as a snapshot that includes untracked files; your checkout is never modified; state the snapshot cannot hold (changes inside submodules, untracked nested repositories) is refused | Typed feedback: a decision binds, an opinion can be contested with evidence |
| Every command runs with `pipefail` on; a deny-list of commands that cannot fail, including pipes `pipefail` cannot reach (`VACUOUS`) | Disputed items go to you with a recommendation and a default |
| A recorded result that disagrees with the run (`AGENT-DIVERGES`) | Product forks always go to you |
| Approved claims pinned by digest; a time budget; a `setup` that fails or exits early, or a failed cleanup, is an `ERROR` | Reporting lenses or skeptics that returned nothing as incomplete coverage |
| A `--only` subset never passes as a verification (exit 3, `PARTIAL-MATCH`) | The leak check before anything leaves the session |
| | Model tiers resolved against the models the harness offers, never assumed from the session's; ask you when the order is unknown; flag an agent whose effective model cannot be confirmed |

The five moves that build your model are all in the right column: they depend on the model following the instructions, and on you reading what it hands you. The left column only checks the evidence those moves rest on. The workflow templates return which agents produced nothing, but acting on that is still the coordinator's job.

## Install

Inside Claude Code:

```text
/plugin marketplace add devanomaly/chiron
/plugin install chiron@chiron
```

From your shell:

```bash
claude plugin marketplace add devanomaly/chiron
claude plugin install chiron@chiron
```

Tested on Claude Code 2.1.318.

## Supported setups

| Setup | What you need | What you get |
|---|---|---|
| **Verifier only** | Python 3, git, bash. On Windows: Git Bash, and a real `python3` (not the Microsoft Store alias) | `verify_claims.py` on any manifest, no Claude involved |
| **Workflows, no hub** | Claude Code with dynamic workflows | Both commands at every size. Medium and heavy runs keep their records as local JSON files in the session's scratchpad. No child sessions. A pause cannot outlive the session |
| **Full** | The above, plus claude.ai artifacts with the `db` capability | A per-ticket hub page that holds the run's state and lets you answer pauses on the page. Heavy runs may use child sessions; this release did not test them |

The verifier's tests run on Linux in CI and were run on Windows with Git Bash. macOS is untested.

### Getting the `Workflow` tool

Per the [Claude Code docs on dynamic workflows](https://code.claude.com/docs/en/workflows): dynamic workflows are available on all paid plans, with Anthropic API access, and on Amazon Bedrock, Google Cloud's Agent Platform and Microsoft Foundry. On Pro, turn them on from the Dynamic workflows row in `/config`. They can be turned off with `disableWorkflows` in settings, `CLAUDE_CODE_DISABLE_WORKFLOWS=1`, or an organization's managed settings. Depending on your permission mode, Claude Code asks you to approve a workflow before it runs.

Without the tool, both commands say so and stop before any agent runs.

## Quickstart

```text
/chiron:review 123
```

Chiron reads the PR, writes a start description, and proposes a size and lenses. Nothing runs until you confirm. `/chiron:execution <issue>` works the same way for a change.

## Demo

[`examples/demo/`](examples/demo/README.md) follows one explanation through a constructed, illustrative run: the ticket's story, the evidence that contradicts it, the revised explanation and the human decision it forces, the claims that pin the fix, and the uncertainty left at the end. It closes with the explanation you should be able to give afterwards. `bash examples/demo/run.sh` rebuilds the example and runs the verifier on its claims.

## The verifier on its own

`verify_claims.py` takes a `claims.json` manifest. Each claim has a type, a command and the outcome it must have on each tree:

- `current`: passes on base;
- `changed`: fails on base, passes on head;
- `preserved`: passes on both;
- `guards`: passes on head, fails under a mutation patch;
- `untouched`: no difference between base and head on the named paths;
- `other` and `performance`: whatever they declare.

A typed claim with any other expectation is refused. Every command runs in its own disposable worktree. The verifier rejects a deny-list of commands that cannot fail (`VACUOUS`), flags a claim whose recorded result disagrees with the run (`AGENT-DIVERGES`), and writes a receipt naming the exact trees it evaluated and whether it ran every claim.

```bash
python3 plugins/chiron/scripts/verify_claims.py path/to/claims.json
python3 plugins/chiron/scripts/verify_claims.py path/to/claims.json --digest        # print the digest to pin
python3 plugins/chiron/scripts/verify_claims.py path/to/claims.json --pin <digest>  # refuse if the claims changed
python3 plugins/chiron/scripts/verify_claims.py path/to/claims.json --only A2,A3    # a partial run: exits 3 at best
bash plugins/chiron/scripts/tests/run-tests.sh                                      # the verifier's own test
```

The manifest format is in the header of `verify_claims.py`. The claim types are in [`references/proofs.md`](plugins/chiron/references/proofs.md).

## Honest limits

- A claim proves its command's outcome in one run, not that the command tests what its text says. Mutation claims, skeptics and your own sampling narrow that gap.
- Proofs are executable, not deterministic. Flaky tests are not detected or retried; a flaky claim shows up as `DIVERGES` on some runs.
- Isolation covers the checked-out files. Databases, services, the network, caches outside the tree and paths in `links` are shared by every claim.
- With `head: WORKTREE`, ignored files are not part of the evaluated state, and git's clean filters and line-ending normalization apply to what is. Changes inside a submodule and untracked nested repositories (at any depth) are refused rather than verified; commit them first.
- The digest pins the manifest, its patches and its declared `inputs`. A file a command reads without declaring it is not pinned.
- `exit 0` and `python3 -c pass` still get through the vacuity check. For `changed` and `guards` claims, red on base or on the mutant catches them. For `preserved` and `current` claims, nothing does.
- Every command runs with `pipefail` on. A `|` that `pipefail` may not reach (quoted, escaped, after a heredoc, or in a command that may turn `pipefail` off) makes the command `VACUOUS`: `grep -E 'a|b'` is rejected (write `grep -e a -e b`). The check follows quotes but does not fully parse the shell; where it cannot follow, it says `VACUOUS`. Only a command's last statement decides its status, so `pytest; x=1` passes, and no check catches that.
- A `setup` must run to its end with status 0, or the claim is an `ERROR`. Bash runs on past a failure on the left of `&&` or `||` (or in a condition) that is not setup's last statement, so that failure is not seen; and a final `[ -f .env ] && . .env` is an `ERROR` when the file is missing (write it as an `if`). A `setup` that installs its own `ERR` trap replaces Chiron's. The command's status is read from the subshell it runs in, so an `exit` or an EXIT trap in `setup` cannot change it, but `setup` is trusted code: it can still redefine what a command calls.
- On Windows, each command runs inside a job object so a timeout kills everything it started; a command that cannot be placed in one is not run. Nothing about Windows is covered by CI. Only WSL's launcher in System32 is refused as a `bash`; other WSL launchers were not tested.
- Model tiers are prescribed, not checked. Chiron orders the available models from what the harness or its docs state in the run; it cannot verify that order, and when nothing states it, the coordinator has to ask you. It also cannot see which model an agent actually ran on: an allowlist or a forced setting can substitute one, and the coordinator can only check those settings before launch and flag what it cannot confirm. A coordinator that skips either check is caught only by you reading the model-and-effort question.

## Chiron and Omama

[Omama](https://github.com/devanomaly/omama) is a guardrail toolkit: work-order cards, a validator, and a receipt gate that binds a `verify` command to the tree's hash. Chiron vendors Omama's vacuity check (see [`scripts/VENDORED.md`](plugins/chiron/scripts/VENDORED.md)). In a repository with Omama, a ticket can get a card, and the pinned verifier becomes the card's `verify`. The gate then has the last word. Because a `--only` run exits 3, a partial run in a card's `verify` keeps the gate red. Chiron also works without Omama: the verifier's receipt is the evidence, and the ticket is reported as ungated.

## License

MIT. See [LICENSE](LICENSE).
