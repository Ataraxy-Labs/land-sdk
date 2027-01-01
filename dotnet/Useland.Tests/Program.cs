// Runs the SDK against the fake `land` in fake, named as the executable. No test framework, so there is nothing
// to restore: `dotnet run --project Useland.Tests` exits 0 when every check passes. Run it from dotnet.
using Useland;

var fake = Path.GetFullPath(Path.Combine(Directory.GetCurrentDirectory(), "..", "fake", "land"));
if (!File.Exists(fake)) throw new FileNotFoundException("run from dotnet", fake);
var failed = 0;

async Task Test(string name, Func<Land, string, Task> body)
{
    var log = Path.Combine(Path.GetTempPath(), $"useland-cs-{Guid.NewGuid():N}");
    try { await body(new Land(fake, env: new Dictionary<string, string> { ["FAKE_LAND_LOG"] = log }), log); Console.WriteLine($"ok   {name}"); }
    catch (Exception e) { failed++; Console.WriteLine($"FAIL {name}: {e.Message}"); }
}
void Eq<T>(T want, T got) { if (!Equals(want, got)) throw new Exception($"wanted {want}, got {got}"); }
string Argv(string log) => File.ReadAllText(log).Trim();
async Task<T> Throws<T>(Func<Task> f) where T : Exception
{
    try { await f(); } catch (T e) { return e; }
    throw new Exception($"no {typeof(T).Name}");
}

await Test("merge returns the answer and passes --json", async (land, log) =>
{
    var a = await land.MergeAsync(["sub/ok"], "main");
    Eq("sub/ok", (string?)a["landed"]![0]);
    Eq("git push --atomic origin abc:refs/heads/main refs/land/attestations", (string?)a["local"]!["push"]);
    Eq("merge sub/ok --onto main --json", Argv(log));
});
await Test("exit 1 is refused and keeps the answer", async (land, _) =>
{
    var e = await Throws<RefusedException>(() => land.MergeAsync(["sub/bad"], "main"));
    Eq(1, e.Code);
    Eq(1, e.Answer["refused"]!.AsArray().Count);
});
await Test("exit 2 carries fix and docs", async (land, _) =>
{
    LandException e = await Throws<UsageException>(() => land.LogsAsync("users"));
    Eq("land check", e.Fix);
    Eq("https://useland.dev/docs/errors#exit-2", e.Docs);
});
await Test("exit 3 is still running", async (land, _) =>
{
    var e = await Throws<StillRunningException>(() => land.AddAsync());
    Eq("land add", e.Fix);
});
await Test("check, build and cancel", async (land, log) =>
{
    Eq(true, (bool)(await land.CheckAsync(["users"], onto: "main", restore: true))["ok"]!);
    Eq("check users --onto main --restore --json", Argv(log));
    var e = await Throws<RefusedException>(() => land.CheckAsync(["broken"]));
    Eq("broken", (string?)e.Answer["failing"]![0]!["test"]);
    await land.BuildAsync("web");
    Eq("build web --json", Argv(log));
    Eq(true, (bool)(await land.CancelAsync("j1"))["cancelled"]!);
    Eq("cancel j1 --json", Argv(log));
});
await Test("shell puts --json before the command, and its exit is an answer", async (land, log) =>
{
    var a = await land.Shell.RunAsync("12", "false");
    Eq(1, (int)a["exit"]!);
    Eq("no\n", (string?)a["output"]);
    Eq("shell 12 --json -- false", Argv(log));
    await land.Shell.EndAsync("12");
    Eq("shell 12 --end --json", Argv(log));
});
await Test("runners", async (land, log) =>
{
    await land.Runners.AddAsync("box", label: "gpu");
    Eq("runner add box --label gpu --json", Argv(log));
    await land.Runners.RmAsync("box");
    Eq("runner rm box --json", Argv(log));
});
await Test("status, repos, github and verify", async (land, log) =>
{
    Eq("me", (string?)(await land.StatusAsync())["owner"]);
    await land.Repos.RmAsync("me/shop");
    Eq("repo rm me/shop --yes --json", Argv(log));
    Eq(true, (bool)(await land.GitHubAsync(true))["check"]!);
    Eq("github on --json", Argv(log));
    Eq(true, (bool)(await land.VerifyAsync("HEAD", "keys.json", new VerifyOptions { Protected = "main" }))["ok"]!);
    Eq("verify HEAD --pubkey keys.json --protected main --json", Argv(log));
});
await Test("a secret's value goes on stdin", async (land, log) =>
{
    await land.Secrets.SetAsync("STRIPE_KEY", "sk_test_1");
    Eq("secret set STRIPE_KEY --json", Argv(log));
    Eq("sk_test_1", File.ReadAllText(log + ".stdin"));
    await land.Secrets.SetFromAsync("AWS_TOKEN", "oidc:sts.amazonaws.com");
    Eq("secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json", Argv(log));
});

Console.WriteLine(failed == 0 ? "9 passed" : $"{failed} failed");
return failed == 0 ? 0 : 1;
