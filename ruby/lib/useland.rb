# frozen_string_literal: true

# Typed wrappers over the land CLI.
#
# Every call runs `land ... --json`, reads the one JSON object it prints on stdout and returns it as a Hash; a non-zero
# exit raises a typed error carrying land's fix and docs. No network code: the CLI does all of that, with your login
# or LAND_TOKEN.
require "json"
require "open3"

module Useland
  # A non-zero exit of the CLI. `answer` is the whole JSON object it printed.
  class LandError < StandardError
    attr_reader :code, :fix, :docs, :answer

    def initialize(message, code, fix, docs, answer)
      super(message)
      @code, @fix, @docs, @answer = code, fix, docs, answer
    end
  end

  # exit 1: a branch was refused, a check failed, or an add was refused. `answer` still holds what landed.
  class RefusedError < LandError; end
  # exit 2: a usage or local error; `fix` is the command that fixes it.
  class UsageError < LandError; end
  # exit 3: land is still working; make the same call again to wait.
  class StillRunningError < LandError; end
  # exit 4: land could not check (an engine or infrastructure error); make the same call again.
  class CouldNotCheckError < LandError; end

  BY_CODE = { 1 => RefusedError, 2 => UsageError, 3 => StillRunningError, 4 => CouldNotCheckError }.freeze

  # Map an exit code and the CLI's JSON to the typed error (for callers that run the CLI themselves).
  def self.error_for(code, answer)
    s = ->(k) { answer[k].is_a?(String) ? answer[k] : nil }
    BY_CODE.fetch(code, LandError).new(s["error"] || "land exited #{code}", code, s["fix"] || s["again"], s["docs"], answer)
  end

  # This repository's secrets. A value goes on stdin, never in an argument.
  class Secrets
    def initialize(land) = @land = land

    # Store one secret.
    def set(name, value) = @land.run(["secret", "set", name], stdin: value)
    # No stored value: a fresh token for every job, such as "oidc:sts.amazonaws.com".
    def set_from(name, source) = @land.run(["secret", "set", name, "--from", source])
    # Store every NAME=value line of a .env text.
    def set_many(dotenv) = @land.run(%w[secret set], stdin: dotenv)
    def list = @land.run(%w[secret list])
    def rm(name) = @land.run(["secret", "rm", name])
  end

  # The account's repositories.
  class Repos
    def initialize(land) = @land = land

    def list = @land.run(%w[repo list])
    # Delete one from the account (kept: `land add` in it brings it back). Owner only, not a LAND_TOKEN.
    def rm(name) = @land.run(["repo", "rm", name, "--yes"])
  end

  # Your own machines that run this repository's tests.
  class Runners
    def initialize(land) = @land = land

    def list = @land.run(%w[runner list])
    # Connect this machine, or the one ssh calls `host`. With a label it takes only the lines of .land/tests that say
    # `;; on=LABEL`.
    def add(host = nil, label: nil) = @land.run(["runner", "add", *host, *(label ? ["--label", label] : [])])
    # The command to paste on a machine instead. It holds the machine's token, so treat it as a secret.
    def command(label: nil) = @land.run(["runner", "add", "--print", *(label ? ["--label", label] : [])])
    # By name or id: it gets no more work.
    def rm(name) = @land.run(["runner", "rm", name])
  end

  # Failed `runs-on: land` jobs that are still held, so you can look inside. Off until an admin turns it on.
  class Shell
    def initialize(land) = @land = land

    def list = @land.run(%w[shell])
    def enable(on) = @land.run(["shell", on ? "on" : "off"])
    # Run one shell line in a held job. "exit" and "output" are in the answer; a non-zero exit does not raise.
    def run(job, command) = @land.run(["shell", job.to_s, "--", command])
    # Let the machine go now.
    def end(job) = @land.run(["shell", job.to_s, "--end"])
  end

  # Runs the land CLI. With no arguments it runs `land` on PATH in this process's working directory.
  class Land
    attr_reader :secrets, :repos, :runners, :shell

    def initialize(bin: "land", cwd: nil, env: {})
      @bin, @cwd, @env = bin, cwd, env
      @secrets = Secrets.new(self)
      @repos = Repos.new(self)
      @runners = Runners.new(self)
      @shell = Shell.new(self)
    end

    # Run `land <args> --json` and return its JSON; a non-zero exit raises the typed error.
    def run(args, stdin: "")
      opts = { stdin_data: stdin }
      opts[:chdir] = @cwd if @cwd
      at = args.index("--") || args.length # the words after -- belong to the command it names
      out, err, status = Open3.capture3(@env, @bin, *args[...at], "--json", *args[at..], **opts)
      last = out.strip.lines.last
      answer =
        begin
          last ? JSON.parse(last) : {}
        rescue JSON::ParserError
          { "error" => "land printed no JSON (exit #{status.exitstatus}): #{err.strip[-500..] || err.strip}" }
        end
      # a command run in a held job exits with its own code, which is an answer and not an error of land's
      ran = args.first == "shell" && answer.key?("exit")
      raise Useland.error_for(status.exitstatus, answer) unless status.success? || ran

      answer
    end

    # Merge branches onto a target on land and prove the result. Exit 1 (some refused) raises RefusedError. Run
    # answer["local"]["push"] to move the target.
    def merge(branches, onto:) = run(["merge", *branches, "--onto", onto])

    # Test the working tree on land, uncommitted edits included: every test, or only the named units. Moves no branch.
    # A failing test raises RefusedError. restore: also writes the output of each passing `keep` line here.
    def check(units = [], onto: nil, restore: false)
      run(["check", *units, *(onto ? ["--onto", onto] : []), *(restore ? ["--restore"] : [])])
    end

    # Build on land's Linux and copy the result into this checkout: a `keep` line of .land/tests by name, or a Rust
    # binary with bin:.
    def build(unit = nil, bin: nil) = run(["build", *unit, *(bin ? ["--bin", bin] : [])])

    # Stop a check, merge or add that is still running ("job" in a StillRunningError's answer).
    def cancel(job) = run(["cancel", job])

    # Connect this repository, once.
    def add = run(["add"])

    # Who this machine is signed in as, this month's usage, recent merges and a dashboard link.
    def status = run(["status"])

    # Check a commit's or tree's attestation offline against land's public keys (pubkey, a keys file).
    def verify(ref, pubkey:, policy: nil, protected: nil, repo: nil)
      a = ["verify", ref, "--pubkey", pubkey]
      { "--policy" => policy, "--protected" => protected, "--repo" => repo }.each { |k, v| a.push(k, v) if v }
      run(a)
    end

    # The policy hash verify can pin, from the .land files committed at ref. Offline, no keys needed.
    def print_policy(ref) = run(["verify", ref, "--print-policy"])

    # Whether land checks this repository's GitHub pull requests itself; on: true/false turns it on or off (owner only).
    def github(on: nil) = run(["github", *(on.nil? ? [] : [on ? "on" : "off"])])

    # What would make this repository's CI faster, measured by land on its recent merges.
    def advise = run(["advise"])

    # Tell land what it did wrong (no code, no secrets); land's answer comes back once.
    def report(title, body: nil, job: nil)
      run(["report", "--title", title, *(body ? ["--body", body] : []), *(job ? ["--job", job] : [])])
    end

    # Your reports and land's replies.
    def reports = run(["report", "--list"])

    # The whole output of each test that failed in the last check, merge or add on this machine, or of the named one.
    # To run one again with your local changes, use check([name]).
    def logs(name = nil) = run(["logs", *name])
  end
end
