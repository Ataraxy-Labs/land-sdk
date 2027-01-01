# land SDK for Go

Typed wrappers over the `land` command line. Each call runs `land ... --json` and gives you back the JSON it prints,
typed. The SDK has no network code of its own, so it signs in the same way the CLI does (your `land login`, or
`LAND_TOKEN` in the environment). Install the `land` CLI first. No dependencies, Go 1.21 or newer.

```sh
go get github.com/Ataraxy-Labs/land-sdk/go
```

```go
import useland "github.com/Ataraxy-Labs/land-sdk/go"

land := &useland.Land{Cwd: "/path/to/repo"}

answer, err := land.Merge(ctx, []string{"sub/api", "sub/ledger"}, "main")
var refused *useland.RefusedError
if errors.As(err, &refused) {
	fmt.Println(refused.Answer["refused"], refused.Fix)
} else if err == nil {
	fmt.Println(answer.Local.Push) // the push command that moves main
}

land.Status(ctx)                                  // who you are, this month's usage, recent merges
land.Check(ctx, []string{"users"}, useland.CheckOptions{})  // test your uncommitted changes on land
land.Build(ctx, useland.BuildOptions{Unit: "web"})  // build on land's Linux and copy the result here
land.Logs(ctx, "users")                           // the output of a failed test
land.Runners().List(ctx)                          // your own machines
land.Secrets().Set(ctx, "STRIPE_KEY", os.Getenv("STRIPE_KEY"))
```

Every non-zero exit returns an error with `Code`, `Fix` (the command that fixes it), `Docs` and the whole `Answer`.
Each typed error wraps a `*LandError`, so `errors.As(err, &le)` with `var le *useland.LandError` catches them all.

| exit | error | means |
|---|---|---|
| 1 | `*RefusedError` | a branch was refused (`Answer` still holds what landed), or a check failed |
| 2 | `*UsageError` | a usage or local error |
| 3 | `*StillRunningError` | land is still working, so make the same call again |
| 4 | `*CouldNotCheckError` | land could not check, so make the same call again |

`Run` gives the whole JSON object of any call, fields the typed answers do not name included. Tests run against a fake
`land` in `fake` with `go test ./...`.
