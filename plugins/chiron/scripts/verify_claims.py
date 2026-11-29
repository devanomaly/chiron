#!/usr/bin/env python3
"""Check, by running them, the claims a chiron run makes about a change.

Usage:
    python3 verify_claims.py <claims.json> [--only A1,A3] [--no-receipt]
                             [--pin DIGEST | --unpinned] [--budget SECONDS]
    python3 verify_claims.py <claims.json> --digest

Each claim in the manifest carries a command and the expected outcome on each
tree (base, head and, for mutation claims, the mutant). For every command on
every tree the script checks out a fresh, disposable git worktree, so no claim
sees what an earlier one changed; a mutation is applied to its own fresh copy
of head. It compares each outcome with the expected one and with what the agent
recorded (`observed`), prints a table, and writes a receipt next to the
manifest (`<manifest>.receipt.json`). A worktree that cannot be removed
afterwards turns its claim into ERROR.

Isolation covers the checked-out files only. Paths in `links` point into the
main checkout, and databases, services, caches outside the tree and the network
are shared by every claim. Files a claim generates do not carry over to the
next one: put build steps in `setup` (it runs before every command). `setup`
must run to its end with status 0: if a command in it fails, its last
statement fails, or it exits early, the claim is ERROR, never a pass or a
fail. A failure on the left of `&&` or `||`, or in a condition, that is not
setup's last statement is not seen (bash runs on past it), so a final
`[ -f .env ] && . .env` is an ERROR when the file is missing; write it as an
`if`. Setup is trusted code: it can still redefine what a command calls. A
tree that cannot be prepared (a `links` entry that collides with a tracked
path) is an ERROR too.

What head is: a commit, or `WORKTREE`. WORKTREE is evaluated as a snapshot,
committed into git's object store without touching the checkout, the index or
any ref: HEAD plus tracked changes plus untracked files that .gitignore does not
exclude. Ignored files are not part of the evaluated state. The snapshot holds
what `git add` would store, so clean filters and line-ending normalization
apply: the evaluated bytes can differ from the live file. A working tree with
changes or untracked files inside a submodule, or with an untracked nested
repository at any depth, is refused (UNSUPPORTED-WORKTREE): the snapshot would
record only a commit pointer for them. The receipt names the snapshot commit,
its tree, and the paths it adds to HEAD.

Claim types and what each one must expect, exactly (anything else is `other`):
    current    base pass                  today's behavior, shown on base
    changed    base fail, head pass       red before the change, green after
    preserved  base pass, head pass       the same on both
    guards     head pass, mutant fail     needs `mutation`, a patch file
    untouched  `paths`                    no difference between base and head
                                          on those paths (for WORKTREE, the
                                          snapshot: untracked files count,
                                          ignored ones do not)
    performance, other                    the expectations they declare
    decision, risk                        do not execute; need `source` /
                                          `how_to_observe`
`observed` may only name trees the claim runs.

Pin: `--digest` prints a digest of the manifest and of every file outside the
repository the claims read (mutation patches and `inputs`). Once the human has
approved the claims, `--pin <digest>` refuses to run if any of them changed
(MANIFEST-CHANGED). In a repository with an Omama card (CARD.yaml at its root,
or OMAMA_CARD set) a run must say which it is: `--pin` (the form a card's
verify uses) or `--unpinned` (a run before approval). Neither refuses with
PIN-REQUIRED.

Partial runs: `--only` runs a subset, for debugging or sampling. Its receipt
says PARTIAL-MATCH and lists the omitted claims, and it exits 3, never 0: a
subset does not verify the manifest, and a gate reading the exit code sees red.

Budget: the run stops itself at a total time budget and marks what it could
not finish NOT-RUN, instead of being killed from outside. The budget is
`--budget`, else OMAMA_VERIFY_TIMEOUT (the variable Omama's gate reads), else
the gate's 600 s default when the repository has an Omama card, else none
(each command still has its own `timeout`).

Vacuity: a command that cannot fail is VACUOUS. The check is Omama's, vendored
in omama_vacuity.py (see VENDORED.md), plus `printf`, plus pipes pipefail does
not reach. Every command runs with `pipefail` on, so `pytest | tail -3` fails
when pytest fails. A command is VACUOUS when it may turn pipefail off (a `+o`
flag, or `pipefail` named anywhere but in `set -o pipefail`), or when it has a
`|` that is quoted, escaped or after a heredoc: that is data, often for another
shell (`bash -c 'a | b'`), which does not inherit pipefail. The check does not
fully parse the shell; where it cannot follow the quoting it says VACUOUS. It is
a deny-list: `exit 0`, `python3 -c pass` and `pytest; x=1` (only the last
statement's status counts) still get through.

Shell: every command runs with the first `bash` on PATH, in a subshell after
`setup`, with pipefail on and setup's `errexit` setting; its status is read from
that subshell, so an `exit` or an EXIT trap left by setup cannot change it. On
Windows the bash must be Git Bash; WSL's launcher in System32 is refused
(NO-BASH). On Windows each command runs inside a job object so a timeout ends
everything it started; a command that cannot be placed in one is not run, and
its claim is ERROR.

Exit codes:
    0  every claim in the manifest ran and matched
    1  some claim diverges, is vacuous, errored, or did not run (NOT-RUN)
    2  the script itself could not run: invalid manifest, git failure,
       MANIFEST-CHANGED, PIN-REQUIRED, BAD-BUDGET, NO-BASH, UNSUPPORTED-WORKTREE
    3  every claim selected with --only matched, but the run was partial

Manifest format (JSON):
{
  "base": "<git ref>",                 required
  "head": "<git ref>" | "WORKTREE",    WORKTREE = a snapshot of the checkout (above)
  "repo": ".",                         repo root, relative to the manifest (default: cwd)
  "setup": "export X=1",               shell prefix for every command
  "links": ["node_modules"],           root paths symlinked into each worktree (shared)
  "inputs": ["repro/test_x.py"],       files outside the repo that commands read,
                                       relative to the manifest (part of the digest)
  "timeout": 900,                      seconds per command
  "claims": [
    {"id": "A1", "text": "...", "type": "current",
     "command": "pytest tests/x.py -q",
     "expected": {"base": "pass"},
     "observed": {"base": "pass"}},
    {"id": "A2", "type": "changed", "command": "...",
     "expected": {"base": "fail", "head": "pass"}},
    {"id": "A3", "type": "guards", "command": "...", "mutation": "mut/a3.diff",
     "expected": {"head": "pass", "mutant": "fail"}},
    {"id": "A4", "type": "untouched", "paths": ["src/models"]},
    {"id": "A5", "type": "decision", "source": "hub decisions/D2"},
    {"id": "A6", "type": "risk", "how_to_observe": "query ..."}
  ]
}

"pass" = exit 0; "fail" = any other exit.

Limit: the script proves each command's outcome in one run, not that the
command tests what the text claims, and not that a flaky command would give
the same outcome again. Mutation claims and human review narrow that gap. The
digest covers the manifest, its patches and its declared inputs, not a file a
command reads without declaring it.
"""
import argparse
import hashlib
import json
import os
import re
import secrets
import shutil
import signal
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True  # leave no __pycache__ in the plugin directory
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import omama_vacuity  # noqa: E402  vendored from Omama, see VENDORED.md

