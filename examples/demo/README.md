# Demo: a correction, a decision, and the claims behind them

**This is an illustrative, constructed example.** The ticket, the repository and the human decision below were written for this demo. No real run, user or codebase is behind them. What is real: `run.sh` builds the repository it describes and runs the verifier on its claims, so you can check every claim yourself.

```bash
bash examples/demo/run.sh            # needs Python 3, git and bash
```

Read it for the explanation, not for the table. The demo follows one explanation of a bug as it is stated, contradicted, revised and pinned down. At each step, notice what you would believe if you stopped there. Each step names the claims that carry it.

## 1. The first explanation

> **Ticket:** "Orders of 100.00 or more ship free. A customer was charged 9.90 shipping on a 100.00 order. The threshold check must use `>` instead of `>=`."

The coordinator's start description takes the ticket's mechanism as a hypothesis, not a fact: *the comparison excludes 100.00*. Before any design it proves today's behavior on base. A repro passes on base by showing the wrong behavior (**A1**: a 100.00 order in ten items is charged shipping).

## 2. Evidence that contradicts it

Two more claims, also on base, break the ticket's explanation:

- **A2:** an order of exactly `[100.00]` already ships free. The comparison is `>=`, as it should be.
- **A3:** the ten prices (nine at 10.10, one at 9.10) add up to `99.99999999999999` when the code sums them as floats.

The consolidation's "what changed" section is a correction, not an addition: *the threshold is right; the total is wrong*.

## 3. The revised explanation, and a decision only the human can make

*What we believe now:* totals are summed as floats, so some orders that add up to 100.00 on paper fall just short.

That opens a product fork, which Chiron always takes to the human:

- lower the threshold to 99.99 (one line, but every displayed total stays slightly wrong), or
- sum totals in integer cents (a real change to how money is added).

In this constructed run, the human decides: **sum in cents, and leave the threshold alone** (**D1**, a `decision` claim that does not execute, and **A7**: `config.py` untouched).

## 4. The change, and the claims that pin it

- **A4** (`changed`): the new ten-item test is red on base and green on head. On base it fails on its assertion, not on a missing file.
- **A5** (`preserved`): the threshold test passes on both trees, so orders under 100.00 still pay.
- **A6** (`guards`): putting the float loop back (a mutation patch) turns the new test red. If the test passed on the mutant, it wouldn't be guarding anything.

The output of `run.sh` on this example:

```text
MATCH           A1  Today, a 100.00 order in ten items is charged shipping  [base=pass]
MATCH           A2  Today, the threshold already includes 100.00 (the ticket blamed the co  [base=pass]
MATCH           A3  Today, the ten prices add up to just under 100 as floats  [base=pass]
MATCH           A4  With the fix, the ten-item order ships free  [base=fail, head=pass]
MATCH           A5  Orders under 100.00 still pay shipping, and 100.00 still ships free  [base=pass, head=pass]
MATCH           A6  The cents test fails if totals go back to floats  [head=pass, mutant=fail]
MATCH           A7  The threshold itself did not change  [diff=(no files)]
NOT-EXECUTABLE  D1  Sum in integer cents rather than lower the threshold to 99.99
NOT-EXECUTABLE  R1  Other totals in the codebase may still add floats
```

## 5. What stays uncertain

- **R1** (`risk`): other totals in a real codebase may still add floats. The claim says how to look (`grep -rn 'total += '`), not that someone looked.
- `MATCH` means each command gave its expected outcome once, in a clean tree. It doesn't mean the tests cover every way money is added, and it doesn't measure whether anyone understood the change better. The skeptics and the human cover the first; nothing here measures the second.

## What you should be able to explain afterwards

This is the deliverable the run is built around, written as you would say it to a colleague:

> Some orders that add up to 100.00 on paper were charged shipping because the order total was added as floats and landed just under 100. The threshold was never wrong; the ticket blamed the comparison. Totals are now summed in integer cents, and the threshold is unchanged on purpose. Other totals in the codebase may still add floats; nobody has looked yet.

If the run ended and you couldn't say something like this, the verifier table would still be green, and the run would still have failed at its main job.
