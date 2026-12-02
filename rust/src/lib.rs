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
    /// exit 1: some branch was refused, a local test failed, or an add was refused. `answer` still holds what landed.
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

/// `land merge`'s switches: `result_tree` prints the proven tree instead of building a local commit, and `fresh` runs
/// every test command, carrying none (a nightly run that catches flaky tests).
#[derive(Default, Clone, Debug)]
pub struct MergeOptions {
    pub result_tree: bool,
    pub fresh: bool,
}

/// `land add`'s switches. land sizes a check and bounds its time itself; a `.land/tests` line's `;; cpu=N` sizes that
/// line.
#[derive(Default, Clone, Debug)]
pub struct AddOptions {
    pub dry_run: bool,
    pub plane: Option<String>,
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
        cmd.args(args.iter().map(AsRef::as_ref)).arg("--json").envs(&self.env);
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
        if code != 0 {
            return Err(error_for(code, answer));
        }
        Ok(answer)
    }

    /// Merge branches onto a target on land and prove the result. Exit 1 (some refused) is [`LandError::Refused`].
    pub fn merge<S: AsRef<str>>(&self, branches: &[S], onto: &str, o: &MergeOptions) -> Result {
        let mut a = vec!["merge".to_string()];
        a.extend(branches.iter().map(|b| b.as_ref().to_string()));
        a.extend(["--onto".into(), onto.to_string()]);
        if o.result_tree {
            a.extend(["--result".into(), "tree".into()]);
        }
        if o.fresh {
            a.push("--fresh".into());
        }
        self.run(&a, "")
    }

    /// Connect this repository (or preview with `dry_run`).
    pub fn add(&self, o: &AddOptions) -> Result {
        let mut a = vec!["add".to_string()];
        if o.dry_run {
            a.push("--dry-run".into());
        }
        if let Some(p) = &o.plane {
            a.extend(["--plane".into(), p.clone()]);
        }
        self.run(&a, "")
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

    /// The account's self-hosted data planes. Making one needs the owner's browser: `land plane create`.
    pub fn planes(&self) -> Planes<'_> {
        Planes { land: self }
    }

    /// (This replaces the old `local`: land runs tests only in its own view.)
    /// The output of the tests the last merge refused (all, or the named one); with `run`, a command in that test's
    /// view on land's runner.
    pub fn logs(&self, name: Option<&str>, run: Option<&str>) -> Result {
        let mut a = vec!["logs"];
        a.extend(name);
        if let Some(cmd) = run {
            a.extend(["--run", cmd]);
        }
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

pub struct Planes<'a> {
    land: &'a Land,
}

impl Planes<'_> {
    pub fn list(&self) -> Result {
        self.land.run(&["plane", "list"], "")
    }
    /// Remove a plane (and unregister its repositories), or with `repo` unregister one repository.
    pub fn rm(&self, id: Option<&str>, repo: Option<&str>) -> Result {
        match repo {
            Some(r) => self.land.run(&["plane", "rm", "--repo", r], ""),
            None => self.land.run(&["plane", "rm", id.unwrap_or("")], ""),
        }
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
