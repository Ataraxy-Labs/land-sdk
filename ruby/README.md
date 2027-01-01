# land SDK for Ruby

Typed wrappers over the `land` command line. Each call runs `land ... --json` and gives you back the JSON it prints as a Hash.
The SDK has no network code of its own, so it signs in the same way the CLI does (your `land login`, or `LAND_TOKEN`
in the environment). Install the `land` CLI first. No dependencies beyond the standard library, Ruby 3.0 or newer.

It is not published to RubyGems yet. Add it from the public repository.

```ruby
# Gemfile
gem "useland", git: "https://github.com/Ataraxy-Labs/land-sdk", tag: "v0.3.0", glob: "ruby/*.gemspec"
```

```ruby
require "useland"

land = Useland::Land.new(cwd: "/path/to/repo")

begin
  answer = land.merge(["sub/api", "sub/ledger"], onto: "main")
  puts answer["local"]["push"] # the push command that moves main
rescue Useland::RefusedError => e
  puts e.answer["refused"], e.fix
end

land.status                                   # who you are, this month's usage, recent merges
land.check(["users"])                         # test your uncommitted changes on land
land.build("web")                             # build on land's Linux and copy the result here
land.logs("users")                            # the output of a failed test
land.runners.list                             # your own machines
land.secrets.set("STRIPE_KEY", ENV["STRIPE_KEY"])
```

Every non-zero exit raises an error with `code`, `fix` (the command that fixes it), `docs` and the whole `answer`.
Each one is a `Useland::LandError`, so rescuing that catches them all.

| exit | error | means |
|---|---|---|
| 1 | `Useland::RefusedError` | a branch was refused (the answer still holds what landed), or a check failed |
| 2 | `Useland::UsageError` | a usage or local error |
| 3 | `Useland::StillRunningError` | land is still working, so make the same call again |
| 4 | `Useland::CouldNotCheckError` | land could not check, so make the same call again |

`run` gives the whole JSON object of any call. Tests run against a fake `land` in `fake` with
`ruby test/land_test.rb`.
