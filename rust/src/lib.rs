//! Typed wrappers over the land CLI.
//!
//! Every call runs `land ... --json`, reads the one JSON object it prints on stdout and returns it; a non-zero exit
//! becomes a typed error carrying land's fix and docs. No network code: the CLI does all of that, with your login or
//! LAND_TOKEN.
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;
use std::fmt;
use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Stdio};

/// Which exit the CLI made.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    /// exit 1: a branch was refused, a check failed, or an add was refused. `answer` still holds what landed.
    Refused,
    /// exit 2: a usage or local error; `fix` is the command that fixes it.
    Usage,
    /// exit 3: land is still working; make the same call again to wait.
    StillRunning,
    /// exit 4: land could not check (an engine or infrastructure error); make the same call again.
    CouldNotCheck,
    /// any other exit, or the CLI did not start (then `code` is -1).
    Other,
}

/// A non-zero exit of the CLI. `answer` is the whole JSON object it printed.
#[derive(Debug, Clone)]
pub struct LandError {
    pub kind: Kind,
    pub message: String,
    pub code: i32,
    /// the command that fixes it, or the call to make again
    pub fix: Option<String>,
    pub docs: Option<String>,
    pub answer: Value,
}

impl fmt::Display for LandError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}
impl std::error::Error for LandError {}

/// Map an exit code and the CLI's JSON to the typed error (for callers that run the CLI themselves).
pub fn error_for(code: i32, answer: Value) -> LandError {
    let s = |k: &str| answer.get(k).and_then(Value::as_str).map(str::to_owned);
    LandError {
        kind: match code {
            1 => Kind::Refused,
            2 => Kind::Usage,
            3 => Kind::StillRunning,
            4 => Kind::CouldNotCheck,
            _ => Kind::Other,
        },
        message: s("error").unwrap_or_else(|| format!("land exited {code}")),
        code,
        fix: s("fix").or_else(|| s("again")),
        docs: s("docs"),
        answer,
    }
}

pub type Result<T = Value> = std::result::Result<T, LandError>;

/// `land check`'s switches: `onto` checks against that branch, and `restore` also writes the output of each passing
/// `keep` line into the working tree.
#[derive(Default, Clone, Debug)]
pub struct CheckOptions {
    pub onto: Option<String>,
    pub restore: bool,
}

/// `land verify`'s optional checks.
#[derive(Default, Clone, Debug)]
pub struct VerifyOptions {
    pub policy: Option<String>,
    pub protected: Option<String>,
    pub repo: Option<String>,
}

/// Runs the land CLI. `Land::default()` runs `land` on PATH in this process's working directory.
#[derive(Debug, Clone, Default)]
pub struct Land {
    /// the land executable (default: land on PATH)
    pub bin: Option<PathBuf>,
    /// the repository to run in (default: this process's working directory)
    pub cwd: Option<PathBuf>,
    /// extra environment for the CLI, e.g. LAND_TOKEN
    pub env: BTreeMap<String, String>,
}

impl Land {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn cwd(mut self, dir: impl Into<PathBuf>) -> Self {
        self.cwd = Some(dir.into());
        self
    }

    pub fn env(mut self, key: impl Into<String>, value: impl Into<String>) -> Self {
        self.env.insert(key.into(), value.into());
        self
    }

    /// Run `land <args> --json` and return its JSON; a non-zero exit returns the typed error.
    pub fn run<S: AsRef<str>>(&self, args: &[S], stdin: &str) -> Result {
        let failed = |e: std::io::Error| error_for(-1, json!({ "error": format!("land did not start: {e}") }));
        let mut cmd = Command::new(self.bin.clone().unwrap_or_else(|| "land".into()));
        // the words after -- belong to the command it names, so --json goes before it
        let at = args.iter().position(|a| a.as_ref() == "--").unwrap_or(args.len());
        cmd.args(args[..at].iter().map(AsRef::as_ref)).arg("--json").args(args[at..].iter().map(AsRef::as_ref)).envs(&self.env);
        if let Some(dir) = &self.cwd {
            cmd.current_dir(dir);
        }
        let mut child = cmd.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().map_err(failed)?;
        // a CLI that exits without reading its stdin closes the pipe; that is not an error of the call
        let _ = child.stdin.take().map(|mut pipe| pipe.write_all(stdin.as_bytes()));
        let out = child.wait_with_output().map_err(failed)?;
        let code = out.status.code().unwrap_or(-1);
        let stdout = String::from_utf8_lossy(&out.stdout);
        let answer = match stdout.trim().lines().last() {
            None => Value::Object(Map::new()),
            Some(last) => serde_json::from_str(last).unwrap_or_else(|_| {
                let err = String::from_utf8_lossy(&out.stderr);
                let tail: String = err.trim().chars().rev().take(500).collect::<Vec<_>>().into_iter().rev().collect();
                json!({ "error": format!("land printed no JSON (exit {code}): {tail}") })
            }),
        };
        // a command run in a held job exits with its own code, which is an answer and not an error of land's
        let ran = args.first().is_some_and(|a| a.as_ref() == "shell") && answer.get("exit").is_some();
        if code != 0 && !ran {
            return Err(error_for(code, answer));
        }
        Ok(answer)
    }

