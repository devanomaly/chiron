# Workflow templates

Three scripts cover both skills. Each is **one stretch between two pauses**: it runs, returns, and the coordinator talks to the human before launching the next. Everything that varies (brief, lenses, findings, feedback) travels in `args`, so the same script is reused round after round.

Write each script once per run to the scratchpad, launch it with `Workflow({scriptPath, args})`, and relaunch with new `args` for the next round. To resume an interrupted run, pass `resumeFromRunId` with unchanged `args`.

Every agent prompt starts with `args.brief` (which carries the cage). Agents inherit the repo's `CLAUDE.md`; do not paste it.

Every agent runs on the tier and effort the human confirmed in the proposal ([principles.md](principles.md) section 13). Each one travels in `args` as a `run` object, `{ model, effort }`, and reaches the `agent()` call through `opts(run)`. `agent()` takes both: `model` (a model the runner accepts) and `effort` (`low`, `medium`, `high`, `xhigh` or `max`). The coordinator fills `model` from the tier as resolved against the models `agent()` accepts in this run (section 13 lists where to look and what to do when the ordering is unknown), and always fills it: an `agent()` without `model` runs on the runner's effective default, which a setting or override can make differ from the session's model. Leave it out only when that default is known to be the approved model (section 13, step 5). Naming it is not enough on its own: an allowlist or a forced subagent-model setting can still run the agent on another model, so the coordinator checks those before launch and flags what it cannot confirm. `args` live in the session, not in the repo or the hub; the hub records the tier.

## Shared schemas

Paste these at the top of each script that uses them.

```js
const NEEDS_HUMAN = {
  type: 'array',
  items: { type: 'object', properties: {
    trigger: { type: 'string', enum: ['ambiguous_rule', 'contradictory_criteria', 'out_of_scope', 'lens_conflict', 'ticket_wrong'] },
    question: { type: 'string' },
    evidence: { type: 'string' },
  }, required: ['trigger', 'question', 'evidence'] },
}
const FINDINGS = {
  type: 'object',
  properties: {
    findings: { type: 'array', items: { type: 'object', properties: {
      id: { type: 'string', description: '<lens>-<n>' },
      severity: { type: 'string', enum: ['blocking', 'minor'] },
      file: { type: 'string' }, line: { type: 'number' },
      summary: { type: 'string' },
      scenario: { type: 'string', description: 'concrete input or interleaving -> wrong outcome' },
      evidence: { type: 'string', description: 'what you ran or traced, with output' },
      suggested_fix: { type: 'string' },
    }, required: ['id', 'severity', 'file', 'summary', 'scenario', 'evidence'] } },
    needs_human: NEEDS_HUMAN,
  },
  required: ['findings', 'needs_human'],
}
const VERDICTS = {
  type: 'object',
  properties: {
    verdicts: { type: 'array', items: { type: 'object', properties: {
      id: { type: 'string' },
      status: { type: 'string', enum: ['confirmed', 'refuted', 'disputed'] },
      counter: { type: 'string', description: 'your evidence; for refuted, what you ran that contradicts the finding' },
      command_proves_claim: { type: 'boolean', description: 'does the evidence command actually prove what the finding says?' },
    }, required: ['id', 'status', 'counter'] } },
    needs_human: NEEDS_HUMAN,
  },
  required: ['verdicts', 'needs_human'],
}
// run = { model, effort }; a missing field falls to the runner's effective default,
// which may not be the session's model. Fill model (principles section 13, step 5).
const opts = (run) => ({ ...(run?.model && { model: run.model }), ...(run?.effort && { effort: run.effort }) })
```

## 1. Lens round (review, and review inside execution)

`args`: `{ brief, round, lenses: [charter + { run, skeptic_run }], shared_skeptic: bool, shared_skeptic_run, open_findings: [finding], feedback: [{finding_id, type, text}] }`. Round 1 has no `open_findings`; later rounds pass only lenses with open blocking findings, plus those findings and the human's feedback.

```js
export const meta = {
  name: 'chiron-lens-round',
  description: 'One chiron round: each lens finds, a skeptic tries to refute, results return for the human',
  phases: [{ title: 'Find' }, { title: 'Challenge' }],
}
// paste NEEDS_HUMAN, FINDINGS, VERDICTS, opts here

const lensPrompt = (l) => `${args.brief}

Round ${args.round}. YOUR LENS: ${l.key}
Question: ${l.question}
Hazards to attack: ${l.hazards.join('; ')}
Not your job: ${l.out.join('; ')}
Evidence required: ${l.evidence}
${args.open_findings?.length ? `Open findings from earlier rounds (re-check only these and the new diff):\n${JSON.stringify(args.open_findings.filter(f => f.lens === l.key), null, 2)}` : ''}
${args.feedback?.length ? `Human feedback. type=decision is binding; type=opinion is a strong argument you may contest with evidence:\n${JSON.stringify(args.feedback, null, 2)}` : ''}
Report only findings you verified concretely. Leave tracked files exactly as you found them. Use needs_human only for the listed triggers.`

const skepticPrompt = (keys, findings) => `${args.brief}