EXECUTABLE_TYPES = {"current", "changed", "preserved", "guards", "performance", "untouched", "other"}
NON_EXECUTABLE_TYPES = {"decision": "source", "risk": "how_to_observe"}
TREES = ("base", "head", "mutant")
# What each typed claim means, exactly. A claim with any other expectation is
# type `other` (or `performance`), which checks only what it declares.
CONTRACTS = {
    "current": {"base": "pass"},
    "changed": {"base": "fail", "head": "pass"},
    "preserved": {"base": "pass", "head": "pass"},
    "guards": {"head": "pass", "mutant": "fail"},
}
# Omama's deny-list is `true`, `:` and `echo`; `printf` cannot fail either.
EXTRA_VACUOUS = {"printf"}
# A pipe (`|` or `|&`; not `||`, not the `>|` redirection).
PIPE = re.compile(r"(?<![|>])\|&?(?!\|)")
# Every command runs with pipefail on, so a pipe in it reports any failing
# stage. The only forms that may name pipefail are the ones turning it on
# (`set -o pipefail`, `set -euo pipefail`, `set -e -o pipefail`); any other
# mention of it, and any `+o`-style flag, may turn it off.
PIPEFAIL_ON = re.compile(r"\bset(?:\s+-[A-Za-z]+)*\s+-[A-Za-z]*o\s+pipefail\b")
PIPEFAIL_WORD = re.compile(r"pipefail")
PLUS_O = re.compile(r"(?:^|\s)\+[A-Za-z]*o(?=\s|$)")
# A word-starting `#` begins a comment (bash's rule outside quotes).
COMMENT_START = " \t\n;&|()<>"
SETUP_FAILED = "CHIRON-SETUP-FAILED"
BAD = ("DIVERGES", "VACUOUS", "ERROR", "AGENT-DIVERGES", "NOT-RUN")
GATE_DEFAULT_BUDGET = 600.0  # Omama's receipt gate when OMAMA_VERIFY_TIMEOUT is unset


class InvalidManifest(Exception):
    pass


class RunError(Exception):
    """One command could not run as the manifest says (its tree, its setup, or
    its containment failed). The claim is ERROR; the rest of the run goes on."""


