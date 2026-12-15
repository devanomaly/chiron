# The ticket hub

Medium and heavy runs get a **hub** when the session can create one: a private claude.ai artifact page with a database (the `Artifact` and `ArtifactData` tools, with the `db` capability), created by the coordinator when the run starts. One hub per ticket. Light runs have none; everything stays in the conversation. Without the capability, a medium or heavy run keeps the same records as local files (below).

The hub exists for two reasons:

1. **Durable state.** A pause can last an hour or a day, and the coordinator's container can be reclaimed while the human thinks. Workflow resume (`resumeFromRunId`) only works inside the same session. The brief, lens charters, findings, decisions, and claims live in the hub, so any session can pick the ticket up again.
2. **A surface for the human's mental model.** The pause is a page with cards, not terminal scrollback. The human can answer a pause right on the page.

## Create it

1. Copy `$PLUGIN/hub/hub.html` to the scratchpad as `chiron-<repo>-<ticket>.html`.
2. Fill the static parts by editing the copy: the `<title>` (`Chiron <repo>#<n>`), the start description, and later the end description and the diagrams (mermaid in `<pre class="mermaid">`). Markers in the file show where.
3. Publish with the Artifact tool, `icon: "compass"`, `capabilities: {db: {}, user: {}}`, and a one-sentence `description`.
4. Seed the database with `ArtifactData` `batch` writes: `run/state`, the lenses, the claims.
5. Give the human the link.

Republish the page (same file path) only to update the static parts: the start description after the brief, the end description at the close. Everything that moves during the run goes through `ArtifactData`, never through a republish.

## Without a hub

When the session has no `db` capability, the proposal says so, and the coordinator keeps the hub's records as JSON files in a scratchpad folder, `chiron-<repo>-<ticket>/`, one file per collection below (`state.json`, `lenses.json`, `findings.json`, `pauses.json`, `decisions.json`, `claims.json`, `children.json`), with the same fields. The start and end descriptions go in `start.md` and `end.md`. Give the human the folder's path at the first pause.

What changes:

- The human answers pauses in the conversation; the coordinator writes the answer into `pauses.json` and, for a decision, `decisions.json`.
- No child sessions: a heavy lens runs as a workflow agent instead, and the proposal says so.
- The records last as long as the scratchpad does. A pause cannot outlive the session's container the way a hub can.

## Collections

Every write pins `if_version` to the version last read. A stale write is refused; re-read and redo it instead of overwriting.

| Path | Written by | Fields |
|---|---|---|
| `run/state` | coordinator | `title`, `target`, `mode` (review / execution), `size`, `phase`, `status` (running / awaiting-human / done / closed-unverified), `round`, `updated_at` |
| `lenses/<key>` | coordinator | `why`, `question`, `hazards[]`, `out[]`, `evidence`, `runner`, `run` {tier, effort}, `skeptic_run` {tier, effort}, `status` (active / idle / dropped), `stats` {raised, confirmed, refuted, accepted, rejected} |
| `findings/<id>` | coordinator, children | `lens`, `round`, `severity` (blocking / minor), `file`, `summary`, `scenario`, `evidence`, `counter` (the skeptic's counter-evidence), `status` (open / confirmed / refuted / disputed / fixed / rejected), `reason` |
| `pauses/<id>` | coordinator; the human answers | `kind` (planned / discovered), `trigger`, `round`, `believe`, `changed`, `question`, `options[]` {label, cost}, `recommendation`, `default`, `status` (open / answered / applied), `answer` {type: decision / opinion, text, by} |
| `decisions/<id>` | coordinator | `text`, `type` (decision / opinion), `source` (pause id or "conversation"), `depends_on[]` (finding / claim / spec ids), `stale[]` |
| `claims/<id>` | coordinator | mirror of the claims manifest entry plus `status` from the last verifier run and `receipt_diff` |
| `children/<id>` | coordinator; the child updates `status` and `summary` | `session`, `role` (lens / discussion), `task`, `status` (running / ready / stopped-with-question), `summary`, `last_check` |

Keep collections small: aggregate per round instead of one document per log line.

## Answering on the page

An open pause shows a form: a **Decision / Opinion** choice and a text box. Submitting writes `answer` and sets `status: answered`. The coordinator picks it up at its next check (or when the human says "answered" in the conversation, which is faster), applies it, and sets `status: applied`.

The human can also answer in the conversation. Both paths end in the same record.

## Child sessions

Only heavy runs spawn children, and only for:

- **heavy lenses**: a lens that needs its own environment (database, cluster, long repro) or more than ~30 minutes;
- **discussion children**: a single key point that needs its own investigation (a probe, a repro, a long read), or two points that must move in parallel. **The coordinator proposes; the human approves.** By default a key point is discussed in the coordinator through the consolidation.

Create a child with `create_session` (claude-code-remote MCP), passing its `model` and `effort` from the tier and effort the human confirmed for it ([principles.md](principles.md) section 13). The tier is resolved against the models `create_session` accepts, not assumed to be the coordinator's own (section 13). Pass `model` even when it is the coordinator's own: leave it out only when `create_session`'s default is known to be the approved model (section 13, step 5); `effort` then applies to that default. Its first message has three parts, in this order:

```text
Authorization: I authorize this session to read <repo>, to write to the hub
<link> only the documents children/<id> and findings/<lens>-* (or, for a
discussion, decisions/<id>), and to run a Workflow of up to <N> agents.
Nothing else.

Rules: <the cage, verbatim from principles.md section 9>
If anything is ambiguous, write the question into children/<id>
(status: stopped-with-question) and stop.

Task: <what to do, the sources, what to deliver>. For a lens child: the tier
and effort for its Workflow agents (the lens and its skeptic).

Protocol: set children/<id>.status to running when you start; write your
results; set status to ready with a summary of at most 10 lines when done.
Pin every hub write with if_version.
```

The authorization goes on top on purpose. Without it the child stops and asks, and nobody is watching to answer.

A **discussion child** talks with the human directly: the human opens its session. It only reads, and only writes its own decision record (the decision, the model reached, the options rejected and why). Implementing goes back to the coordinator. Hold at most 2 or 3 discussion children open at once; the rest wait as open pauses.

## Check-ins

The hub is the guaranteed channel; a message from a child is a faster extra. A child in the cloud can message a coordinator in the cloud, but the message can be blocked (by a permission classifier, for one), and a coordinator on a computer receives it only while Remote Control is connected there. So never wait on a message. When spawning a child, schedule a first check-in with `send_later` about 5 minutes later, to confirm it set `running`, then one about every 20 minutes. The human's cadence wins. Each check-in reads `children/*` and `pauses/*`:

- `ready` or `stopped-with-question`: check the result against the code, then build the pause for the human;
- `running`: reschedule silently;
- no update for much longer than expected: check the session with `get_session` and tell the human if it died.

Stop the check-ins when the ticket closes. The human saying "done" or "answered" in the conversation always beats waiting for the next check-in.
