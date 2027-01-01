defmodule Useland do
  @moduledoc """
  Typed wrappers over the land CLI.

  Every call runs `land ... --json`, reads the one JSON object it prints on stdout and returns it as a map. A non-zero
  exit comes back as `{:error, %Useland.Error{}}` carrying land's fix and docs. No network code: the CLI does all of
  that, with your login or LAND_TOKEN.
  """

  defmodule Error do
    @moduledoc """
    A non-zero exit of the CLI. `answer` is the whole JSON object it printed, and `kind` names the exit:

      * `:refused` (exit 1) a branch was refused, a check failed, or an add was refused
      * `:usage` (exit 2) a usage or local error, and `fix` is the command that fixes it
      * `:still_running` (exit 3) land is still working, so make the same call again
      * `:could_not_check` (exit 4) land could not check, so make the same call again
    """
    defexception [:kind, :message, :code, :fix, :docs, :answer]
  end

  defstruct bin: "land", cwd: nil, env: %{}

  @type t :: %__MODULE__{bin: String.t(), cwd: String.t() | nil, env: %{optional(String.t()) => String.t()}}
  @type answer :: {:ok, map()} | {:error, Error.t()}

  @kinds %{1 => :refused, 2 => :usage, 3 => :still_running, 4 => :could_not_check}

  @doc "A client. Options are `:bin` (default `land` on PATH), `:cwd` (the repository) and `:env` (a map)."
  def new(opts \\ []), do: struct!(__MODULE__, opts)

  @doc "Map an exit code and the CLI's JSON to the error (for callers that run the CLI themselves)."
  def error_for(code, answer) do
    s = fn k -> if is_binary(answer[k]), do: answer[k] end

    %Error{
      kind: Map.get(@kinds, code, :other),
      message: s.("error") || "land exited #{code}",
      code: code,
      fix: s.("fix") || s.("again"),
      docs: s.("docs"),
      answer: answer
    }
  end

  @doc "Run `land <args> --json` and return its JSON. A non-zero exit returns `{:error, %Useland.Error{}}`."
  @spec run(t(), [String.t()], String.t()) :: answer()
  def run(%__MODULE__{} = land, args, stdin \\ "") do
    err = Path.join(System.tmp_dir!(), "useland-#{System.unique_integer([:positive])}.err")
    # A port cannot close stdin on its own, so head passes exactly the bytes of stdin on and then the CLI sees the end.
    script =
      ~s(n=$0; err=$1; shift; if [ "$n" = 0 ]; then "$@" </dev/null 2>"$err"; else head -c "$n" | "$@" 2>"$err"; fi)

    # the words after -- belong to the command it names, so --json goes before it
    {ours, theirs} = Enum.split_while(args, &(&1 != "--"))
    argv = ["-c", script, Integer.to_string(byte_size(stdin)), err, land.bin | ours] ++ ["--json" | theirs]
    env = for {k, v} <- land.env, do: {String.to_charlist(k), String.to_charlist(v)}
    opts = [:binary, :exit_status, :hide, args: argv, env: env] ++ if(land.cwd, do: [cd: land.cwd], else: [])
    port = Port.open({:spawn_executable, System.find_executable("sh")}, opts)
    if stdin != "", do: Port.command(port, stdin)
    {out, code} = collect(port, "")
    stderr = File.read(err) |> elem(1) |> to_string()
    File.rm(err)

    answer =
      case out |> String.trim() |> String.split("\n") |> List.last() do
        "" ->
          %{}

        last ->
          case JSON.decode(last) do
            {:ok, map} when is_map(map) ->
              map

            _ ->
              %{
                "error" =>
                  "land printed no JSON (exit #{code}): #{stderr |> String.trim() |> String.slice(-500..-1//1)}"
              }
          end
      end

    # a command run in a held job exits with its own code, which is an answer and not an error of land's
    ran = List.first(args) == "shell" and is_map_key(answer, "exit")
    if code == 0 or ran, do: {:ok, answer}, else: {:error, error_for(code, answer)}
  end

  defp collect(port, acc) do
    receive do
      {^port, {:data, data}} -> collect(port, acc <> data)
      {^port, {:exit_status, code}} -> {acc, code}
    end
  end

  @doc """
  Merge branches onto a target on land and prove the result. Exit 1 (some refused) is an error of kind `:refused`. Run
  `answer["local"]["push"]` to move the target.
  """
  def merge(land, branches, onto), do: run(land, ["merge" | branches] ++ ["--onto", onto])

  @doc """
  Test the working tree on land, uncommitted edits included: every test, or only the named units. Moves no branch. A
  failing test is an error of kind `:refused`. Options are `:onto` (check against that branch) and `restore: true` (also
  write the output of each passing `keep` line into the working tree).
  """
  def check(land, units \\ [], opts \\ []) do
    run(
      land,
      ["check" | units] ++
        if(opts[:onto], do: ["--onto", opts[:onto]], else: []) ++
        if(opts[:restore], do: ["--restore"], else: [])
    )
  end

  @doc """
  Build on land's Linux and copy the result into this checkout. Options are `:unit` (a `keep` line of `.land/tests`, by
  name) and `:bin` (a Rust binary).
  """
  def build(land, opts \\ []) do
    run(land, ["build"] ++ if(opts[:unit], do: [opts[:unit]], else: []) ++ if(opts[:bin], do: ["--bin", opts[:bin]], else: []))
  end

  @doc "Stop a check, merge or add that is still running (`job` in the answer of a `:still_running` error)."
  def cancel(land, job), do: run(land, ["cancel", job])

  @doc "Connect this repository, once."
  def add(land), do: run(land, ["add"])

  @doc "Who this machine is signed in as, this month's usage, recent merges and a dashboard link."
  def status(land), do: run(land, ["status"])

  @doc """
  Check a commit's or tree's attestation offline against land's public keys (`pubkey`, a keys file). Options are
  `:policy`, `:protected` and `:repo`.
  """
  def verify(land, ref, pubkey, opts \\ []) do
    extra = Enum.flat_map([policy: "--policy", protected: "--protected", repo: "--repo"], fn {k, f} -> if opts[k], do: [f, opts[k]], else: [] end)
    run(land, ["verify", ref, "--pubkey", pubkey] ++ extra)
  end

  @doc "The policy hash `verify` can pin, from the .land files committed at `ref`. Offline, no keys needed."
  def print_policy(land, ref), do: run(land, ["verify", ref, "--print-policy"])

  @doc "Whether land checks this repository's GitHub pull requests itself; `on: true`/`false` turns it on or off."
  def github(land, opts \\ []) do
    run(land, ["github"] ++ case Keyword.fetch(opts, :on) do
      {:ok, true} -> ["on"]
      {:ok, false} -> ["off"]
      :error -> []
    end)
  end

  @doc "What would make this repository's CI faster, measured by land on its recent merges."
  def advise(land), do: run(land, ["advise"])

  @doc "Tell land what it did wrong (no code, no secrets). Options are `:body` and `:job`."
  def report(land, title, opts \\ []) do
    run(land, ["report", "--title", title] ++ if(opts[:body], do: ["--body", opts[:body]], else: []) ++ if(opts[:job], do: ["--job", opts[:job]], else: []))
  end

  @doc "Your reports and land's replies."
  def reports(land), do: run(land, ["report", "--list"])

  @doc """
  The whole output of each test that failed in the last check, merge or add on this machine, or of the named one. To run
  one again with your local changes, use `check/3` with its name.
  """
  def logs(land, name \\ nil), do: run(land, ["logs"] ++ if(name, do: [name], else: []))

  defmodule Repos do
    @moduledoc "The account's repositories."
    def list(land), do: Useland.run(land, ["repo", "list"])
    @doc "Delete one from the account (kept: `land add` in it brings it back). Owner only, not a LAND_TOKEN."
    def rm(land, name), do: Useland.run(land, ["repo", "rm", name, "--yes"])
  end

  defmodule Runners do
    @moduledoc "Your own machines that run this repository's tests."
    def list(land), do: Useland.run(land, ["runner", "list"])

    @doc """
    Connect this machine, or the one ssh calls `host`. With `label:` it takes only the lines of `.land/tests` that say
    `;; on=LABEL`.
    """
    def add(land, host \\ nil, opts \\ []) do
      Useland.run(land, ["runner", "add"] ++ if(host, do: [host], else: []) ++ label(opts))
    end

    @doc "The command to paste on a machine instead. It holds the machine's token, so treat it as a secret."
    def command(land, opts \\ []), do: Useland.run(land, ["runner", "add", "--print"] ++ label(opts))
    @doc "By name or id: it gets no more work."
    def rm(land, name), do: Useland.run(land, ["runner", "rm", name])
    defp label(opts), do: if(opts[:label], do: ["--label", opts[:label]], else: [])
  end

  defmodule Shell do
    @moduledoc "Failed `runs-on: land` jobs that are still held, so you can look inside. Off until an admin turns it on."
    def list(land), do: Useland.run(land, ["shell"])
    def enable(land, on), do: Useland.run(land, ["shell", if(on, do: "on", else: "off")])
    @doc "Run one shell line in a held job. `exit` and `output` are in the answer; a non-zero exit is still `:ok`."
    def run(land, job, command), do: Useland.run(land, ["shell", to_string(job), "--", command])
    @doc "Let the machine go now."
    def stop(land, job), do: Useland.run(land, ["shell", to_string(job), "--end"])
  end

  defmodule Secrets do
    @moduledoc "This repository's secrets. A value goes on stdin, never in an argument."

    @doc "Store one secret."
    def set(land, name, value), do: Useland.run(land, ["secret", "set", name], value)
    @doc "No stored value: a fresh token for every job, such as `oidc:sts.amazonaws.com`."
    def set_from(land, name, source), do: Useland.run(land, ["secret", "set", name, "--from", source])
    @doc "Store every NAME=value line of a .env text."
    def set_many(land, dotenv), do: Useland.run(land, ["secret", "set"], dotenv)
    def list(land), do: Useland.run(land, ["secret", "list"])
    def rm(land, name), do: Useland.run(land, ["secret", "rm", name])
  end
end
