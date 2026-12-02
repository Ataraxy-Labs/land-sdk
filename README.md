# land SDKs

land is CI and merging for coding agents. It merges your agents' finished branches, runs your tests on the merged result and lets through only what passes.

These SDKs are thin typed wrappers over the `land` command line. Each call runs `land ... --json` and hands back the JSON it prints, so an SDK has no network code of its own and signs in the same way the CLI does. Install the CLI first.

```sh
curl -fsSL https://useland.dev/install | sh
```

## Install

Python is on PyPI. The others are not on a package registry yet, so each one installs from this repository or from its release.

| Language | Folder | Install |
|---|---|---|
| Python | [`python`](python) | `pip install useland` |
| TypeScript | [`typescript`](typescript) | `npm install https://github.com/Ataraxy-Labs/land-sdk/releases/download/v0.2.0/useland-0.2.0.tgz` |
| Go | [`go`](go) | `go get github.com/Ataraxy-Labs/land-sdk/go@v0.2.0` |
| Rust | [`rust`](rust) | `useland = { git = "https://github.com/Ataraxy-Labs/land-sdk", tag = "v0.2.0" }` in `Cargo.toml` |
| Ruby | [`ruby`](ruby) | `gem "useland", git: "https://github.com/Ataraxy-Labs/land-sdk", tag: "v0.2.0", glob: "ruby/*.gemspec"` in the `Gemfile` |
| Elixir | [`elixir`](elixir) | `{:useland, git: "https://github.com/Ataraxy-Labs/land-sdk", tag: "v0.2.0", sparse: "elixir"}` in `mix.exs` |
| PHP | [`php`](php) | `composer config repositories.land-sdk vcs https://github.com/Ataraxy-Labs/land-sdk` then `composer require ataraxy-labs/useland:^0.2` |
| Java | [`java`](java) | clone this repository, then `cd java && mvn install`, or compile `java/src/main/java` with `javac` |
| .NET | [`dotnet`](dotnet) | clone this repository, then `dotnet add reference land-sdk/dotnet/Useland/Useland.csproj` |

## Recipes

[`recipes`](recipes) is land's recipe catalog: a `.land/setup.sh` and a `.land/tests` to start from for each language and package manager. `land add --dry-run --json` suggests the ones that fit a repository. Each client release carries the catalog as tagged here (`recipes/v<release>`). To add one, open a pull request with one file; [`recipes/README.md`](recipes/README.md) has the format.

## What every SDK has

- `merge` merges branches onto a target and returns the result, with the push command that moves main (`fresh` runs every test, carrying none)
- `add` connects a repository, with a dry run
- `status` says who you are, this month's usage and recent merges
- `logs` gives the output of a refused test, and runs a command in the view it failed in, with your local changes
- `verify` checks a commit's attestation offline
- `github` turns on land's own checks of a repository's pull requests
- `advise` says what would make the repository's CI faster
- `report` tells land what it did wrong, and `reports` lists the answers
- `secrets` sets, lists and removes a repository's secrets, sending values on stdin
- `repos` and `planes` list and remove the account's repositories and self-hosted planes
- `run` gives the whole JSON object of any call

0.2.0 follows land 0.5: `local` is gone (land runs tests only in its own view; `logs` with a command replaces it), and
`add` takes only `dry_run` and `plane`, because land now sizes a check and bounds its time itself.

Every non-zero exit of the CLI becomes a typed error that carries the code, the command that fixes it, a docs link and the whole answer.

| exit | error | means |
|---|---|---|
| 1 | refused | a branch was refused |
| 2 | usage | a usage or local error |
| 3 | still running | land is still working, so make the same call again |
| 4 | could not check | land could not check, so make the same call again |

Each folder's README shows the calls in that language. The full guide is at [docs.useland.dev/agents#sdks](https://docs.useland.dev/agents#sdks).

## Tests

Each SDK's tests run against the small fake `land` in [`fake`](fake), so they need no account. The workflow in `.github/workflows/test.yml` runs all nine on every push.

## Licence

MIT. See [LICENSE](LICENSE).
