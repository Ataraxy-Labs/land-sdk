// Typed wrappers over the land CLI. Every call spawns `land … --json`, reads the one JSON object it prints on stdout,
// and returns it typed; a non-zero exit becomes a typed error carrying land's `fix` and `docs`. No network code: the
// CLI does all of that, with your login or LAND_TOKEN.
import { spawn } from "node:child_process"

export interface LandOptions {
  /** the land executable (default: `land` on PATH) */
  bin?: string
  /** the repository to run in (default: this process's working directory) */
  cwd?: string
  /** extra environment for the CLI, e.g. { LAND_TOKEN: "lk_…" } */
  env?: Record<string, string>
}

/** How many tests there are, how many ran, and how many were carried because nothing they read changed. */
export interface Tests {
  total?: number
  ran?: number
  carried?: number
  [k: string]: unknown
}

/** One test that failed. `why` is set when it is not your change: `already_failing` or `flaky`. */
export interface Failing {
  test?: string
  output?: string
  why?: string
  [k: string]: unknown
}

export interface MergeAnswer {
  landed: string[]
  /** the branches that are not in the result: who, why, and for a test failure the failing tests */
  refused: Array<{ who?: string; why?: string; failing?: Failing[]; [k: string]: unknown }>
  /** the merge commit land built in your repository */
  result?: string
  /** `push` is the exact command that moves the target to the result; absent when nothing landed */
  local?: { commit?: string; push?: string; tree?: string; ref?: string; [k: string]: unknown }
  tests?: Tests
  [k: string]: unknown
}

/** `land check` and `land build`. `restored` is there when files came back into the working tree. */
export interface CheckAnswer {
  ok?: boolean
  state?: string
  tests?: Tests
  failing?: Failing[]
  units?: Array<Record<string, unknown>>
  restored?: unknown
  [k: string]: unknown
}

/** `land status`: who this machine is signed in as, this month's usage, recent merges and a dashboard link. */
export interface StatusAnswer {
  signed_in?: boolean
  owner?: string
  agent?: string
  /** this month: landed, refused, computeMinutes, freeMinutes, estimatedChargeUsd and more */
  usage?: Record<string, unknown> | null
  recent?: Array<Record<string, unknown>> | null
  dashboard?: string
  [k: string]: unknown
}

export interface AddAnswer {
  added?: boolean
  repo?: string
  branch?: string
  tree?: string
  failing?: Failing[]
  [k: string]: unknown
}

export interface LogsAnswer {
  /** the command the answer is from, such as "land merge" */
  of?: string
  /** `probe` is the command that runs the test again */
  failing?: Array<{ branch?: string; test: string; output: string; why?: string; probe?: string; [k: string]: unknown }>
  [k: string]: unknown
}

/** A command run in a held job: its own exit code, and what it printed. */
export interface ShellAnswer {
  exit: number
  output: string
}

/** A non-zero exit of the CLI. `answer` is the whole JSON object it printed. */
export class LandError extends Error {
  readonly code: number
  readonly fix: string | undefined
  readonly docs: string | undefined
  readonly answer: Record<string, unknown>
  constructor(message: string, code: number, fix: string | undefined, docs: string | undefined, answer: Record<string, unknown>) {
    super(message)
    this.name = new.target.name
    this.code = code
    this.fix = fix
    this.docs = docs
    this.answer = answer
  }
}
/** exit 1: a branch was refused, a check failed, or an add was refused. `answer` still holds what landed. */
export class RefusedError extends LandError {}
/** exit 2: a usage or local error; `fix` is the command that fixes it */
export class UsageError extends LandError {}
/** exit 3: land is still working; run the same call again to wait (`answer.again`, `answer.job`) */
export class StillRunningError extends LandError {}
/** exit 4: land could not check (an engine or infrastructure error): run the same call again */
export class CouldNotCheckError extends LandError {}

const BY_CODE: Record<number, typeof LandError> = { 1: RefusedError, 2: UsageError, 3: StillRunningError, 4: CouldNotCheckError }

