# Runs the SDK against the fake `land` in fake, named as the executable.
defmodule UselandTest do
  use ExUnit.Case, async: true

  setup do
    log = Path.join(System.tmp_dir!(), "useland-ex-#{System.unique_integer([:positive])}")
    land = Useland.new(bin: Path.expand("../../fake/land", __DIR__), env: %{"FAKE_LAND_LOG" => log})
    {:ok, land: land, log: log}
  end

  defp argv(log), do: log |> File.read!() |> String.trim()

  test "merge returns the answer and passes --json", %{land: land, log: log} do
    assert {:ok, %{"landed" => ["sub/ok"], "local" => %{"push" => "git push --atomic origin abc:" <> _}}} = Useland.merge(land, ["sub/ok"], "main")
    assert argv(log) == "merge sub/ok --onto main --json"
  end

  test "exit 1 is refused and keeps the answer", %{land: land} do
    assert {:error, %Useland.Error{kind: :refused, code: 1, answer: %{"refused" => [_]}}} =
             Useland.merge(land, ["sub/bad"], "main")
  end

  test "exit 2 carries fix and docs", %{land: land} do
    assert {:error, %Useland.Error{kind: :usage} = e} = Useland.logs(land, "users")
    assert e.fix == "land check"
    assert e.docs == "https://useland.dev/docs/errors#exit-2"
  end

  test "exit 3 is still running", %{land: land} do
    assert {:error, %Useland.Error{kind: :still_running, fix: "land add"}} = Useland.add(land)
  end

  test "check, build and cancel", %{land: land, log: log} do
    assert {:ok, %{"ok" => true}} = Useland.check(land, ["users"], onto: "main", restore: true)
    assert argv(log) == "check users --onto main --restore --json"
    assert {:error, %{kind: :refused, answer: %{"failing" => [%{"test" => "broken"}]}}} = Useland.check(land, ["broken"])
    assert {:ok, _} = Useland.build(land, unit: "web")
    assert argv(log) == "build web --json"
    assert {:ok, %{"cancelled" => true}} = Useland.cancel(land, "j1")
    assert argv(log) == "cancel j1 --json"
  end

  test "shell puts --json before the command, and its exit is an answer", %{land: land, log: log} do
    assert {:ok, %{"exit" => 1, "output" => "no\n"}} = Useland.Shell.run(land, 12, "false")
    assert argv(log) == "shell 12 --json -- false"
    assert {:ok, _} = Useland.Shell.stop(land, 12)
    assert argv(log) == "shell 12 --end --json"
  end

  test "runners", %{land: land, log: log} do
    assert {:ok, _} = Useland.Runners.add(land, "box", label: "gpu")
    assert argv(log) == "runner add box --label gpu --json"
    assert {:ok, _} = Useland.Runners.rm(land, "box")
    assert argv(log) == "runner rm box --json"
  end

  test "status, repos, github and verify", %{land: land, log: log} do
    assert {:ok, %{"owner" => "me"}} = Useland.status(land)
    assert {:ok, _} = Useland.Repos.rm(land, "me/shop")
    assert argv(log) == "repo rm me/shop --yes --json"
    assert {:ok, %{"check" => true}} = Useland.github(land, on: true)
    assert argv(log) == "github on --json"
    assert {:ok, %{"ok" => true}} = Useland.verify(land, "HEAD", "keys.json", protected: "main")
    assert argv(log) == "verify HEAD --pubkey keys.json --protected main --json"
  end

  test "a secret's value goes on stdin", %{land: land, log: log} do
    assert {:ok, _} = Useland.Secrets.set(land, "STRIPE_KEY", "sk_test_1")
    assert argv(log) == "secret set STRIPE_KEY --json"
    assert File.read!(log <> ".stdin") == "sk_test_1"
    assert {:ok, _} = Useland.Secrets.set_from(land, "AWS_TOKEN", "oidc:sts.amazonaws.com")
    assert argv(log) == "secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json"
  end
end