class Refusal(Exception):
    """A reason not to run at all, printed as `<code>: <message>` (exit 2)."""

    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def git(repo, *args):
    r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise InvalidManifest(f"git {' '.join(args)}: {r.stderr.strip()}")
    return r.stdout.strip()


def vacuity_reasons(command):
    """Why `command` cannot fail; empty when it can. Omama's check, plus printf
    and pipes that pipefail does not reach."""
    found = omama_vacuity.vacuity_violations(command)
    if found:
        return found
    line = omama_vacuity.LINE_CONTINUATION.sub("", command.strip())
    for raw in omama_vacuity.SEGMENT_OPERATORS.split(line):
        segment = raw.strip(omama_vacuity.SEGMENT_EDGE_CHARS)
        if omama_vacuity._segment_first_word(segment) in EXTRA_VACUOUS:
            return [f"segment {segment!r} begins with printf, which cannot fail"]
    problem = pipe_out_of_reach(line)
    if problem:
        return [f"command {command.strip()!r} {problem}. Bash reports only a pipeline's last "
                "status unless pipefail is on, so `pytest | tail` would pass when pytest fails"]
    return []


def pipe_out_of_reach(line):
    """Why a pipe in `line` might hide a failure although every command runs with
    pipefail on, or None. Pipes are looked for everywhere; only what pipefail
    provably reaches is trusted."""
    if "|" not in line:
        return None
    if quoted_pipe(line):
        return ("has a | that is quoted, escaped, after a heredoc, or inside quoting this check "
                "does not follow. That is data, often for another shell, which does not inherit "
                "pipefail. Rewrite it without (grep -E 'a|b' becomes grep -e a -e b)")
    if PIPE.search(line):
        on = [m.span() for m in PIPEFAIL_ON.finditer(line)]
        if PLUS_O.search(line) or any(not any(a <= m.start() < b for a, b in on)
                                      for m in PIPEFAIL_WORD.finditer(line)):
            return "may turn pipefail off (a `+o` flag, or pipefail named outside `set -o pipefail`)"
    return None


def quoted_pipe(line):
    """True when a `|` is inside quotes or escaped, or when the quoting cannot be
    followed: an unclosed quote, a `$(` or backtick inside double quotes, or a
    heredoc. Comments are skipped. When in doubt, True."""
    i, n, quote = 0, len(line), None
    while i < n:
        ch, nxt = line[i], line[i + 1:i + 2]
        if quote is None:
            if ch == "\\":
                if nxt == "|":
                    return True
                i += 2
                continue
            if ch == "#" and (i == 0 or line[i - 1] in COMMENT_START):
                end = line.find("\n", i)
                if end < 0:
                    break
                i = end
                continue
            if ch == "<" and nxt == "<":
                return True
            if ch in "'\"":
                quote = ch
            elif ch == "$" and nxt == "'":
                quote, i = "$'", i + 1
        elif ch == "|":
            return True
        elif quote == "'":
            if ch == "'":
                quote = None
        elif ch == "\\":
            if nxt == "|":
                return True
            i += 2
            continue
        elif ch == ("'" if quote == "$'" else '"'):
            quote = None
        elif quote == '"' and (ch == "`" or (ch == "$" and nxt == "(")):
            return True
        i += 1
    return quote is not None


def validate(m):
    if not isinstance(m.get("claims"), list) or not m["claims"]:
        raise InvalidManifest("'claims' must be a non-empty list")
    if not m.get("base"):
        raise InvalidManifest("'base' is required")
    inputs = m.get("inputs", [])
    if not isinstance(inputs, list) or not all(isinstance(p, str) and p for p in inputs):
        raise InvalidManifest("'inputs' must be a list of file paths")
    ids = set()
    for c in m["claims"]:
        cid = c.get("id")
        if not cid or cid in ids:
            raise InvalidManifest(f"missing or duplicate id: {cid!r}")
        ids.add(cid)
        if not c.get("text"):
            raise InvalidManifest(f"{cid}: 'text' is required")
        ctype = c.get("type")
        if ctype in NON_EXECUTABLE_TYPES:
            field = NON_EXECUTABLE_TYPES[ctype]
            if not c.get(field):
                raise InvalidManifest(f"{cid}: type {ctype} requires '{field}'")
            continue
        if ctype not in EXECUTABLE_TYPES:
            raise InvalidManifest(f"{cid}: unknown type {ctype!r}")
        if ctype == "untouched":
            if not c.get("paths"):
                raise InvalidManifest(f"{cid}: type untouched requires 'paths'")
            continue
        expected = c.get("expected") or {}
        if not c.get("command") or not expected:
            raise InvalidManifest(f"{cid}: requires 'command' and 'expected'")
        for tree, value in expected.items():
            if tree not in TREES or value not in ("pass", "fail"):
                raise InvalidManifest(f"{cid}: invalid expected {tree}={value!r}")
        contract = CONTRACTS.get(ctype)
        if contract is not None and expected != contract:
            raise InvalidManifest(
                f"{cid}: type {ctype} means expected {json.dumps(contract)}, exactly; got "
                f"{json.dumps(expected)}. Use type 'other' for any other combination.")
        if "mutant" in expected and not c.get("mutation"):
            raise InvalidManifest(f"{cid}: expected.mutant requires 'mutation' (a patch file)")
        if c.get("mutation") and "mutant" not in expected:
            raise InvalidManifest(f"{cid}: 'mutation' is given but nothing expects the mutant")
        observed = c.get("observed") or {}
        for tree, value in observed.items():
            if tree not in expected or value not in ("pass", "fail"):
                raise InvalidManifest(f"{cid}: observed {tree}={value!r} is not a tree this claim runs")


