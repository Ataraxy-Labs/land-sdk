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

  # exit 1: some branch was refused, a local test failed, or an add was refused. `answer` still holds what landed.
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

  # The account's self-hosted data planes. Making one needs the owner's browser: `land plane create`.
  class Planes
    def initialize(land) = @land = land

    def list = @land.run(%w[plane list])
    # Remove a plane (and unregister its repositories), or with repo: unregister one repository.
    def rm(id = nil, repo: nil) = @land.run(["plane", "rm", *(repo ? ["--repo", repo] : [id.to_s])])
  end

  # Runs the land CLI. With no arguments it runs `land` on PATH in this process's working directory.
  class Land
    attr_reader :secrets, :repos, :planes

    def initialize(bin: "land", cwd: nil, env: {})
      @bin, @cwd, @env = bin, cwd, env
      @secrets = Secrets.new(self)
      @repos = Repos.new(self)
      @planes = Planes.new(self)
    end

    # Run `land <args> --json` and return its JSON; a non-zero exit raises the typed error.
    def run(args, stdin: "")
      opts = { stdin_data: stdin }
      opts[:chdir] = @cwd if @cwd
      out, err, status = Open3.capture3(@env, @bin, *args, "--json", **opts)
      last = out.strip.lines.last
      answer =
        begin
          last ? JSON.parse(last) : {}
        rescue JSON::ParserError
          { "error" => "land printed no JSON (exit #{status.exitstatus}): #{err.strip[-500..] || err.strip}" }
        end
      raise Useland.error_for(status.exitstatus, answer) unless status.success?

      answer
    end

    # Merge branches onto a target on land and prove the result. Exit 1 (some refused) raises RefusedError.
    # fresh: runs every test command, carrying none (a nightly run that catches flaky tests).
    def merge(branches, onto:, result_tree: false, fresh: false)
      run(["merge", *branches, "--onto", onto, *(result_tree ? %w[--result tree] : []), *(fresh ? ["--fresh"] : [])])
    end

    # Connect this repository (or preview with dry_run). land sizes a check and bounds its time itself; a
    # .land/tests line's `;; cpu=N` sizes that line.
    def add(dry_run: false, plane: nil)
      run(["add", *(dry_run ? ["--dry-run"] : []), *(plane ? ["--plane", plane] : [])])
    end

    # Who this machine is signed in as, this month's usage, recent merges and a dashboard link.
    def status = run(["status"])

    # Check a commit's or tree's attestation offline against land's public keys (pubkey, a keys file).
    def verify(ref, pubkey:, policy: nil, protected: nil, repo: nil)
      a = ["verify", ref, "--pubkey", pubkey]
      { "--policy" => policy, "--protected" => protected, "--repo" => repo }.each { |k, v| a.push(k, v) if v }
      run(a)
    end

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

    # The output of the tests the last merge refused (all, or the named one); with `run`, a command in that test's
    # view on land's runner, with your local changes (this replaces the old `local`).
    def logs(name = nil, run: nil)
      self.run(["logs", *(name ? [name] : []), *(run.nil? ? [] : ["--run", run])])
    end
  end
end
