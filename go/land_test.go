// Runs the SDK against the fake `land` in fake, put first on PATH.
package useland

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

var ctx = context.Background()

func fake(t *testing.T) (*Land, func() string) {
	dir, _ := filepath.Abs("../fake")
	t.Setenv("PATH", dir+string(os.PathListSeparator)+os.Getenv("PATH"))
	log := filepath.Join(t.TempDir(), "argv")
	t.Setenv("FAKE_LAND_LOG", log)
	return &Land{}, func() string { b, _ := os.ReadFile(log); return strings.TrimSpace(string(b)) }
}

func TestMergeReturnsTheAnswerAndPassesJSON(t *testing.T) {
	land, argv := fake(t)
	a, err := land.Merge(ctx, []string{"sub/ok"}, "main")
	if err != nil || len(a.Landed) != 1 || a.Landed[0] != "sub/ok" || a.Local.Push != "git push --atomic origin abc:refs/heads/main refs/land/attestations" {
		t.Fatal(a, err)
	}
	if argv() != "merge sub/ok --onto main --json" {
		t.Fatal(argv())
	}
}

func TestExit1IsRefusedAndKeepsTheAnswer(t *testing.T) {
	land, _ := fake(t)
	_, err := land.Merge(ctx, []string{"sub/bad"}, "main")
	var r *RefusedError
	if !errors.As(err, &r) || r.Code != 1 || len(r.Answer["refused"].([]any)) != 1 {
		t.Fatal(err)
	}
}

func TestExit2CarriesFixAndDocs(t *testing.T) {
	land, _ := fake(t)
	_, err := land.Logs(ctx, "users")
	var u *UsageError
	if !errors.As(err, &u) || u.Fix != "land check" || u.Docs != "https://useland.dev/docs/errors#exit-2" {
		t.Fatal(err)
	}
	var le *LandError
	if !errors.As(err, &le) || le.Code != 2 {
		t.Fatal("a UsageError is also a *LandError")
	}
}

func TestExit3IsStillRunning(t *testing.T) {
	land, _ := fake(t)
	_, err := land.Add(ctx)
	var s *StillRunningError
	if !errors.As(err, &s) || s.Fix != "land add" {
		t.Fatal(err)
	}
}

func TestCheckBuildAndCancel(t *testing.T) {
	land, argv := fake(t)
	if a, err := land.Check(ctx, []string{"users"}, CheckOptions{Onto: "main", Restore: true}); err != nil || !a.OK || argv() != "check users --onto main --restore --json" {
		t.Fatal(a, argv(), err)
	}
	var r *RefusedError
	if _, err := land.Check(ctx, []string{"broken"}, CheckOptions{}); !errors.As(err, &r) || len(r.Answer["failing"].([]any)) != 1 {
		t.Fatal(err)
	}
	if _, err := land.Build(ctx, BuildOptions{Unit: "web"}); err != nil || argv() != "build web --json" {
		t.Fatal(argv(), err)
	}
	if a, err := land.Cancel(ctx, "j1"); err != nil || a["cancelled"] != true || argv() != "cancel j1 --json" {
		t.Fatal(a, argv(), err)
	}
}

func TestShellPutsJSONBeforeTheCommandAndItsExitIsAnAnswer(t *testing.T) {
	land, argv := fake(t)
	if a, err := land.Shell().Run(ctx, "12", "false"); err != nil || a.Exit != 1 || a.Output != "no\n" || argv() != "shell 12 --json -- false" {
		t.Fatal(a, argv(), err)
	}
	if _, err := land.Shell().End(ctx, "12"); err != nil || argv() != "shell 12 --end --json" {
		t.Fatal(argv(), err)
	}
}

func TestRunners(t *testing.T) {
	land, argv := fake(t)
	if _, err := land.Runners().Add(ctx, "box", "gpu"); err != nil || argv() != "runner add box --label gpu --json" {
		t.Fatal(argv(), err)
	}
	if _, err := land.Runners().Rm(ctx, "box"); err != nil || argv() != "runner rm box --json" {
		t.Fatal(argv(), err)
	}
}

func TestStatusReposGitHubVerify(t *testing.T) {
	land, argv := fake(t)
	if s, err := land.Status(ctx); err != nil || s.Owner != "me" {
		t.Fatal(s, err)
	}
	if _, err := land.Repos().Rm(ctx, "me/shop"); err != nil || argv() != "repo rm me/shop --yes --json" {
		t.Fatal(argv(), err)
	}
	on := true
	if g, err := land.GitHub(ctx, &on); err != nil || g["check"] != true || argv() != "github on --json" {
		t.Fatal(g, err)
	}
	if v, err := land.Verify(ctx, "HEAD", "keys.json", VerifyOptions{Protected: "main"}); err != nil || v["ok"] != true || argv() != "verify HEAD --pubkey keys.json --protected main --json" {
		t.Fatal(v, argv(), err)
	}
}

func TestASecretsValueGoesOnStdin(t *testing.T) {
	land, argv := fake(t)
	if _, err := land.Secrets().Set(ctx, "STRIPE_KEY", "sk_test_1"); err != nil {
		t.Fatal(err)
	}
	stdin, _ := os.ReadFile(os.Getenv("FAKE_LAND_LOG") + ".stdin")
	if argv() != "secret set STRIPE_KEY --json" || string(stdin) != "sk_test_1" {
		t.Fatal(argv(), string(stdin))
	}
	if _, err := land.Secrets().SetFrom(ctx, "AWS_TOKEN", "oidc:sts.amazonaws.com"); err != nil || argv() != "secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json" {
		t.Fatal(argv(), err)
	}
}