def digest_of(path, m):
    """sha256 over the manifest bytes and every file outside the repo the claims read."""
    manifest_dir = os.path.dirname(path)
    paths = set(m.get("inputs", []))
    paths.update(c["mutation"] for c in m["claims"] if c.get("mutation"))
    h = hashlib.sha256()
    with open(path, "rb") as f:
        h.update(hashlib.sha256(f.read()).digest())
    for rel in sorted(paths):
        try:
            with open(os.path.join(manifest_dir, rel), "rb") as f:
                content = hashlib.sha256(f.read()).digest()
        except OSError as e:
            raise InvalidManifest(f"input {rel!r} cannot be read: {e.strerror}")
        name = rel.encode("utf-8")
        h.update(len(name).to_bytes(4, "big") + name + content)
    return h.hexdigest()


def omama_card(repo):
    """The card Omama's gate would read for this repository, or None."""
    configured = os.environ.get("OMAMA_CARD", "").strip()
    if configured:
        return configured
    card = os.path.join(repo, "CARD.yaml")
    return card if os.path.exists(card) else None


def gate_budget(card):
    """(seconds, source) of the time Omama's gate gives a verify here, or (None, None)."""
    raw = os.environ.get("OMAMA_VERIFY_TIMEOUT", "").strip()
    if raw:
        try:
            return float(raw), "OMAMA_VERIFY_TIMEOUT"
        except ValueError:
            raise Refusal("BAD-BUDGET", f"OMAMA_VERIFY_TIMEOUT={raw!r} is not a number of seconds")
    if card:
        return GATE_DEFAULT_BUDGET, "the Omama gate's default"
    return None, None


def find_bash():
    """The bash every claim runs under, as an absolute path. On Windows,
    CreateProcess looks in System32 before PATH, so a bare "bash" there is WSL's
    launcher, which runs the claim in Linux and loses `$var` expansion."""
    path = shutil.which("bash")
    if not path:
        raise Refusal("NO-BASH", "no bash on PATH; the claims run with bash -c")
    if os.name == "nt" and os.path.normcase(path).endswith(os.path.normcase(r"\System32\bash.exe")):
        raise Refusal("NO-BASH", f"the first bash on PATH is WSL's launcher ({path}); put Git Bash "
                                 "before System32 on PATH")
    return path


def unrepresentable_state(repo):
    """Parts of the working tree a snapshot would silently drop: uncommitted
    changes or untracked files inside a submodule (the snapshot records only the
    submodule's commit). Untracked nested repositories are found in the snapshot
    itself (snapshot_worktree). Returns one description per path."""
    r = subprocess.run(["git", "-C", repo, "status", "--porcelain=v2", "--ignore-submodules=none",
                        "--untracked-files=normal"], capture_output=True, text=True)
    if r.returncode != 0:
        raise InvalidManifest(f"git status: {r.stderr.strip()}")
    found = []
    for entry in r.stdout.splitlines():
        kind = entry[:1]
        if kind in ("1", "2"):
            fields = entry.split(" ", 9 if kind == "2" else 8)
            state, path = fields[2], fields[-1].split("\t")[0]
            if state.startswith("S") and (state[2] == "M" or state[3] == "U"):
                found.append(f"{path} (changes inside a submodule)")
    return found


def gitlinks(text):
    """Paths recorded as gitlinks (mode 160000) in `ls-files -s -z` or `ls-tree -r -z` output."""
    return {entry.split("\t", 1)[1] for entry in text.split("\0")
            if entry.startswith("160000 ") and "\t" in entry}


