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


class Tests(TypedDict, total=False):
    """How many tests there are, how many ran, and how many were carried because nothing they read changed."""

    total: int
    ran: int
    carried: int


class Local(TypedDict, total=False):
    commit: str
    push: str  # the exact command that moves the target to the result
    tree: str
    ref: str


class MergeAnswer(TypedDict, total=False):
    landed: List[str]
    refused: List[Dict[str, Any]]  # each with who, why, and for a test failure failing
    result: str  # the merge commit land built in your repository
    local: Local  # no "push" when nothing landed
    tests: Tests


class CheckAnswer(TypedDict, total=False):
    """``land check`` and ``land build``. ``restored`` is there when files came back into the working tree."""

    ok: bool
    state: str
    tests: Tests
    failing: List[Dict[str, Any]]
    units: List[Dict[str, Any]]
    restored: Any


class AddAnswer(TypedDict, total=False):
    added: bool
    repo: str
    branch: str
    tree: str
    failing: List[Dict[str, Any]]


class LogsAnswer(TypedDict, total=False):
    of: str  # the command the answer is from, such as "land merge"
    failing: List[Dict[str, Any]]  # branch, test, output, why, and probe: the command that runs the test again


class LandError(Exception):
    """A non-zero exit of the CLI. ``answer`` is the whole JSON object it printed."""

    def __init__(self, message: str, code: int, fix: Optional[str], docs: Optional[str], answer: Dict[str, Any]):
        super().__init__(message)
        self.code, self.fix, self.docs, self.answer = code, fix, docs, answer


class RefusedError(LandError):
    """exit 1: a branch was refused, a check failed, or an add was refused. ``answer`` still holds what landed."""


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

    signed_in: bool
    owner: str
    agent: str
    usage: Optional[Dict[str, Any]]  # landed, refused, computeMinutes, freeMinutes, estimatedChargeUsd and more
    recent: Optional[List[Dict[str, Any]]]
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


class _Runners:
    """Your own machines that run this repository's tests."""

    def __init__(self, land: "Land"):
        self._land = land

    def list(self) -> Dict[str, Any]:
        return self._land.run(["runner", "list"])

    def add(self, host: Optional[str] = None, label: Optional[str] = None) -> Dict[str, Any]:
        """Connect this machine, or the one ssh calls ``host``. With a label it takes only the lines of .land/tests
        that say ``;; on=LABEL``."""
        return self._land.run(["runner", "add", *([host] if host else []), *(["--label", label] if label else [])])

    def command(self, label: Optional[str] = None) -> Dict[str, Any]:
        """The command to paste on a machine instead. It holds the machine's token, so treat it as a secret."""
        return self._land.run(["runner", "add", "--print", *(["--label", label] if label else [])])

    def rm(self, name: str) -> Dict[str, Any]:
        """By name or id: it gets no more work."""
        return self._land.run(["runner", "rm", name])


class _Shell:
    """Failed ``runs-on: land`` jobs that are still held, so you can look inside. Off until an admin turns it on."""

    def __init__(self, land: "Land"):
        self._land = land

    def list(self) -> Dict[str, Any]:
        return self._land.run(["shell"])

    def enable(self, on: bool) -> Dict[str, Any]:
        return self._land.run(["shell", "on" if on else "off"])

    def run(self, job: Any, command: str) -> Dict[str, Any]:
        """Run one shell line in a held job. ``exit`` and ``output`` are in the answer; a non-zero exit does not raise."""
        return self._land.run(["shell", str(job), "--", command])

    def end(self, job: Any) -> Dict[str, Any]:
        """Let the machine go now."""
        return self._land.run(["shell", str(job), "--end"])