You are the skeptic for lens(es) ${keys}. Try to REFUTE each finding below with evidence you check yourself: rerun its command, trace the code, look for a setup that differs from reality. Default to refuted when the finding's evidence does not hold up. Mark disputed when the evidence is real but its reading is contestable, and say why. Also say whether each evidence command actually proves what the finding claims.

FINDINGS:
${JSON.stringify(findings, null, 2)}`

let results
if (args.shared_skeptic) {
  phase('Find')
  const raw = await parallel(args.lenses.map(l => () =>
    agent(lensPrompt(l), { label: `find:${l.key}`, phase: 'Find', schema: FINDINGS, ...opts(l.run) })
      .then(r => r && { lens: l.key, ...r })))
  const found = raw.filter(Boolean)
  const all = found.flatMap(r => r.findings.map(f => ({ lens: r.lens, ...f })))
  phase('Challenge')
  const v = all.length
    ? await agent(skepticPrompt(args.lenses.map(l => l.key).join(', '), all), { label: 'challenge:shared', phase: 'Challenge', schema: VERDICTS, ...opts(args.shared_skeptic_run) })
    : { verdicts: [], needs_human: [] }
  results = { found, verdicts: v ? [v] : [], coverage: {
    lenses_missing: args.lenses.filter((l, i) => !raw[i]).map(l => l.key),
    skeptics_missing: v ? [] : ['shared'],
  } }
} else {
  const rows = await pipeline(args.lenses,
    l => agent(lensPrompt(l), { label: `find:${l.key}`, phase: 'Find', schema: FINDINGS, ...opts(l.run) }),
    (r, l) => r && (r.findings.length
      ? agent(skepticPrompt(l.key, r.findings), { label: `challenge:${l.key}`, phase: 'Challenge', schema: VERDICTS, ...opts(l.skeptic_run) })
          .then(v => ({ lens: l.key, found: r, verdict: v }))
      : { lens: l.key, found: r, verdict: { verdicts: [], needs_human: [] } }))
  results = { rows: rows.filter(Boolean), coverage: {
    lenses_missing: args.lenses.filter((l, i) => !rows[i]).map(l => l.key),
    skeptics_missing: rows.filter(r => r && !r.verdict).map(r => r.lens),
  } }
}
const gaps = [...results.coverage.lenses_missing, ...results.coverage.skeptics_missing]
if (gaps.length) log(`INCOMPLETE: no result from ${gaps.join(', ')}`)
return results
```

An agent that was skipped or died on an API error returns `null`. The script keeps those slots and reports them in `coverage`: a lens in `lenses_missing` was **not reviewed**, and the findings of a lens in `skeptics_missing` were **not challenged**. That is incomplete coverage, never "no findings". Say so in the consolidation, mark the affected findings unchallenged, and offer to rerun those agents (`resumeFromRunId`) before the round counts toward convergence.

After it returns, the coordinator (not an agent) merges findings with verdicts, dedups across lenses and against the baseline, updates the hub, and builds the consolidation from [principles.md](principles.md) section 5. Dedup is plain judgment on a short list; spawn an agent for it only when the list is long.

## 2. Design (execution only)

