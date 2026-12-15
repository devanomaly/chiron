# Changelog

## 0.3.1 (unreleased)

### Skills

- **The session's model is no longer assumed to be the strongest**
  (`references/principles.md` section 13). The old text said "the strongest
  tier is usually the session's own model; then the agent inherits it", so a
  coordinator resolved "strongest" from an assumption. In a real review run,
  judgment agents labelled "strongest" ran on the session's model while a more
  capable one was available, and the gap showed only when the human asked.
  Now, before the proposal, the coordinator lists the models each runner
  accepts (the `Agent` tool's `model` values, a Workflow `agent()`'s `model`
  option, `create_session`'s `model`, the system prompt's environment section),
  orders them from what the harness or official docs state in the run, not
  from training memory, and resolves both tiers against that list. When it
  cannot tell the list or the order, it asks the human instead of falling
  back on the session's model.
- **The call names the approved model.** An agent launched without `model`
  runs on the runner's effective default, which a setting or override (such as
  a subagent-model environment variable) can put ahead of the session's model,
  so "inherited from this session" could launch a weaker agent than the one
  approved, with no flag. The coordinator now names the approved model in every
  `agent()` and `create_session` call and omits it only when the runner's
  default is checked against its documented precedence. A named model is
  checked too: a model allowlist can run the agent on a substitute, and a forced
  subagent-model setting overrides every choice. The proposal and the question
  show the effective model, and flag "model unconfirmed" when it differs from
  the approved one or cannot be determined.
- **The proposal and the model-and-effort question show the list** in
  capability order, with the source of the order, and flag any judgment agent
  below the strongest available and any skeptic on a less capable model than
  the lens it challenges, and any agent whose effective model is unconfirmed,
  whether the choice comes from the proposal, a preset or an edit. The presets are unchanged; "as proposed" now means the resolved
  tiers. The workflow templates, the hub's child-session paragraph, both
  skills' proposal steps and both READMEs follow. Prescribed, not enforced.

## 0.3.0 (2026-11-29, first public release)

### Skills

- **Model and effort per agent** (`references/principles.md` section 13). Every
  agent a skill starts (lens, skeptic, designer, judge, fixer, child session)
  runs on a model tier and a reasoning effort chosen for its task, and the
  choice is declared. Judgment work gets the strongest tier at high effort;
  mechanical work gets a lighter tier at low effort. The proposal shows the
  choice per lens and per skeptic next to the agent estimate, and the human's
  edit wins. The workflow templates pass it as the `model` and `effort` options
  of each `agent()` call; a child session gets it through `create_session`.
  The per-lens measurement and the hub's lens records keep the tier and effort,
  never a model name. This replaces 0.2.0's "no model pin": an agent whose tier
  is the session's model still inherits it.
- **The human confirms the models, not the labels.** After the proposal, the
  skills ask one separate question: each agent's resolved model and effort
  (saying when it inherits the session's), a count per model, and presets (as
  proposed; skeptics and fixer lighter; everything lighter; edit per agent). A
  tier label hid the cost: in a session on the strongest model, "strongest"
  meant every judgment agent inherited it unseen.
- **Check-ins never wait on a message** (`references/hub.md`). The hub said a
  child cannot message the coordinator; a child in the cloud can, but the
  message can be blocked, and a coordinator on a computer gets it only while
  Remote Control is connected. The hub is the guaranteed channel. The first
  check-in comes about 5 minutes after a child starts, to confirm it is running,
  then about every 20 minutes, instead of after about 40 and then every 30.

## 0.2.0 (not released publicly)

Chiron was built inside a private toolkit repository and moves here as its own
plugin and marketplace. This release is the 0.1.1 line plus the fixes below.

### Verifier (`scripts/verify_claims.py`)

- **Every command runs in a fresh worktree.** Claims used to share one worktree
  per ref, so a claim that rewrote a file changed the evidence for the next one:
  with base and head the same commit, a `changed` claim came back `MATCH`. Each
  command on each tree now gets its own disposable worktree, and a mutation its
  own copy of head. Results no longer depend on claim order. The receipt lists
  tracked files a command changed. Shared state (databases, services, `links`)
  is still shared.
- **`head: WORKTREE` is a snapshot, never the live checkout.** A mutation used
  to be applied to your checkout and reversed afterwards, unchecked: a test that
  rewrote the patched line left the checkout modified, and the claim still came
  back `MATCH`. WORKTREE is now committed into git's object store from a
  throwaway index (HEAD, tracked changes, untracked files `.gitignore` does not
  exclude) and evaluated like any commit. Untracked files now count for
  `untouched` and the diff hash. The receipt names the snapshot, its tree and
  the paths it adds.
- **A failed cleanup is an error.** A disposable worktree that cannot be removed
  turns its claim into `ERROR` (exit 1) and prints `CLEANUP-FAILED`.
- **Claim types are contracts.** `current`, `changed`, `preserved` and `guards`
  must expect exactly their outcomes; a `changed` claim with only a head
  expectation used to come back `MATCH` without checking base. `observed` may
  name only trees the claim runs, and a `mutation` needs a mutant expectation.
- **`--only` is partial.** The receipt records selected and omitted claims and
  says `PARTIAL-MATCH`; a matching subset exits 3, never 0.