    /// Merge branches onto a target on land and prove the result. Exit 1 (some refused) is [`Kind::Refused`]. Run
    /// `answer["local"]["push"]` to move the target.
    pub fn merge<S: AsRef<str>>(&self, branches: &[S], onto: &str) -> Result {
        let mut a = vec!["merge"];
        a.extend(branches.iter().map(AsRef::as_ref));
        a.extend(["--onto", onto]);
        self.run(&a, "")
    }

    /// Test the working tree on land, uncommitted edits included: every test, or only the named units. Moves no
    /// branch. A failing test is [`Kind::Refused`].
    pub fn check(&self, units: &[&str], o: &CheckOptions) -> Result {
        let mut a = vec!["check"];
        a.extend(units);
        if let Some(onto) = &o.onto {
            a.extend(["--onto", onto]);
        }
        if o.restore {
            a.push("--restore");
        }
        self.run(&a, "")
    }

    /// Build on land's Linux and copy the result into this checkout: a `keep` line of `.land/tests` by name (`unit`),
    /// or a Rust binary (`bin`).
    pub fn build(&self, unit: Option<&str>, bin: Option<&str>) -> Result {
        let mut a = vec!["build"];
        a.extend(unit);
        if let Some(b) = bin {
            a.extend(["--bin", b]);
        }
        self.run(&a, "")
    }

    /// Stop a check, merge or add that is still running (`job` in a [`Kind::StillRunning`] answer).
    pub fn cancel(&self, job: &str) -> Result {
        self.run(&["cancel", job], "")
    }

    /// Connect this repository, once.
    pub fn add(&self) -> Result {
        self.run(&["add"], "")
    }

    /// Who this machine is signed in as, this month's usage, recent merges and a dashboard link.
    pub fn status(&self) -> Result {
        self.run(&["status"], "")
    }

    /// Check a commit's or tree's attestation offline against land's public keys (`pubkey`, a keys file).
    pub fn verify(&self, reference: &str, pubkey: &str, o: &VerifyOptions) -> Result {
        let mut a = vec!["verify".to_string(), reference.to_string(), "--pubkey".into(), pubkey.to_string()];
        for (k, v) in [("--policy", &o.policy), ("--protected", &o.protected), ("--repo", &o.repo)] {
            if let Some(v) = v {
                a.extend([k.to_string(), v.clone()]);
            }
        }
        self.run(&a, "")
    }

    /// The policy hash `verify` can pin, from the .land files committed at `reference`. Offline, no keys needed.
    pub fn print_policy(&self, reference: &str) -> Result {
        self.run(&["verify", reference, "--print-policy"], "")
    }

    /// Whether land checks this repository's GitHub pull requests itself; `Some(true)`/`Some(false)` turns it on or off
    /// (the repository's owner only).
    pub fn github(&self, on: Option<bool>) -> Result {
        match on {
            None => self.run(&["github"], ""),
            Some(true) => self.run(&["github", "on"], ""),
            Some(false) => self.run(&["github", "off"], ""),
        }
    }

    /// What would make this repository's CI faster, measured by land on its recent merges.
    pub fn advise(&self) -> Result {
        self.run(&["advise"], "")
    }

    /// Tell land what it did wrong (no code, no secrets); land's answer comes back once.
    pub fn report(&self, title: &str, body: Option<&str>, job: Option<&str>) -> Result {
        let mut a = vec!["report".to_string(), "--title".into(), title.to_string()];
        if let Some(b) = body {
            a.extend(["--body".into(), b.to_string()]);
        }
        if let Some(j) = job {
            a.extend(["--job".into(), j.to_string()]);
        }
        self.run(&a, "")
    }

