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
| TypeScript | [`typescript`](typescript) | `npm install https://github.com/Ataraxy-Labs/land-sdk/releases/download/v0.3.0/useland-0.3.0.tgz` |
| Go | [`go`](go) | `go get github.com/Ataraxy-Labs/land-sdk/go@v0.3.0` |
| Rust | [`rust`](rust) | `useland = { git = "https://github.com/Ataraxy-Labs/land-sdk", tag = "v0.3.0" }` in `Cargo.toml` |
| Ruby | [`ruby`](ruby) | `gem "useland", git: "https://github.com/Ataraxy-Labs/land-sdk", tag: "v0.3.0", glob: "ruby/*.gemspec"` in the `Gemfile` |
| Elixir | [`elixir`](elixir) | `{:useland, git: "https://github.com/Ataraxy-Labs/land-sdk", tag: "v0.3.0", sparse: "elixir"}` in `mix.exs` |
| PHP | [`php`](php) | `composer config repositories.land-sdk vcs https://github.com/Ataraxy-Labs/land-sdk` then `composer require ataraxy-labs/useland:^0.3` |
| Java | [`java`](java) | clone this repository, then `cd java && mvn install`, or compile `java/src/main/java` with `javac` |
| .NET | [`dotnet`](dotnet) | clone this repository, then `dotnet add reference land-sdk/dotnet/Useland/Useland.csproj` |

## Recipes

[`recipes`](recipes) is a copy of land's recipe catalog: a `.land/setup.sh` and a `.land/tests` to start from for each language and package manager. When a repository has no `.land/tests` and no CI workflow, land uses the one that fits. To add one, open a pull request with one file; [`recipes/README.md`](recipes/README.md) has the format.

## What every SDK has

- `merge` merges branches onto a target and proves the result. `local.push` in its answer is the command that moves main
- `check` tests your working tree on land, uncommitted edits included, and moves no branch
- `build` builds on land's Linux and copies the result into your checkout
- `logs` gives the whole output of each test that failed
- `cancel` stops a check, merge or add that is still running
- `add` connects a repository, once
- `status` says who you are, this month's usage and recent merges
- `runners` connects, lists and removes your own machines
- `shell` runs a command in a failed `runs-on: land` job while its machine is still held
- `secrets` sets, lists and removes a repository's secrets, sending values on stdin. A secret can also be a fresh token for every job
- `github` turns on land's own checks of a repository's pull requests
- `verify` checks a commit's attestation offline
- `advise` says what would make the repository's CI faster
- `report` tells land what it did wrong, and `reports` lists the answers
- `repos` lists and removes the account's repositories
- `run` gives the whole JSON object of any call

## Moving from 0.2 to 0.3

0.3.0 follows land 0.5.42. Everything it drops, the command line had already dropped.

| 0.2 | 0.3 |
|---|---|
| `answer.push` | `answer.local.push`, which is where land prints it |
| `logs` with a command | `check` with the test's name |
| `merge` with `fresh` or `result_tree` | `merge`. land reruns every test whose inputs changed |
| `add` with `dry_run` or `plane` | `check` to try your tests first, then `add` |
| `planes` | `runners` |
| `account` and `plan` in `status` | `owner`, and `usage` for this month's numbers |

Every non-zero exit of the CLI becomes a typed error that carries the code, the command that fixes it, a docs link and the whole answer.

| exit | error | means |
|---|---|---|
| 1 | refused | a branch was refused, or a check failed |
| 2 | usage | a usage or local error |
| 3 | still running | land is still working, so make the same call again |
| 4 | could not check | land could not check, so make the same call again |

Each folder's README shows the calls in that language. The full guide is at [useland.dev/docs/agents#sdks](https://useland.dev/docs/agents#sdks).

## Tests

Each SDK's tests run against the small fake `land` in [`fake`](fake), so they need no account. `.github/workflows/test.yml` has the command for each language.

## Licence

MIT. See [LICENSE](LICENSE).