/** Map an exit code and the CLI's JSON to the typed error (exported for callers that run the CLI themselves). */
export function errorFor(code: number, answer: Record<string, unknown>): LandError {
  const str = (k: string) => (typeof answer[k] === "string" ? (answer[k] as string) : undefined)
  const Cls = BY_CODE[code] ?? LandError
  return new Cls(str("error") ?? `land exited ${code}`, code, str("fix") ?? str("again"), str("docs"), answer)
}

/** `--json` goes before a `--`, whose words belong to the command it names. */
function withJson(args: string[]): string[] {
  const at = args.indexOf("--")
  return at < 0 ? [...args, "--json"] : [...args.slice(0, at), "--json", ...args.slice(at)]
}

export class Land {
  private readonly opts: LandOptions
  constructor(opts: LandOptions = {}) {
    this.opts = opts
  }

  /** Run `land <args> --json` and return its JSON; a non-zero exit throws the typed error. */
  async run<T = Record<string, unknown>>(args: string[], stdin?: string): Promise<T> {
    const child = spawn(this.opts.bin ?? "land", withJson(args), {
      cwd: this.opts.cwd,
      env: { ...process.env, ...this.opts.env },
      stdio: ["pipe", "pipe", "pipe"],
    })
    let out = ""
    let err = ""
    child.stdout.on("data", (d) => (out += d))
    child.stderr.on("data", (d) => (err += d))
    child.stdin.end(stdin ?? "")
    const code: number = await new Promise((resolve, reject) => {
      child.on("error", reject)
      child.on("close", (c) => resolve(c ?? -1))
    })
    let answer: Record<string, unknown>
    try {
      answer = JSON.parse(out.trim().split("\n").pop() || "{}")
    } catch {
      answer = { error: `land printed no JSON (exit ${code}): ${err.trim().slice(-500)}` }
    }
    // a command run in a held job exits with its own code, which is an answer and not an error of land's
    if (code !== 0 && !(args[0] === "shell" && typeof answer.exit === "number")) throw errorFor(code, answer)
    return answer as T
  }

  /** Merge branches onto a target on land and prove the result. Exit 1 (some refused) throws RefusedError.
   *  Run `answer.local.push` to move the target. */
  merge(branches: string[], onto: string): Promise<MergeAnswer> {
    return this.run<MergeAnswer>(["merge", ...branches, "--onto", onto])
  }

  /** Test the working tree on land, uncommitted edits included: every test, or only the named ones. Moves no branch.
   *  A failing test throws RefusedError. `restore` also writes the output of each passing `keep` line here. */
  check(units: string[] = [], opts: { onto?: string; restore?: boolean } = {}): Promise<CheckAnswer> {
    return this.run<CheckAnswer>(["check", ...units, ...(opts.onto ? ["--onto", opts.onto] : []), ...(opts.restore ? ["--restore"] : [])])
  }

  /** Build on land's Linux and copy the result into this checkout: a `keep` line of .land/tests by name, or a Rust
   *  binary with `bin`. */
  build(opts: { unit?: string; bin?: string } = {}): Promise<CheckAnswer> {
    return this.run<CheckAnswer>(["build", ...(opts.unit ? [opts.unit] : []), ...(opts.bin ? ["--bin", opts.bin] : [])])
  }

  /** Stop a check, merge or add that is still running (`job` of a StillRunningError's answer). */
  cancel(job: string): Promise<Record<string, unknown>> {
    return this.run(["cancel", job])
  }

  /** Connect this repository, once. */
  add(): Promise<AddAnswer> {
    return this.run<AddAnswer>(["add"])
  }

  /** Who this machine is signed in as, this month's usage, recent merges and a dashboard link. */
  status(): Promise<StatusAnswer> {
    return this.run<StatusAnswer>(["status"])
  }

  /** The whole output of each test that failed in the last check, merge or add on this machine, or of the named one.
   *  To run one again with your local changes, use `check([name])`. */
  logs(name?: string): Promise<LogsAnswer> {
    return this.run<LogsAnswer>(["logs", ...(name ? [name] : [])])
  }

