"""Typed wrappers over the land CLI.

Every call spawns ``land ... --json``, reads the one JSON object it prints on stdout and returns it; a non-zero exit
raises a typed error carrying land's ``fix`` and ``docs``. No network code: the CLI does all of that, with your login
or LAND_TOKEN.
"""
from __future__ import annotations

import json
import os
import subprocess
from typing import Any, Dict, List, Optional, Sequence, TypedDict

__all__ = ["Land", "LandError", "RefusedError", "UsageError", "StillRunningError", "CouldNotCheckError", "error_for"]


class RanUnit(TypedDict, total=False):
    name: str
    state: str  # "ran", "failed", "rerun", "not_run"
    seconds: float
    why: str
    exit: int
    output: str


class Tests(TypedDict, total=False):
    total: int
    ran: int
    carried: int
    failed: int
    ran_units: List[RanUnit]


class Change(TypedDict, total=False):
    """One file a landing changes on the target. A binary file has no line counts."""

    path: str
    status: str  # added, deleted, modified or renamed
    # "from" (the old path of a rename) is a Python keyword: read it as change["from"]
    added: int
    removed: int
    binary: bool


class Changes(TypedDict, total=False):
    """What a landing changes on the target: git's own counts of the target against the result."""

    files: int
    added: int
    removed: int
    entries: List[Change]  # at most 500 files; ``more`` says how many are left out
    more: int


class MergeAnswer(TypedDict, total=False):
    changes: Changes  # absent when nothing landed
    landed: List[str]
    refused: List[Dict[str, Any]]
    result: str  # the commit to push
    push: str  # the exact push command
    tests: Tests


class AddAnswer(TypedDict, total=False):
    added: bool
    dry_run: bool
    repo: str
    suggest: List[Dict[str, Any]]  # recipes to start from, when the tree has no .land/tests and no workflow


class LogsAnswer(TypedDict, total=False):
    failing: List[Dict[str, Any]]
    probe: Dict[str, Any]


class LandError(Exception):
    """A non-zero exit of the CLI. ``answer`` is the whole JSON object it printed."""

    def __init__(self, message: str, code: int, fix: Optional[str], docs: Optional[str], answer: Dict[str, Any]):
        super().__init__(message)
        self.code, self.fix, self.docs, self.answer = code, fix, docs, answer


class RefusedError(LandError):
    """exit 1: some branch was refused, a local test failed, or an add was refused. ``answer`` still holds what landed."""


class UsageError(LandError):
    """exit 2: a usage or local error; ``fix`` is the command that fixes it."""


class StillRunningError(LandError):
    """exit 3: land is still working; run the same call again to wait (``answer['again']``, ``answer['job']``)."""


class CouldNotCheckError(LandError):
    """exit 4: land could not check (an engine or infrastructure error): run the same call again."""


_BY_CODE = {1: RefusedError, 2: UsageError, 3: StillRunningError, 4: CouldNotCheckError}


def error_for(code: int, answer: Dict[str, Any]) -> LandError:
    """Map an exit code and the CLI's JSON to the typed error."""
    s = lambda k: answer[k] if isinstance(answer.get(k), str) else None  # noqa: E731
    cls = _BY_CODE.get(code, LandError)
    return cls(s("error") or f"land exited {code}", code, s("fix") or s("again"), s("docs"), answer)


class StatusAnswer(TypedDict, total=False):
    """``land status``: who this machine is signed in as, this month's usage, recent merges, a dashboard link."""

    account: str
    plan: str
    computeMinutes: float
    includedMinutes: int
    dashboard: str


class _Repos:
    def __init__(self, land: "Land"):
        self._land = land

    def list(self) -> Dict[str, Any]:
        """Each repository of the account: its name, landed and refused merges, last merge."""
        return self._land.run(["repo", "list"])

    def rm(self, name: str) -> Dict[str, Any]:
        """Delete one from the account (kept: ``land add`` in it brings it back). Only the owner; not a LAND_TOKEN."""
        return self._land.run(["repo", "rm", name, "--yes"])


class _Planes:
    def __init__(self, land: "Land"):
        self._land = land

    def list(self) -> Dict[str, Any]:
        """The account's self-hosted data planes. Making one needs the owner's browser: run ``land plane create``."""
        return self._land.run(["plane", "list"])

    def rm(self, plane_id: Optional[str] = None, repo: Optional[str] = None) -> Dict[str, Any]:
        """Remove a plane (and unregister its repositories), or with ``repo`` unregister one repository."""
        return self._land.run(["plane", "rm", *(["--repo", repo] if repo else [plane_id or ""])])