def snapshot_worktree(repo, head_sha, tmp):
    """Commit the working tree as it is, without touching it: HEAD plus tracked
    changes plus untracked files .gitignore does not exclude, staged into a
    throwaway index. Only git objects are written; the user's index, refs and
    files stay as they are. Returns (commit, paths that differ from HEAD)."""
    env = dict(os.environ, GIT_INDEX_FILE=os.path.join(tmp, "snapshot.index"),
               GIT_AUTHOR_NAME="chiron", GIT_AUTHOR_EMAIL="chiron@localhost",
               GIT_COMMITTER_NAME="chiron", GIT_COMMITTER_EMAIL="chiron@localhost",
               GIT_AUTHOR_DATE="@0 +0000", GIT_COMMITTER_DATE="@0 +0000")

    def g(*args):
        r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, env=env)
        if r.returncode != 0:
            raise InvalidManifest(f"snapshot: git {' '.join(args)}: {r.stderr.strip()}")
        return r.stdout.strip()

    g("read-tree", head_sha)
    g("add", "-A")
    # `add -A` stages an untracked repository, at any depth, as a bare gitlink:
    # only its commit, none of its files. git status may not even list it (an
    # untracked directory hides what is below it), so look at what was staged.
    added = sorted(gitlinks(g("ls-files", "-s", "-z")) - gitlinks(g("ls-tree", "-r", "-z", head_sha)))
    if added:
        raise Refusal("UNSUPPORTED-WORKTREE",
                      "head is WORKTREE, but a snapshot would not contain: "
                      + "; ".join(f"{p} (an untracked repository, recorded only as its commit)"
                                  for p in added)
                      + ". Commit those changes, or verify a committed head.")
    tree = g("write-tree")
    commit = g("commit-tree", tree, "-p", head_sha, "-m", "chiron: snapshot of the working tree")
    changed = g("diff", "--name-status", "--no-renames", head_sha, commit)
    return commit, [line.replace("\t", " ") for line in changed.splitlines()]


def fresh_tree(repo, sha, links, tmp, name):
    """A disposable worktree at `sha`, for one command on one tree."""
    dest = os.path.join(tmp, name)
    git(repo, "worktree", "add", "--detach", dest, sha)
    for link in links:
        src = os.path.join(repo, link)
        try:
            if os.path.exists(src) and not os.path.exists(os.path.join(dest, link)):
                os.symlink(src, os.path.join(dest, link))
        except OSError as e:
            problem = drop_tree(repo, dest)
            raise RunError(f"links: cannot link {link!r} into the tree ({e.strerror}). If the "
                           "path is tracked, link the path it points to instead"
                           + (f"; {problem}" if problem else ""))
    return dest


def drop_tree(repo, dest):
    """Remove a disposable worktree. Returns None, or why it could not be removed."""
    r = subprocess.run(["git", "-C", repo, "worktree", "remove", "--force", dest],
                       capture_output=True, text=True)
    if r.returncode != 0 or os.path.exists(dest):
        return f"cleanup failed, {dest} is still there: {r.stderr.strip() or 'not removed'}"
    return None


def changed_files(cwd):
    """Tracked files a command changed in its disposable tree (reported, never reused)."""
    r = subprocess.run(["git", "-C", cwd, "status", "--porcelain", "--untracked-files=no"],
                       capture_output=True, text=True)
    return [line[3:] for line in r.stdout.splitlines()] if r.returncode == 0 else []


class _WindowsJob:
    """A Windows job object holding a command and every process it starts, so a
    timeout can end all of them: Git Bash's children are not reachable from
    their parent's PID, which is what `taskkill /T` walks."""

    def __init__(self, proc):
        import ctypes
        self.k32 = ctypes.WinDLL("kernel32", use_last_error=True)
        self.k32.CreateJobObjectW.restype = ctypes.c_void_p
        self.handle = self.k32.CreateJobObjectW(None, None)
        assigned = bool(self.handle) and bool(self.k32.AssignProcessToJobObject(
            ctypes.c_void_p(self.handle), ctypes.c_void_p(int(proc._handle))))
        if not assigned:
            # still suspended: end it before it runs a single instruction
            error = ctypes.get_last_error()
            proc.kill()
            self.close()
            raise RunError(f"could not place the command in a Windows job object (error {error}), "
                           "so a timeout could not stop everything it starts; it was not run")
        # the process was created suspended so nothing escapes before it joins the job
        ctypes.WinDLL("ntdll").NtResumeProcess(ctypes.c_void_p(int(proc._handle)))

    def kill(self, proc):
        if self.handle:
            self.k32.TerminateJobObject(__import__("ctypes").c_void_p(self.handle), 1)
        else:
            proc.kill()

    def close(self):
        if self.handle:
            self.k32.CloseHandle(__import__("ctypes").c_void_p(self.handle))
            self.handle = None


