# land SDK for Elixir

Typed wrappers over the `land` command line. Each call runs `land ... --json` and gives you back the JSON it prints as a map.
The SDK has no network code of its own, so it signs in the same way the CLI does (your `land login`, or `LAND_TOKEN`
in the environment). Install the `land` CLI first. No dependencies, Elixir 1.18 or newer (it uses the built-in `JSON` module).

It is not published to Hex yet. Add it from the public repository.

```elixir
# mix.exs
{:useland, git: "https://github.com/Ataraxy-Labs/land-sdk", tag: "v0.3.0", sparse: "elixir"}
```

```elixir
land = Useland.new(cwd: "/path/to/repo")

case Useland.merge(land, ["sub/api", "sub/ledger"], "main") do
  {:ok, answer} -> IO.puts(answer["local"]["push"]) # the push command that moves main
  {:error, %Useland.Error{kind: :refused} = e} -> IO.inspect({e.answer["refused"], e.fix})
end

Useland.status(land)                          # who you are, this month's usage, recent merges
Useland.check(land, ["users"])                # test your uncommitted changes on land
Useland.build(land, unit: "web")              # build on land's Linux and copy the result here
Useland.logs(land, "users")                   # the output of a failed test
Useland.Runners.list(land)                    # your own machines
Useland.Secrets.set(land, "STRIPE_KEY", System.fetch_env!("STRIPE_KEY"))
```

Every call returns `{:ok, answer}` or `{:error, %Useland.Error{}}`. The error has `kind`, `code`, `fix` (the command that
fixes it), `docs` and the whole `answer`.

| exit | `kind` | means |
|---|---|---|
| 1 | `:refused` | a branch was refused (the answer still holds what landed), or a check failed |
| 2 | `:usage` | a usage or local error |
| 3 | `:still_running` | land is still working, so make the same call again |
| 4 | `:could_not_check` | land could not check, so make the same call again |

`Useland.run/3` gives the whole JSON object of any call. Tests run against a fake `land` in `fake` with `mix test`.
The SDK starts the CLI through `sh`, so it needs a POSIX shell.