    /// Your reports and land's replies.
    pub fn reports(&self) -> Result {
        self.run(&["report", "--list"], "")
    }

    /// The account's repositories.
    pub fn repos(&self) -> Repos<'_> {
        Repos { land: self }
    }

    /// Your own machines that run this repository's tests.
    pub fn runners(&self) -> Runners<'_> {
        Runners { land: self }
    }

    /// Failed `runs-on: land` jobs that are still held, so you can look inside. Off until an admin turns it on.
    pub fn shell(&self) -> Shell<'_> {
        Shell { land: self }
    }

    /// The whole output of each test that failed in the last check, merge or add on this machine, or of the named one.
    /// To run one again with your local changes, use [`Land::check`] with its name.
    pub fn logs(&self, name: Option<&str>) -> Result {
        let mut a = vec!["logs"];
        a.extend(name);
        self.run(&a, "")
    }

    /// This repository's secrets. A value goes on stdin, never in an argument.
    pub fn secrets(&self) -> Secrets<'_> {
        Secrets { land: self }
    }
}

pub struct Repos<'a> {
    land: &'a Land,
}

impl Repos<'_> {
    pub fn list(&self) -> Result {
        self.land.run(&["repo", "list"], "")
    }
    /// Delete one from the account (kept: `land add` in it brings it back). Owner only, not a LAND_TOKEN.
    pub fn rm(&self, name: &str) -> Result {
        self.land.run(&["repo", "rm", name, "--yes"], "")
    }
}

pub struct Runners<'a> {
    land: &'a Land,
}

impl Runners<'_> {
    pub fn list(&self) -> Result {
        self.land.run(&["runner", "list"], "")
    }
    /// Connect this machine, or the one ssh calls `host`. With a label it takes only the lines of `.land/tests` that
    /// say `;; on=LABEL`.
    pub fn add(&self, host: Option<&str>, label: Option<&str>) -> Result {
        let mut a = vec!["runner", "add"];
        a.extend(host);
        if let Some(l) = label {
            a.extend(["--label", l]);
        }
        self.land.run(&a, "")
    }
    /// The command to paste on a machine instead. It holds the machine's token, so treat it as a secret.
    pub fn command(&self, label: Option<&str>) -> Result {
        let mut a = vec!["runner", "add", "--print"];
        if let Some(l) = label {
            a.extend(["--label", l]);
        }
        self.land.run(&a, "")
    }
    /// By name or id: it gets no more work.
    pub fn rm(&self, name: &str) -> Result {
        self.land.run(&["runner", "rm", name], "")
    }
}

pub struct Shell<'a> {
    land: &'a Land,
}

impl Shell<'_> {
    pub fn list(&self) -> Result {
        self.land.run(&["shell"], "")
    }
    pub fn enable(&self, on: bool) -> Result {
        self.land.run(&["shell", if on { "on" } else { "off" }], "")
    }
    /// Run one shell line in a held job. `exit` and `output` are in the answer; a non-zero exit is not an error.
    pub fn run(&self, job: &str, command: &str) -> Result {
        self.land.run(&["shell", job, "--", command], "")
    }
    /// Let the machine go now.
    pub fn end(&self, job: &str) -> Result {
        self.land.run(&["shell", job, "--end"], "")
    }
}

pub struct Secrets<'a> {
    land: &'a Land,
}

impl Secrets<'_> {
    /// Store one secret.
    pub fn set(&self, name: &str, value: &str) -> Result {
        self.land.run(&["secret", "set", name], value)
    }
    /// No stored value: a fresh token for every job, such as `oidc:sts.amazonaws.com`.
    pub fn set_from(&self, name: &str, source: &str) -> Result {
        self.land.run(&["secret", "set", name, "--from", source], "")
    }
    /// Store every NAME=value line of a .env text.
    pub fn set_many(&self, dotenv: &str) -> Result {
        self.land.run(&["secret", "set"], dotenv)
    }
    pub fn list(&self) -> Result {
        self.land.run(&["secret", "list"], "")
    }
    pub fn rm(&self, name: &str) -> Result {
        self.land.run(&["secret", "rm", name], "")
    }
}
