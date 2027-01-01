# land SDK for .NET

Typed wrappers over the `land` command line. Each call runs `land ... --json` and gives you back the JSON it prints as a `JsonObject`.
The SDK has no network code of its own, so it signs in the same way the CLI does (your `land login`, or `LAND_TOKEN`
in the environment). Install the `land` CLI first. No dependencies beyond `System.Text.Json`, .NET 8 or newer.

It is not published to NuGet yet. Reference the project from a clone of the public repository.

```sh
git clone --branch v0.3.0 https://github.com/Ataraxy-Labs/land-sdk
dotnet add reference land-sdk/dotnet/Useland/Useland.csproj
```

```csharp
using Useland;

var land = new Land(cwd: "/path/to/repo");

try
{
    var answer = await land.MergeAsync(["sub/api", "sub/ledger"], onto: "main");
    Console.WriteLine(answer["local"]!["push"]); // the push command that moves main
}
catch (RefusedException e)
{
    Console.WriteLine($"{e.Answer["refused"]} {e.Fix}");
}

await land.StatusAsync();                                // who you are, this month's usage, recent merges
await land.CheckAsync(["users"]);                        // test your uncommitted changes on land
await land.BuildAsync("web");                            // build on land's Linux and copy the result here
await land.LogsAsync("users");                           // the output of a failed test
await land.Runners.ListAsync();                          // your own machines
await land.Secrets.SetAsync("STRIPE_KEY", Environment.GetEnvironmentVariable("STRIPE_KEY")!);
```

Every non-zero exit throws an exception with `Code`, `Fix` (the command that fixes it), `Docs` and the whole `Answer`.
Each one extends `LandException`, so catching that catches them all.

| exit | exception | means |
|---|---|---|
| 1 | `RefusedException` | a branch was refused (the answer still holds what landed), or a check failed |
| 2 | `UsageException` | a usage or local error |
| 3 | `StillRunningException` | land is still working, so make the same call again |
| 4 | `CouldNotCheckException` | land could not check, so make the same call again |

`RunAsync` gives the whole JSON object of any call. Tests run against a fake `land` in `fake` with
`dotnet run --project Useland.Tests` from `dotnet`.
