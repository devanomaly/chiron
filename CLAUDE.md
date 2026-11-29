# CLAUDE.md — working in this repository

This repo is a Claude Code plugin marketplace holding the `chiron` plugin. These rules bind every session that works here, child sessions included: they inherit this file, not the prompt that started their coordinator.

## Commits and pull requests

- End every commit message with `Co-Authored-By: Claude <noreply@anthropic.com>`. **Never put a model name in it**, or anywhere else in a commit, a PR or an issue.
- Don't put claude.ai session links in commits, PR bodies or issues. They point to private sessions.
- Commit, push, merge, post, tag or release only with the maintainer's explicit ok.

## Nothing private in the repository

No names of the maintainer's other projects or customers, hostnames, account ids, real emails, local paths, or model names: not in files, commit messages, the hub or GitHub. Model names are fine in the conversation. Run a leak scan before every commit and before anything leaves the session.

## Editing a skill or the plugin

- **SKILL.md frontmatter must parse as YAML**, or the skill silently disappears from both the `/` menu and the Skill tool, with no error. Parse it; don't eyeball it. Single-quote the `description` value and double any apostrophe in it.
- The `description` in `plugins/chiron/.claude-plugin/plugin.json` stays identical to the `chiron` entry in `.claude-plugin/marketplace.json`.
- A change ships with the docs that describe the changed surface: the verifier's docstring, `references/`, both READMEs (including the root README's enforced-vs-prescribed table and its honest limits), and `CHANGELOG.md`. Bump the `plugin.json` version.
- Don't edit the vendored block in `plugins/chiron/scripts/omama_vacuity.py`; the suite checks its sha256. A fix that belongs in Omama goes in Chiron's wrapper, with an Omama issue drafted for the maintainer.

## The public surface

Ask the maintainer before changing any of these: the command names, the claim types, the statuses (including `VACUOUS` and `AGENT-DIVERGES`), the decision/opinion split, the line "The human's mental model is a first-class deliverable", and the absence of efficacy claims.

## Evidence

- Verifier changes are red-first: a regression test in `plugins/chiron/scripts/tests/run-tests.sh` that fails for the stated reason before the fix.
- Report only what you ran. Every "passes" comes with the command and its last lines.
- Checks: `bash plugins/chiron/scripts/tests/run-tests.sh`, `bash examples/demo/run.sh`, `claude plugin validate ./plugins/chiron` and `claude plugin validate .`.