class _Secrets:
    def __init__(self, land: "Land"):
        self._land = land

    def set(self, name: str, value: str) -> Dict[str, Any]:
        """Store one secret. The value goes on stdin, never in an argument."""
        return self._land.run(["secret", "set", name], stdin=value)

    def set_many(self, dotenv: str) -> Dict[str, Any]:
        """Store every NAME=value line of a .env text."""
        return self._land.run(["secret", "set"], stdin=dotenv)

    def list(self) -> Dict[str, Any]:
        return self._land.run(["secret", "list"])

    def rm(self, name: str) -> Dict[str, Any]:
        return self._land.run(["secret", "rm", name])


class Land:
    def __init__(self, bin: str = "land", cwd: Optional[str] = None, env: Optional[Dict[str, str]] = None):
        self.bin, self.cwd, self.env = bin, cwd, env or {}
        self.secrets = _Secrets(self)
        self.repos = _Repos(self)
        self.planes = _Planes(self)

    def run(self, args: Sequence[str], stdin: str = "") -> Dict[str, Any]:
        """Run ``land <args> --json`` and return its JSON; a non-zero exit raises the typed error."""
        p = subprocess.run([self.bin, *args, "--json"], cwd=self.cwd, env={**os.environ, **self.env},
                           input=stdin, capture_output=True, text=True)
        lines = p.stdout.strip().splitlines()
        try:
            answer = json.loads(lines[-1]) if lines else {}
        except json.JSONDecodeError:
            answer = {"error": f"land printed no JSON (exit {p.returncode}): {p.stderr.strip()[-500:]}"}
        if p.returncode != 0:
            raise error_for(p.returncode, answer)
        return answer

    def merge(self, branches: Sequence[str], onto: str, result_tree: bool = False, fresh: bool = False) -> MergeAnswer:
        """Merge branches onto a target on land and prove the result. Exit 1 (some refused) raises RefusedError.
        ``fresh`` runs every test command, carrying none (a nightly run that catches flaky tests)."""
        return self.run(["merge", *branches, "--onto", onto, *(["--result", "tree"] if result_tree else []),
                         *(["--fresh"] if fresh else [])])  # type: ignore[return-value]

    def add(self, dry_run: bool = False, plane: Optional[str] = None) -> AddAnswer:
        """Connect this repository (or preview with dry_run). land sizes a check and bounds its time itself; a
        ``.land/tests`` line's ``;; cpu=N`` sizes that line."""
        return self.run(["add", *(["--dry-run"] if dry_run else []), *(["--plane", plane] if plane else [])])  # type: ignore[return-value]

    def status(self) -> StatusAnswer:
        """Who this machine is signed in as, this month's usage, recent merges and a dashboard link."""
        return self.run(["status"])  # type: ignore[return-value]

    def logs(self, name: Optional[str] = None, run: Optional[str] = None) -> LogsAnswer:
        """The output of the tests the last merge refused; with ``run``, a command in that test's view on land's runner
        (with your local changes). This replaces the old ``local()``: land runs tests only in its own view."""
        return self.run(["logs", *([name] if name else []), *(["--run", run] if run is not None else [])])  # type: ignore[return-value]

    def verify(self, ref: str, pubkey: str, policy: Optional[str] = None, protected: Optional[str] = None,
               repo: Optional[str] = None) -> Dict[str, Any]:
        """Check a commit's or tree's attestation offline against land's public keys (``pubkey``, a keys file)."""
        a = ["verify", ref, "--pubkey", pubkey]
        for k, v in (("--policy", policy), ("--protected", protected), ("--repo", repo)):
            if v:
                a += [k, v]
        return self.run(a)

    def github(self, on: Optional[bool] = None) -> Dict[str, Any]:
        """Whether land checks this repository's GitHub pull requests itself; ``on=True``/``False`` turns it on or off
        (the repository's owner only)."""
        return self.run(["github", *([] if on is None else ["on" if on else "off"])])

    def advise(self) -> Dict[str, Any]:
        """What would make this repository's CI faster, measured by land on its recent merges."""
        return self.run(["advise"])

    def report(self, title: str, body: Optional[str] = None, job: Optional[str] = None) -> Dict[str, Any]:
        """Tell land what it did wrong (no code, no secrets); land's answer comes back once."""
        return self.run(["report", "--title", title, *(["--body", body] if body else []), *(["--job", job] if job else [])])

    def reports(self) -> Dict[str, Any]:
        """Your reports and land's replies."""
        return self.run(["report", "--list"])
