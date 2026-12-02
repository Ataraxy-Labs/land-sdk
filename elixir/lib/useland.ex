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

      * `:refused` (exit 1) some branch was refused, a local test failed, or an add was refused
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

    argv = ["-c", script, Integer.to_string(byte_size(stdin)), err, land.bin | args] ++ ["--json"]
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

    if code == 0, do: {:ok, answer}, else: {:error, error_for(code, answer)}
  end

  defp collect(port, acc) do
    receive do
      {^port, {:data, data}} -> collect(port, acc <> data)
      {^port, {:exit_status, code}} -> {acc, code}
    end
  end

  @doc """
  Merge branches onto a target on land and prove the result. Exit 1 (some refused) is an error of kind `:refused`.
  Options: `result_tree: true` passes `--result tree`; `fresh: true` runs every test command, carrying none (a nightly
  run that catches flaky tests).
  """
  def merge(land, branches, onto, opts \\ []) do
    run(
      land,
      ["merge" | branches] ++
        ["--onto", onto] ++
        if(opts[:result_tree], do: ["--result", "tree"], else: []) ++
        if(opts[:fresh], do: ["--fresh"], else: [])
    )
  end

  @doc """
  Connect this repository (or preview with `dry_run: true`). Options are `:dry_run` and `:plane`. land sizes a check and
  bounds its time itself; a `.land/tests` line's `;; cpu=N` sizes that line.
  """
  def add(land, opts \\ []) do
    run(
      land,
      ["add"] ++
        if(opts[:dry_run], do: ["--dry-run"], else: []) ++
        if(opts[:plane], do: ["--plane", opts[:plane]], else: [])
    )
  end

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
  The output of the tests the last merge refused (all, or the named one). With `run: "cmd"` it runs a command in that
  test's view on land's runner, with your local changes (this replaces the old `local`).
  """
  def logs(land, name \\ nil, opts \\ []) do
    run(land, ["logs"] ++ if(name, do: [name], else: []) ++ if(opts[:run], do: ["--run", opts[:run]], else: []))
  end

  defmodule Repos do
    @moduledoc "The account's repositories."
    def list(land), do: Useland.run(land, ["repo", "list"])
    @doc "Delete one from the account (kept: `land add` in it brings it back). Owner only, not a LAND_TOKEN."
    def rm(land, name), do: Useland.run(land, ["repo", "rm", name, "--yes"])
  end

  defmodule Planes do
    @moduledoc "The account's self-hosted data planes. Making one needs the owner's browser: `land plane create`."
    def list(land), do: Useland.run(land, ["plane", "list"])
    @doc "Remove a plane (and unregister its repositories), or with `repo:` unregister one repository."
    def rm(land, id \\ nil, opts \\ []) do
      Useland.run(land, ["plane", "rm"] ++ if(opts[:repo], do: ["--repo", opts[:repo]], else: [to_string(id)]))
    end
  end

  defmodule Secrets do
    @moduledoc "This repository's secrets. A value goes on stdin, never in an argument."

    @doc "Store one secret."
    def set(land, name, value), do: Useland.run(land, ["secret", "set", name], value)
    @doc "Store every NAME=value line of a .env text."
    def set_many(land, dotenv), do: Useland.run(land, ["secret", "set"], dotenv)
    def list(land), do: Useland.run(land, ["secret", "list"])
    def rm(land, name), do: Useland.run(land, ["secret", "rm", name])
  end
end