  /** Check a commit's or tree's attestation offline against land's public keys (`pubkey`, a keys file). */
  verify(ref: string, pubkey: string, opts: { policy?: string; protected?: string; repo?: string } = {}): Promise<Record<string, unknown>> {
    const a = ["verify", ref, "--pubkey", pubkey]
    if (opts.policy) a.push("--policy", opts.policy)
    if (opts.protected) a.push("--protected", opts.protected)
    if (opts.repo) a.push("--repo", opts.repo)
    return this.run(a)
  }

  /** The policy hash `verify` can pin, from the .land files committed at `ref`. Offline, no keys needed. */
  printPolicy(ref: string): Promise<Record<string, unknown>> {
    return this.run(["verify", ref, "--print-policy"])
  }

  /** Whether land checks this repository's GitHub pull requests itself; `true`/`false` turns it on or off (owner only). */
  github(on?: boolean): Promise<Record<string, unknown>> {
    return this.run(["github", ...(on === undefined ? [] : [on ? "on" : "off"])])
  }

  /** What would make this repository's CI faster, measured by land on its recent merges. */
  advise(): Promise<Record<string, unknown>> {
    return this.run(["advise"])
  }

  /** Tell land what it did wrong (no code, no secrets); land's answer comes back once. */
  report(title: string, opts: { body?: string; job?: string } = {}): Promise<Record<string, unknown>> {
    return this.run(["report", "--title", title, ...(opts.body ? ["--body", opts.body] : []), ...(opts.job ? ["--job", opts.job] : [])])
  }

  /** Your reports and land's replies. */
  reports(): Promise<Record<string, unknown>> {
    return this.run(["report", "--list"])
  }

  /** The account's repositories; `rm` deletes one (kept: `land add` in it brings it back). Owner only. */
  readonly repos = {
    list: () => this.run(["repo", "list"]),
    rm: (name: string) => this.run(["repo", "rm", name, "--yes"]),
  }

  /** Your own machines that run this repository's tests. */
  readonly runners = {
    list: () => this.run<{ repo: string; runners: Array<Record<string, unknown>> }>(["runner", "list"]),
    /** connect this machine, or the one ssh calls `host`; with a label it takes only the lines that say `;; on=LABEL` */
    add: (opts: { host?: string; label?: string } = {}) =>
      this.run(["runner", "add", ...(opts.host ? [opts.host] : []), ...(opts.label ? ["--label", opts.label] : [])]),
    /** the command to paste on a machine instead. It holds the machine's token, so treat it as a secret */
    command: (opts: { label?: string } = {}) =>
      this.run<{ repo: string; id: string; command: string }>(["runner", "add", "--print", ...(opts.label ? ["--label", opts.label] : [])]),
    /** by name or id: it gets no more work */
    rm: (name: string) => this.run(["runner", "rm", name]),
  }

  /** Failed `runs-on: land` jobs that are still held, so you can look inside. Off until an admin turns it on. */
  readonly shell = {
    list: () => this.run<{ on: boolean; held: Array<{ job: number; name: string; left: number }>; repo: string }>(["shell"]),
    enable: (on: boolean) => this.run(["shell", on ? "on" : "off"]),
    /** run one shell line in a held job. Its exit code is in the answer, and a non-zero one does not throw */
    run: (job: number | string, command: string) => this.run<ShellAnswer>(["shell", String(job), "--", command]),
    /** let the machine go now */
    end: (job: number | string) => this.run(["shell", String(job), "--end"]),
  }

  /** This repository's secrets. A value goes on stdin, never in an argument. */
  readonly secrets = {
    set: (name: string, value: string) => this.run<{ set: string; repo: string }>(["secret", "set", name], value),
    /** no stored value: a fresh token for every job, such as `oidc:sts.amazonaws.com` */
    setFrom: (name: string, source: string) => this.run<{ set: string; from: string; repo: string }>(["secret", "set", name, "--from", source]),
    /** every NAME=value line of a .env text */
    setMany: (dotenv: string) => this.run<{ set: string[]; repo: string }>(["secret", "set"], dotenv),
    list: () => this.run<{ secrets: string[]; repo: string }>(["secret", "list"]),
    rm: (name: string) => this.run<{ removed: string; repo: string }>(["secret", "rm", name]),
  }
}