class _Secrets:
    def __init__(self, land: "Land"):
        self._land = land

    def set(self, name: str, value: str) -> Dict[str, Any]:
        """Store one secret. The value goes on stdin, never in an argument."""
        return self._land.run(["secret", "set", name], stdin=value)

    def set_from(self, name: str, source: str) -> Dict[str, Any]:
        """No stored value: a fresh token for every job, such as ``oidc:sts.amazonaws.com``."""
        return self._land.run(["secret", "set", name, "--from", source])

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
        self.runners = _Runners(self)
        self.shell = _Shell(self)

    def run(self, args: Sequence[str], stdin: str = "") -> Dict[str, Any]:
        """Run ``land <args> --json`` and return its JSON; a non-zero exit raises the typed error."""
        args = list(args)
        at = args.index("--") if "--" in args else len(args)  # the words after -- belong to the command it names
        p = subprocess.run([self.bin, *args[:at], "--json", *args[at:]], cwd=self.cwd, env={**os.environ, **self.env},
                           input=stdin, capture_output=True, text=True)
        lines = p.stdout.strip().splitlines()
        try:
            answer = json.loads(lines[-1]) if lines else {}
        except json.JSONDecodeError:
            answer = {"error": f"land printed no JSON (exit {p.returncode}): {p.stderr.strip()[-500:]}"}
        # a command run in a held job exits with its own code, which is an answer and not an error of land's
        if p.returncode != 0 and not (args[:1] == ["shell"] and "exit" in answer):
            raise error_for(p.returncode, answer)
        return answer

    def merge(self, branches: Sequence[str], onto: str) -> MergeAnswer:
        """Merge branches onto a target on land and prove the result. Exit 1 (some refused) raises RefusedError.
        Run ``answer["local"]["push"]`` to move the target."""
        return self.run(["merge", *branches, "--onto", onto])  # type: ignore[return-value]

    def check(self, units: Sequence[str] = (), onto: Optional[str] = None, restore: bool = False) -> CheckAnswer:
        """Test the working tree on land, uncommitted edits included: every test, or only the named ones. Moves no
        branch. A failing test raises RefusedError. ``restore`` also writes the output of each passing ``keep`` line
        here."""
        return self.run(["check", *units, *(["--onto", onto] if onto else []),
                         *(["--restore"] if restore else [])])  # type: ignore[return-value]

    def build(self, unit: Optional[str] = None, bin: Optional[str] = None) -> CheckAnswer:
        """Build on land's Linux and copy the result into this checkout: a ``keep`` line of .land/tests by name, or a
        Rust binary with ``bin``."""
        return self.run(["build", *([unit] if unit else []), *(["--bin", bin] if bin else [])])  # type: ignore[return-value]

    def cancel(self, job: str) -> Dict[str, Any]:
        """Stop a check, merge or add that is still running (``answer["job"]`` of a StillRunningError)."""
        return self.run(["cancel", job])

    def add(self) -> AddAnswer:
        """Connect this repository, once."""
        return self.run(["add"])  # type: ignore[return-value]

    def status(self) -> StatusAnswer:
        """Who this machine is signed in as, this month's usage, recent merges and a dashboard link."""
        return self.run(["status"])  # type: ignore[return-value]

    def logs(self, name: Optional[str] = None) -> LogsAnswer:
        """The whole output of each test that failed in the last check, merge or add on this machine, or of the named
        one. To run one again with your local changes, use ``check([name])``."""
        return self.run(["logs", *([name] if name else [])])  # type: ignore[return-value]

    def verify(self, ref: str, pubkey: str, policy: Optional[str] = None, protected: Optional[str] = None,
               repo: Optional[str] = None) -> Dict[str, Any]:
        """Check a commit's or tree's attestation offline against land's public keys (``pubkey``, a keys file)."""
        a = ["verify", ref, "--pubkey", pubkey]
        for k, v in (("--policy", policy), ("--protected", protected), ("--repo", repo)):
            if v:
                a += [k, v]
        return self.run(a)

    def print_policy(self, ref: str) -> Dict[str, Any]:
        """The policy hash ``verify`` can pin, from the .land files committed at ``ref``. Offline, no keys needed."""
        return self.run(["verify", ref, "--print-policy"])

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