def claim_script(command, setup, nonce):
    """The bash script for one command. `setup` must run to its end and finish
    with status 0: a failing simple command (the ERR trap), a failing last
    statement, or a setup that exits early never reaches the done marker, and
    the claim is ERROR. The command then runs in a subshell with pipefail on and
    the `errexit` setting `setup` left; its own status is reported on stderr
    under the nonce, so an `exit` or an EXIT trap left by setup cannot change
    the outcome the verifier reads. Every marker starts on a line of its own:
    output that does not end with a newline cannot swallow it."""
    def say(text):
        return f'{{ echo; echo "{text}"; }} >&2'

    lines = []
    if setup:
        lines += [f"trap '{say(SETUP_FAILED)}; exit 125' ERR", setup,
                  "__chiron_setup=$?", "trap - ERR",
                  f'[ "$__chiron_setup" = 0 ] || {{ {say("its last statement returned $__chiron_setup")}; '
                  f'{say(SETUP_FAILED)}; exit 125; }}',
                  say(f"CHIRON-SETUP-DONE-{nonce}")]
    lines += ["__chiron_opts=$-", "set +e -o pipefail", "(",
              'case $__chiron_opts in *e*) set -e;; esac', command, ")",
              "__chiron_status=$?", say(f"CHIRON-STATUS-{nonce}=$__chiron_status")]
    return "\n".join(lines)


def run(command, cwd, setup, timeout, bash):
    """(exit code or None on timeout, output tail). A timeout kills the command and
    everything it started (its process group; on Windows, its job), so a child it
    left behind cannot hold the run open."""
    nonce = secrets.token_hex(8)
    script = claim_script(command, setup, nonce)
    windows = os.name == "nt"
    proc = subprocess.Popen([bash, "-c", script], cwd=cwd, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True, start_new_session=not windows,
                            creationflags=0x4 if windows else 0)  # CREATE_SUSPENDED
    try:
        job = _WindowsJob(proc) if windows else None
    except RunError:
        proc.communicate()
        raise
    try:
        out, err = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            if job:
                job.kill(proc)
            else:
                os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        try:
            proc.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            pass
        return None, f"TIMEOUT after {timeout:.0f}s"
    finally:
        if job:
            job.close()
    lines = [line for line in out.splitlines() + err.splitlines()
             if line.strip() and nonce not in line and SETUP_FAILED not in line]
    tail = "\n".join(lines[-15:])
    if setup and f"CHIRON-SETUP-DONE-{nonce}" not in err:
        if SETUP_FAILED in err:
            raise RunError("setup failed before the command ran: " + tail)
        raise RunError("setup did not finish (it exited or ended the shell before the command "
                       f"ran, exit {proc.returncode}): " + tail)
    status = re.findall(rf"^CHIRON-STATUS-{nonce}=(\d+)$", err, re.M)
    if not status:
        raise RunError("the command's status was not reported: it ended the claim's shell "
                       f"(exit {proc.returncode}): " + tail)
    return int(status[-1]), tail


def describe(entry):
    if entry.get("budget_stop"):
        return "stopped at the budget"
    if "got" in entry:
        return entry["got"] or "timeout"
    return entry.get("error") or entry.get("output") or entry.get("skipped")