`args`: `{ brief, angles: [{key, lens, run}], judge_run, ticket }`. Two angles is the usual: one minimal-diff, one risk-first (the angle that starts from the ticket's biggest hazard). The judge returns the spec and the **forks it could not settle on merit**: those are product decisions and become a pause.

```js
export const meta = {
  name: 'chiron-design',
  description: 'Independent designs from different angles, then a judge writes one spec and lists the forks for the human',
  phases: [{ title: 'Design' }, { title: 'Judge' }],
}
// paste NEEDS_HUMAN, opts here

const DESIGN = { type: 'object', properties: {
  summary: { type: 'string' }, mechanism: { type: 'string' },
  decision_table: { type: 'string', description: 'condition -> action -> observable outcome, every branch' },
  hazards_handled: { type: 'array', items: { type: 'string' } },
  file_changes: { type: 'array', items: { type: 'object', properties: { file: { type: 'string' }, change: { type: 'string' } }, required: ['file', 'change'] } },
  test_plan: { type: 'array', items: { type: 'string' }, description: 'red first; name the mutation that must turn each key test red' },
  risks: { type: 'array', items: { type: 'string' } },
  needs_human: NEEDS_HUMAN,
}, required: ['summary', 'mechanism', 'decision_table', 'hazards_handled', 'file_changes', 'test_plan', 'risks', 'needs_human'] }

phase('Design')
const designs = (await parallel(args.angles.map(a => () => agent(
  `${args.brief}\n\nDesign (do NOT edit files) the change for this ticket.\n${args.ticket}\n\nYour angle: ${a.lens}\nRead the real code first. Verify every API you rely on.`,
  { label: `design:${a.key}`, phase: 'Design', schema: DESIGN, ...opts(a.run) })))).filter(Boolean)

phase('Judge')
if (designs.length < args.angles.length) log(`INCOMPLETE: ${args.angles.length - designs.length} design(s) returned nothing`)
const judged = await agent(
  `${args.brief}\n\nJudge these independent designs against the ticket and the real code, then write ONE implementation spec: take the better base and graft the best of the others. Settle every disagreement you can on merit and say how. List as forks only the disagreements that are product decisions (behavior a user or operator would notice, data the business owns). The spec goes to an implementer verbatim: make it complete.\n${args.ticket}\n\nDESIGNS:\n${JSON.stringify(designs, null, 2)}`,
  { label: 'judge', phase: 'Judge', ...opts(args.judge_run), schema: { type: 'object', properties: {
    spec: { type: 'string' }, rationale: { type: 'string' },
    forks: { type: 'array', items: { type: 'object', properties: {
      question: { type: 'string' }, options: { type: 'array', items: { type: 'string' } },
      recommendation: { type: 'string' }, why: { type: 'string' } }, required: ['question', 'options', 'recommendation', 'why'] } },
    needs_human: NEEDS_HUMAN,
  }, required: ['spec', 'rationale', 'forks', 'needs_human'] } })
return judged && { ...judged, designs_received: designs.length, designs_requested: args.angles.length }
```

A `null` return means the judge produced nothing: there is no spec. When `designs_received` is below `designs_requested`, the spec was judged from fewer angles than proposed; tell the human before building on it.

## 3. Implement and fix (execution only)

`args`: `{ brief, spec, mode: 'implement' | 'fix', findings: [finding with verdict], feedback: [...], claims_path, run }`. In `implement` mode the agent builds the change test-first and writes the claims manifest; in `fix` mode it applies confirmed findings and the human's feedback, rejecting with a reason what it cannot verify.

```js
export const meta = {
  name: 'chiron-build',
  description: 'Implement the spec test-first, or apply a round of confirmed findings, and keep the claims manifest current',
  phases: [{ title: 'Build' }],
}
// paste NEEDS_HUMAN, opts here

const BUILD = { type: 'object', properties: {
  files_changed: { type: 'array', items: { type: 'string' } },
  red_evidence: { type: 'string', description: 'which new tests failed against the unchanged code, with the failing lines' },
  mutation_evidence: { type: 'string', description: 'each mutation applied, which tests went red, then restored' },
  checks: { type: 'array', items: { type: 'object', properties: { command: { type: 'string' }, result: { type: 'string' } }, required: ['command', 'result'] } },
  fixed: { type: 'array', items: { type: 'string' } },
  rejected: { type: 'array', items: { type: 'object', properties: { id: { type: 'string' }, reason: { type: 'string' } }, required: ['id', 'reason'] } },
  contested_opinions: { type: 'array', items: { type: 'object', properties: { feedback: { type: 'string' }, evidence: { type: 'string' } }, required: ['feedback', 'evidence'] } },
  deviations: { type: 'array', items: { type: 'string' } },
  needs_human: NEEDS_HUMAN,
}, required: ['files_changed', 'red_evidence', 'mutation_evidence', 'checks', 'fixed', 'rejected', 'contested_opinions', 'deviations', 'needs_human'] }

const task = args.mode === 'implement'
  ? `Implement the spec below, in this order: (1) write the tests first and run them against the unchanged code, capturing the red output; (2) implement until green; (3) for each key test, apply the mutation the spec names, confirm the test goes red, restore the code exactly; (4) run the repo's checks from the brief. Then write the claims manifest at ${args.claims_path} (format: header of verify_claims.py in the chiron plugin): one claim per behavior the spec promises, with 'observed' filled from your own runs, mutation patches saved next to the manifest, and every other file outside the repo that a command reads listed in 'inputs'.`
  : `Apply this round's findings and the human's feedback. For each confirmed finding: re-verify it against the code, fix it if real, otherwise reject it with the reason. Feedback type=decision is binding. Feedback type=opinion is a strong argument: follow it, unless you have evidence it is wrong; then do not apply it and report the evidence in contested_opinions. Redo the red and mutation proofs for anything you touch, rerun the checks, and update the claims manifest at ${args.claims_path}.\n\nFINDINGS:\n${JSON.stringify(args.findings, null, 2)}\n\nFEEDBACK:\n${JSON.stringify(args.feedback, null, 2)}`

phase('Build')
// null means the build agent produced nothing: report it, never treat it as an empty diff
return await agent(`${args.brief}\n\n${task}\n\nSPEC:\n${args.spec}\n\nDo not commit or push; the coordinator does that after reading the diff. Keep the diff minimal and in the style of the surrounding code.`,
  { label: `build:${args.mode}`, phase: 'Build', schema: BUILD, ...opts(args.run) })
```

## Scaling

- Light: one lens-round run, `shared_skeptic: true`, no follow-up round.
- Medium: per-lens skeptics, up to 2 rounds.
- Heavy: per-lens skeptics, up to 3 rounds, children for heavy lenses (see [hub.md](hub.md)); a child runs the lens-round script itself for its single lens and writes results to the hub.

If a run bounds coverage (skips a lens, samples files), `log()` what was dropped and repeat it in the consolidation.