- **The shell is resolved explicitly.** On Windows, `bash` without a path
  resolved to WSL's launcher in System32 (searched before PATH), which ran claims
  under Linux and lost `$var` expansion, so `s=3; exit $s` passed. The verifier
  now uses the first `bash` on PATH and refuses WSL's launcher (`NO-BASH`). A
  timed-out claim on Windows is killed with its whole process tree through a job
  object. If a command cannot be placed in the job, it is never resumed: the
  claim is `ERROR`.
- **WORKTREE refuses what a snapshot cannot hold.** Changes or untracked files
  inside a submodule were recorded only as the submodule's commit, so an
  `untouched` claim certified a dirty submodule (exit 0). Such a working tree is
  now refused (`UNSUPPORTED-WORKTREE`), and so is one with an untracked nested
  repository at any depth: one below an untracked directory (`packages/child/`
  under an untracked `packages/`) does not appear in `git status`, so the
  snapshot itself is checked for gitlinks HEAD does not have.
- **A `setup` must finish, and succeed.** `setup` used to be a plain prefix: a
  failed `cd` or `source` was ignored and the command ran in the wrong place,
  which could pass a claim that expected a failure. A failing setup command, a
  failing last statement (`cd /nowhere && export X=1`), or a setup that exits
  before the command (`exit 0`) now makes the claim `ERROR`. The command runs in
  a subshell after `setup` and its own status is the outcome, so an EXIT trap in
  `setup` (`trap 'exit 0' EXIT`) can no longer turn a failure into a pass.
- **A tree that cannot be prepared is an error.** A `links` entry that collides
  with a tracked path crashed the run and left a worktree registered; it is now
  the claim's `ERROR`, and the tree is removed.
- **Pipelines no longer pass when they should fail.** Bash reports only a
  pipeline's last status, so a claim written as `pytest -q | tail -3` came back
  `MATCH` with every test failing. Every command now runs with `pipefail` on, so
  that claim fails as it should. Recognizing the command's own guards
  (`set -o pipefail`, `exit ${PIPESTATUS[N]}`) was tried first and was bypassed
  each time: a guard in a subshell, in a nested `bash -c`, inside quotes, or a
  quoted `#` read as a comment that hid the pipe. A command is `VACUOUS` when
  `pipefail` may not reach a pipe in it: it may turn `pipefail` off, or the `|`
  is quoted, escaped or after a heredoc (data, often for another shell, which
  does not inherit `pipefail`). A quoted `|` is rejected; the reason text gives
  the rewrite.
- **Approved claims are pinned by digest.** `--digest` prints a sha256 of the
  manifest, its mutation patches and its declared `inputs`; `--pin <digest>`
  refuses a changed claim set (`MANIFEST-CHANGED`). In a repository with an Omama
  card, a run must say `--pin` or `--unpinned` (`PIN-REQUIRED`).
- **The vacuity check is Omama's.** The earlier check accepted
  `pytest -q&echo ok`, `{ true; }`, `'tr'"ue"`, `\true` and a backgrounded
  command. The verifier now uses Omama's check, vendored unchanged in
  `scripts/omama_vacuity.py` with its revision and sha256 in `scripts/VENDORED.md`.
  The test fails if the block is edited. Chiron adds `printf` and pipes
  `pipefail` cannot reach.
- **It stops inside a time budget.** `--budget`, else `OMAMA_VERIFY_TIMEOUT`, else
  600 s when an Omama card is present. What did not finish is `NOT-RUN`. A timeout
  kills the command's whole process group.

### Skills

- **Repro round after approval.** At medium and heavy size, a repro that is real
  work is proposed as the first round instead of running agents before the
  proposal is confirmed.
- **Hub only when available.** Without the `db` capability, medium and heavy
  runs keep the hub's records as local files and say so (`references/hub.md`).
- **Missing agents are reported.** The workflow templates return which lenses,
  skeptics or designs produced nothing; the skills treat that as incomplete
  coverage, never as "no findings".
- **No refutation-rate figure.** The calibration rule no longer cites a share of
  refuted claims or implies a quota; it asks the coordinator to report what a
  skeptic that refuted nothing actually checked.
- **Executable, not deterministic.** The docs say what isolation covers and what
  it does not, instead of calling every proof deterministic.
- **Preflight.** Both skills check for the `Workflow` tool first. Without it they
  say so and stop before any agent runs. Without artifacts that have the `db`
  capability, medium and heavy runs go without a hub, and the proposal says so.
- **No model pin.** The skills run on the session's model.
- In a repository with Omama, the execution proposal asks whether the ticket
  gets a card (the human's choice, per ticket). A ticket without one is reported
  as ungated, never as VERIFIED.
- The examples in `references/` are invented.
- **Demo.** `examples/demo/` is a constructed, illustrative run with its claims.
- **Mental model first.** The READMEs, the plugin and marketplace descriptions,
  the skill descriptions and the demo lead with the principle that the human's
  mental model is a first-class deliverable. The README lists the five moves that
  build it, says they are prescribed rather than enforced, and says nothing
  measures whether they work.
- **Icon.** Chiron as a constellation: the human half is one drawn line, the horse half a node graph, the arrowhead a diff bracket. Source in `assets/icon.svg`.

## 0.1.0

Initial version, in the private toolkit repository: `/chiron:review` and
`/chiron:execution`, the lens catalog, the hub template, and the claims verifier.