def parse_args(argv):
    p = argparse.ArgumentParser(prog="verify_claims.py", description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("manifest")
    p.add_argument("--only", help="comma-separated claim ids to run")
    p.add_argument("--no-receipt", action="store_true", help="do not write the receipt")
    pin = p.add_mutually_exclusive_group()
    pin.add_argument("--pin", metavar="DIGEST", help="refuse unless the claims match this digest")
    pin.add_argument("--unpinned", action="store_true",
                     help="in a repository with an Omama card, run before the claims are approved")
    p.add_argument("--digest", action="store_true", help="print the digest to pin, and exit")
    p.add_argument("--budget", type=float, metavar="SECONDS", help="total time for the whole run")
    return p.parse_args(argv[1:])


def main(argv):
    args = parse_args(argv)
    start = time.monotonic()
    path = os.path.abspath(args.manifest)

    try:
        with open(path, encoding="utf-8") as f:
            m = json.load(f)
        validate(m)
        digest = digest_of(path, m)
        if args.digest:
            print(digest)
            return 0
        if args.pin and args.pin.strip().lower() != digest:
            raise Refusal("MANIFEST-CHANGED",
                          f"the claims are not the approved ones: digest {digest}, pinned "
                          f"{args.pin.strip()}. Show the human what changed and pin the new "
                          "digest, or restore the approved manifest, patches and inputs.")
        only = set(args.only.split(",")) if args.only else None
        unknown = sorted(only - {c["id"] for c in m["claims"]}) if only else []
        if unknown:
            raise InvalidManifest(f"--only names unknown claim ids: {', '.join(unknown)}")
        manifest_dir = os.path.dirname(path)
        repo = os.path.join(manifest_dir, m["repo"]) if m.get("repo") else os.getcwd()
        repo = git(os.path.abspath(repo), "rev-parse", "--show-toplevel")
        base_sha = git(repo, "rev-parse", m["base"] + "^{commit}")
        head_ref = m.get("head", "WORKTREE")
        head_sha = git(repo, "rev-parse", ("HEAD" if head_ref == "WORKTREE" else head_ref) + "^{commit}")
        card = omama_card(repo)
        if card and not (args.pin or args.unpinned):
            raise Refusal("PIN-REQUIRED",
                          f"this repository has an Omama card ({card}). A card's verify pins the "
                          "approved claims: --pin <digest> (print it with --digest). For a run "
                          "before approval, pass --unpinned.")
        gate_seconds, gate_source = gate_budget(card)
        if args.budget is not None:
            budget, budget_source = args.budget, "--budget"
            if gate_seconds is not None and args.budget > gate_seconds:
                print(f"WARNING: --budget {args.budget:g}s exceeds {gate_source} "
                      f"({gate_seconds:g}s); under the gate, the gate stops this run first.",
                      file=sys.stderr)
        else:
            budget, budget_source = gate_seconds, gate_source
        if budget is not None and budget <= 0:
            raise Refusal("BAD-BUDGET", f"the budget must be positive: {budget:g}s from {budget_source}")
        bash = find_bash()
        if head_ref == "WORKTREE":
            dropped = unrepresentable_state(repo)
            if dropped:
                raise Refusal("UNSUPPORTED-WORKTREE",
                              "head is WORKTREE, but a snapshot would not contain: "
                              f"{'; '.join(dropped)}. Commit those changes, or verify a committed head.")
    except (InvalidManifest, OSError, json.JSONDecodeError) as e:
        print(f"MANIFEST-ERROR: {e}", file=sys.stderr)
        return 2
    except Refusal as e:
        print(f"{e.code}: {e}", file=sys.stderr)
        return 2

    if card and args.unpinned:
        print("UNPINNED: these claims are not pinned to an approved digest. "
              "A card's verify never uses --unpinned.", file=sys.stderr)
    deadline = None if budget is None else start + budget - min(30.0, budget * 0.05)
    on_worktree = head_ref == "WORKTREE"
    setup = m.get("setup", "")
    links = m.get("links", [])
    timeout = int(m.get("timeout", 900))
    claims = [c for c in m["claims"] if only is None or c["id"] in only]
    omitted = [c["id"] for c in m["claims"] if only is not None and c["id"] not in only]

    tmp = tempfile.mkdtemp(prefix="chiron-")
    results = []
    cleanup_errors = []
    snapshot_paths = []
    head_commit = head_sha
    try:
        if on_worktree:
            head_sha, snapshot_paths = snapshot_worktree(repo, head_commit, tmp)
        diff_sha = hashlib.sha256(git(repo, "diff", "--binary", base_sha, head_sha).encode()).hexdigest()
        head_tree = git(repo, "rev-parse", head_sha + "^{tree}")
        trees = {"base": base_sha, "head": head_sha, "mutant": head_sha}
        run_no = 0

        for c in claims:
            r = {"id": c["id"], "type": c["type"], "text": c["text"], "runs": {}}
            ctype = c["type"]
            if ctype in NON_EXECUTABLE_TYPES:
                r["status"] = "NOT-EXECUTABLE"
                r["reference"] = c[NON_EXECUTABLE_TYPES[ctype]]
                results.append(r)
                continue
            if deadline is not None and deadline - time.monotonic() < 1:
                r["status"] = "NOT-RUN"
                r["reason"] = "the time budget ran out before this claim"
                results.append(r)
                continue
            if ctype == "untouched":
                touched = git(repo, "diff", "--name-only", base_sha, head_sha, "--", *c["paths"])
                r["status"] = "MATCH" if not touched else "DIVERGES"
                r["runs"]["diff"] = {"output": touched or "(no files)"}
                results.append(r)
                continue
            reasons = vacuity_reasons(c["command"])
            if reasons:
                r["status"] = "VACUOUS"
                r["reason"] = reasons[0]
                results.append(r)
                continue
            outcomes = []
            for tree, expected in c["expected"].items():
                left = None if deadline is None else deadline - time.monotonic()
                if left is not None and left < 1:
                    r["runs"][tree] = {"skipped": "time budget exhausted"}
                    outcomes.append("not-run")
                    continue
                run_no += 1
                limit = timeout if left is None else min(timeout, left)
                code, tail, touched, entry, cwd = None, "", [], None, None
                try:
                    cwd = fresh_tree(repo, trees[tree], links, tmp, f"run{run_no}-{tree}")
                    if tree == "mutant":
                        patch = os.path.join(manifest_dir, c["mutation"])
                        ap = subprocess.run(["git", "-C", cwd, "apply", patch], capture_output=True, text=True)
                        if ap.returncode != 0:
                            entry = {"error": "mutation did not apply: " + ap.stderr.strip()}
                    if entry is None:
                        code, tail = run(c["command"], cwd, setup, limit, bash)
                        if tree != "mutant":
                            touched = changed_files(cwd)
                except RunError as e:
                    entry = {"error": str(e)}
                finally:
                    problem = drop_tree(repo, cwd) if cwd else None
                if entry is None:
                    got = None if code is None else ("pass" if code == 0 else "fail")
                    entry = {"exit": code, "got": got, "expected": expected, "tail": tail}
                    if touched:
                        entry["changed_tracked_files"] = touched
                    recorded = (c.get("observed") or {}).get(tree)
                    if recorded is not None:
                        entry["agent_recorded"] = recorded
                    if got is None and limit < timeout:
                        entry["budget_stop"] = True
                if problem:
                    entry["cleanup_error"] = problem
                    cleanup_errors.append(problem)
                r["runs"][tree] = entry
                if problem or "error" in entry:
                    outcomes.append("error")
                elif entry["got"] is None:
                    outcomes.append("not-run" if entry.get("budget_stop") else "error")
                elif entry["got"] != expected:
                    outcomes.append("diverges")
                elif entry.get("agent_recorded") not in (None, entry["got"]):
                    outcomes.append("agent-diverges")
                else:
                    outcomes.append("match")
            r["status"] = next((s.upper() for s in ("error", "diverges", "not-run", "agent-diverges")
                                if s in outcomes), "MATCH")
            results.append(r)
    except InvalidManifest as e:
        print(f"GIT-ERROR: {e}", file=sys.stderr)
        return 2
    except Refusal as e:
        print(f"{e.code}: {e}", file=sys.stderr)
        return 2
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        subprocess.run(["git", "-C", repo, "worktree", "prune"], capture_output=True)

    elapsed = time.monotonic() - start
    width = max(len(r["id"]) for r in results)
    snap = f" (snapshot of the working tree on {head_commit[:12]})" if on_worktree else ""
    print(f"base {base_sha[:12]}  head {head_sha[:12]}{snap}  "
          f"diff {diff_sha[:12]}  digest {digest[:12]}{'' if args.pin else ' (unpinned)'}")
    for r in results:
        detail = ", ".join(f"{k}={describe(v)}" for k, v in r["runs"].items())
        print(f"{r['status']:<15} {r['id']:<{width}}  {r['text'][:70]}" + (f"  [{detail}]" if detail else ""))
    not_run = [r["id"] for r in results if r["status"] == "NOT-RUN"]
    if budget is not None:
        print(f"budget: {elapsed:.0f}s of {budget:g}s ({budget_source})")
    if not_run:
        print(f"NOT-RUN: {', '.join(not_run)} did not finish within the {budget:g}s budget. This is a "
              "time-budget stop, not a failed claim; under Omama's gate it shows as VERIFY-RED. Raise "
              "OMAMA_VERIFY_TIMEOUT (the gate reads it too), or split the run with --only.")
    for problem in cleanup_errors:
        print(f"CLEANUP-FAILED: {problem}", file=sys.stderr)

    bad = [r for r in results if r["status"] in BAD]
    if bad:
        verdict = "DOES-NOT-MATCH"
    elif omitted:
        verdict = "PARTIAL-MATCH"
        print(f"PARTIAL: ran {len(claims)} of {len(m['claims'])} claims; omitted {', '.join(omitted)}. "
              "A partial run never verifies the manifest (exit 3).")
    else:
        verdict = "MATCH"
    if not args.no_receipt:
        receipt = {
            "manifest": path,
            "manifest_digest": digest,
            "pinned": bool(args.pin),
            "base": base_sha,
            "head": head_sha,
            "head_source": "working-tree-snapshot" if on_worktree else "commit",
            "head_commit": head_commit,
            "head_tree": head_tree,
            "snapshot": {
                "includes": "HEAD, tracked changes, and untracked files .gitignore does not exclude",
                "excludes": "ignored files",
                "paths_changed_from_head_commit": snapshot_paths,
            } if on_worktree else None,
            "diff_sha256": diff_sha,
            "coverage": {
                "complete": not omitted and not not_run,
                "selected": [c["id"] for c in claims],
                "omitted": omitted,
                "not_run": not_run,
            },
            "budget": None if budget is None else {"seconds": budget, "source": budget_source},
            "elapsed_seconds": round(elapsed, 1),
            "verdict": verdict,
            "claims": results,
        }
        with open(path.rsplit(".", 1)[0] + ".receipt.json", "w", encoding="utf-8") as f:
            json.dump(receipt, f, ensure_ascii=False, indent=2)
    if bad:
        return 1
    return 3 if omitted else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
