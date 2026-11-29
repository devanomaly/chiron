# Lens catalog

A starting point for proposing lenses. **No lens gets in by name.** It gets in when the ticket has a concrete hazard of its class, and it gets in instantiated: the question and the hazards are rewritten with the ticket's own files, flows, cases and numbers.

Charter format for each proposed lens:

```json
{
  "key": "concurrency",
  "why": "included because the diff changes the callback task, which races the batch flush",
  "question": "can any interleaving classify an early callback as a duplicate?",
  "hazards": ["callback between the hint write and the flush", "two deliveries of the same id", "pending row created between the lock and the existence check"],
  "out": ["log wording", "style"],
  "evidence": "interleaving traced through the real code; a test where cheap",
  "runner": "workflow"
}
```

`runner` is `workflow` (default) or `child`. A lens becomes a child session only when it needs its own environment (database, cluster, long repro) or runs longer than about 30 minutes.

## Correctness

| Lens | Include when | Hunts for | Typical evidence |
|---|---|---|---|
| **concurrency** | Retries, queues, async tasks, external callbacks, locks, CAS, duplicate delivery | Interleavings that break the invariant, unbounded retry, a duplicate treated as new and vice versa, wrong ack/requeue | Interleaving traced through the real code; a test on the concurrent path |
| **business-rules** | The ticket changes what is valid, allowed, or computed in the domain | A valid configuration now rejected, domain edge cases (weekends, 24-hour operation, crossing midnight), an implicit rule broken | A concrete case with values; reading existing rules and history |
| **use-cases** | A user or operator flow is affected | User paths the ticket does not describe, screens and jobs consuming the same data | The list of paths with each entry point |
| **contract** | An API response, payload, queue message, or schema another repo consumes changes | Broken compatibility, a forgotten consumer (frontend, another service, an export), a field changing meaning | Consumer list by grep across repos; a contract test |
| **data-and-migration** | A migration, `on_delete`, bulk delete, backfill, constraint change | Silent cascades, data already corrupted in production, migration graph, deploy order | A test showing affected rows before and after; the repo's migration check |
| **ticket** | Assessing an issue that is not yet resolved | Does the issue get the mechanism right? Is the behavior intended? Is the proposed fix safe? | An executed repro; history of the code (`git log -S`) |

## Tests

| Lens | Include when | Hunts for | Typical evidence |
|---|---|---|---|
| **test-proof** | Tests are added or changed | Vacuous tests, tests that do not fail without the fix, weak assertions, mocks that hide the behavior, TDD not followed | Test red on base and green on head; a mutation patch that turns it red |
| **test-gaps** | New behavior or new branches | Untested branches and use cases, nondeterminism (order, clock, randomness), environment-dependent tests | The list of branches with the test covering each, or "none" |

TDD discipline is checked in **test-proof**: did red come before green? The evidence is the test's output against base.

## Quality

| Lens | Include when | Hunts for |
|---|---|---|
| **performance** | The diff touches a hot path, a loop over a collection, queries, bulk serialization | N+1, queries in loops, a query budget that grows with N, real volume ("~70 a day now cost 13 runs each") |
| **maintainability** | Only for a specific problem `/simplify` will not catch: duplication across repos, an abstraction that contradicts the documented architecture, dead code left by the change | The concrete case, never generic "cleanup" |

Generic cleanup (reuse, simplification, efficiency, abstraction level) belongs to `/simplify`. Run it before or after, not as a lens.

## Operations

| Lens | Include when | Hunts for |
|---|---|---|
| **observability** | New log lines, changed log levels, metrics, alerts, runbooks | Missing or inconsistent log tokens, wrong level (noise vs silence), an event nobody reads, a stale runbook |
| **invariants-and-docs** | The diff touches a documented surface (the repo's invariants, danger zones, docs its `CLAUDE.md` ties to code) | A repo rule violated, a doc that stopped being true, the repo's own checks (lint, invariant scripts, migration gate) |

## Product

| Lens | Include when | Hunts for |
|---|---|---|
| **ux-and-messages** | Text for users or operators, a screen, a displayed error | A message that does not say what to do, technical terms on screen, noise, tone inconsistent with the existing copy |
| **specific-security** | A specific security hazard: tenant isolation, authz on a new endpoint, sensitive data | The concrete case. Generic security belongs to `/security-review` |

## Delivery

| Lens | Include when | Hunts for |
|---|---|---|
| **scope-and-delivery** | Big ticket, dependency on an unmerged PR, more than one repo, a branch flow with rules | Scope creep, a dependency that blocks the merge, commits mixing concerns, cross-repo deploy order |

## Skeptics

A lens's skeptic receives that lens's findings and tries to refute them. It is not a catalog lens; it is born with each lens (or one shared skeptic at light size). Useful variants for ticket assessment:

- **repro-skeptic:** reruns the reproductions and looks for setups that differ from production;
- **intent-skeptic:** argues the behavior is intended and looks for evidence of that;
- **scope-skeptic:** checks whether severity and scope are over- or understated, and whether cited references say what is claimed.
