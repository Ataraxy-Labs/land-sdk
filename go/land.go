// Package useland is a set of typed wrappers over the land CLI.
//
// Every call runs `land ... --json`, reads the one JSON object it prints on stdout and returns it typed; a non-zero
// exit becomes a typed error carrying land's fix and docs. No network code: the CLI does all of that, with your login
// or LAND_TOKEN.
package useland

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strings"
)

// RanUnit is one test row, as a merge answer's tests.ran_units lists it (and a local run too).
type RanUnit struct {
	Name    string  `json:"name"`
	State   string  `json:"state"` // "ran", "failed", "rerun", "not_run"
	Seconds float64 `json:"seconds,omitempty"`
	Why     string  `json:"why,omitempty"`
	Exit    *int    `json:"exit,omitempty"`
	Output  string  `json:"output,omitempty"`
}

type Tests struct {
	Total    int       `json:"total"`
	Ran      int       `json:"ran"`
	Carried  int       `json:"carried"`
	Failed   int       `json:"failed"`
	RanUnits []RanUnit `json:"ran_units"`
}

// Change is one file a landing changes on the target. Status is added, deleted, modified or renamed (From is the
// old path of a rename). A binary file has no line counts.
type Change struct {
	Path    string `json:"path"`
	Status  string `json:"status"`
	From    string `json:"from,omitempty"`
	Added   int    `json:"added"`
	Removed int    `json:"removed"`
	Binary  bool   `json:"binary,omitempty"`
}

// Changes is what a landing changes on the target: git's own counts of the target against the result. Entries lists
// at most 500 files; More says how many it leaves out.
type Changes struct {
	Files   int      `json:"files"`
	Added   int      `json:"added"`
	Removed int      `json:"removed"`
	Entries []Change `json:"entries"`
	More    int      `json:"more,omitempty"`
}

type MergeAnswer struct {
	Landed  []string         `json:"landed"`
	Refused []map[string]any `json:"refused"`
	Result  string           `json:"result"` // the commit to push
	Push    string           `json:"push"`   // the exact push command
	Tests   *Tests           `json:"tests"`
	Changes *Changes         `json:"changes"` // nil when nothing landed
}

// StatusAnswer is `land status`: who this machine is signed in as, this month's usage, recent merges, a dashboard link.
type StatusAnswer struct {
	Account         string  `json:"account"`
	Plan            string  `json:"plan"`
	ComputeMinutes  float64 `json:"computeMinutes"`
	IncludedMinutes int     `json:"includedMinutes"`
	Dashboard       string  `json:"dashboard"`
}

// Recipe is one item of an add's suggest list: a .land/setup.sh and .land/tests to start from.
type Recipe struct {
	Recipe  string   `json:"recipe"`
	Because []string `json:"because"`
	Setup   string   `json:"setup"`
	Tests   string   `json:"tests"`
	Units   any      `json:"units"` // a count, or why the lines do not expand here
	Docs    string   `json:"docs"`
}

type AddAnswer struct {
	Added   bool     `json:"added"`
	DryRun  bool     `json:"dry_run"`
	Repo    string   `json:"repo"`
	Suggest []Recipe `json:"suggest"` // recipes to start from, when the tree has no .land/tests and no workflow
}

type LogsAnswer struct {
	Failing []struct {
		Branch string `json:"branch"`
		Test   string `json:"test"`
		Output string `json:"output"`
	} `json:"failing"`
	Probe map[string]any `json:"probe"`
}

// LandError is a non-zero exit of the CLI. Answer is the whole JSON object it printed.
type LandError struct {
	Message string
	Code    int
	Fix     string // the command that fixes it, or the call to make again
	Docs    string
	Answer  map[string]any
}

func (e *LandError) Error() string { return e.Message }

// RefusedError is exit 1: some branch was refused, a local test failed, or an add was refused. Answer still holds
// what landed.
type RefusedError struct{ *LandError }

// UsageError is exit 2: a usage or local error; Fix is the command that fixes it.
type UsageError struct{ *LandError }

// StillRunningError is exit 3: land is still working; make the same call again to wait.
type StillRunningError struct{ *LandError }

// CouldNotCheckError is exit 4: land could not check (an engine or infrastructure error); make the same call again.
type CouldNotCheckError struct{ *LandError }

func (e *RefusedError) Unwrap() error       { return e.LandError }
func (e *UsageError) Unwrap() error         { return e.LandError }
func (e *StillRunningError) Unwrap() error  { return e.LandError }
func (e *CouldNotCheckError) Unwrap() error { return e.LandError }

// ErrorFor maps an exit code and the CLI's JSON to the typed error (for callers that run the CLI themselves).
func ErrorFor(code int, answer map[string]any) error {
	str := func(k string) string { s, _ := answer[k].(string); return s }
	e := &LandError{Message: str("error"), Code: code, Fix: str("fix"), Docs: str("docs"), Answer: answer}
	if e.Message == "" {
		e.Message = fmt.Sprintf("land exited %d", code)
	}
	if e.Fix == "" {
		e.Fix = str("again")
	}
	switch code {
	case 1:
		return &RefusedError{e}
	case 2:
		return &UsageError{e}
	case 3:
		return &StillRunningError{e}
	case 4:
		return &CouldNotCheckError{e}
	}
	return e
}

// Land runs the land CLI. The zero value runs `land` on PATH in this process's working directory.
type Land struct {
	Bin string            // the land executable (default: land on PATH)
	Cwd string            // the repository to run in (default: this process's working directory)
	Env map[string]string // extra environment for the CLI, e.g. {"LAND_TOKEN": "lk_..."}
}

// Run runs `land <args> --json` and returns its JSON; a non-zero exit returns the typed error.
func (l *Land) Run(ctx context.Context, args []string, stdin string) (map[string]any, error) {
	bin := l.Bin
	if bin == "" {
		bin = "land"
	}
	cmd := exec.CommandContext(ctx, bin, append(append([]string{}, args...), "--json")...)
	cmd.Dir = l.Cwd
	cmd.Env = os.Environ()
	for k, v := range l.Env {
		cmd.Env = append(cmd.Env, k+"="+v)
	}
	cmd.Stdin = strings.NewReader(stdin)
	var out, errOut bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &errOut
	code := 0
	if err := cmd.Run(); err != nil {
		var exit *exec.ExitError
		if !errors.As(err, &exit) {
			return nil, err // the CLI did not start
		}
		code = exit.ExitCode()
	}
	answer := map[string]any{}
	lines := strings.Split(strings.TrimSpace(out.String()), "\n")
	if last := lines[len(lines)-1]; last != "" && json.Unmarshal([]byte(last), &answer) != nil {
		tail := strings.TrimSpace(errOut.String())
		if len(tail) > 500 {
			tail = tail[len(tail)-500:]
		}
		answer = map[string]any{"error": fmt.Sprintf("land printed no JSON (exit %d): %s", code, tail)}
	}
	if code != 0 {
		return nil, ErrorFor(code, answer)
	}
	return answer, nil
}

// call runs the CLI and decodes its answer into T. Run gives the whole object, fields T does not name included.
func call[T any](ctx context.Context, l *Land, args []string) (*T, error) {
	answer, err := l.Run(ctx, args, "")
	if err != nil {
		return nil, err
	}
	b, _ := json.Marshal(answer)
	var t T
	if err := json.Unmarshal(b, &t); err != nil {
		return nil, err
	}
	return &t, nil
}

// MergeOptions are `land merge`'s switches: ResultTree prints the proven tree instead of building a local commit, and
// Fresh runs every test command, carrying none (a nightly run that catches flaky tests).
type MergeOptions struct {
	ResultTree bool
	Fresh      bool
}

// Merge merges branches onto a target on land and proves the result. Exit 1 (some refused) is a *RefusedError.
func (l *Land) Merge(ctx context.Context, branches []string, onto string, o MergeOptions) (*MergeAnswer, error) {
	a := append(append([]string{"merge"}, branches...), "--onto", onto)
	if o.ResultTree {
		a = append(a, "--result", "tree")
	}
	if o.Fresh {
		a = append(a, "--fresh")
	}
	return call[MergeAnswer](ctx, l, a)
}

// AddOptions are `land add`'s switches. land sizes a check and bounds its time itself; a .land/tests line's
// `;; cpu=N` sizes that line.
type AddOptions struct {
	DryRun bool
	Plane  string
}

// Add connects this repository (or previews with DryRun).
func (l *Land) Add(ctx context.Context, o AddOptions) (*AddAnswer, error) {
	a := []string{"add"}
	if o.DryRun {
		a = append(a, "--dry-run")
	}
	if o.Plane != "" {
		a = append(a, "--plane", o.Plane)
	}
	return call[AddAnswer](ctx, l, a)
}

// Status is who this machine is signed in as, this month's usage, recent merges and a dashboard link.
func (l *Land) Status(ctx context.Context) (*StatusAnswer, error) {
	return call[StatusAnswer](ctx, l, []string{"status"})
}

// VerifyOptions are `land verify`'s optional checks.
type VerifyOptions struct {
	Policy    string
	Protected string
	Repo      string
}

// Verify checks a commit's or tree's attestation offline against land's public keys (pubkey, a keys file).
func (l *Land) Verify(ctx context.Context, ref, pubkey string, o VerifyOptions) (map[string]any, error) {
	a := []string{"verify", ref, "--pubkey", pubkey}
	for _, kv := range [][2]string{{"--policy", o.Policy}, {"--protected", o.Protected}, {"--repo", o.Repo}} {
		if kv[1] != "" {
			a = append(a, kv[0], kv[1])
		}
	}
	return l.Run(ctx, a, "")
}

// GitHub is whether land checks this repository's GitHub pull requests itself; a non-nil on turns it on or off (the
// repository's owner only).
func (l *Land) GitHub(ctx context.Context, on *bool) (map[string]any, error) {
	a := []string{"github"}
	if on != nil && *on {
		a = append(a, "on")
	} else if on != nil {
		a = append(a, "off")
	}
	return l.Run(ctx, a, "")
}

// Advise is what would make this repository's CI faster, measured by land on its recent merges.
func (l *Land) Advise(ctx context.Context) (map[string]any, error) {
	return l.Run(ctx, []string{"advise"}, "")
}

// Report tells land what it did wrong (no code, no secrets); body and job may be empty.
func (l *Land) Report(ctx context.Context, title, body, job string) (map[string]any, error) {
	a := []string{"report", "--title", title}
	if body != "" {
		a = append(a, "--body", body)
	}
	if job != "" {
		a = append(a, "--job", job)
	}
	return l.Run(ctx, a, "")
}

// Reports lists your reports and land's replies.
func (l *Land) Reports(ctx context.Context) (map[string]any, error) {
	return l.Run(ctx, []string{"report", "--list"}, "")
}

// Repos are the account's repositories.
func (l *Land) Repos() Repos { return Repos{l} }

type Repos struct{ land *Land }

func (r Repos) List(ctx context.Context) (map[string]any, error) {
	return r.land.Run(ctx, []string{"repo", "list"}, "")
}

// Rm deletes one from the account (kept: `land add` in it brings it back). Owner only, not a LAND_TOKEN.
func (r Repos) Rm(ctx context.Context, name string) (map[string]any, error) {
	return r.land.Run(ctx, []string{"repo", "rm", name, "--yes"}, "")
}

// Planes are the account's self-hosted data planes. Making one needs the owner's browser: `land plane create`.
func (l *Land) Planes() Planes { return Planes{l} }

type Planes struct{ land *Land }

func (p Planes) List(ctx context.Context) (map[string]any, error) {
	return p.land.Run(ctx, []string{"plane", "list"}, "")
}

// Rm removes a plane (and unregisters its repositories), or with repo unregisters one repository.
func (p Planes) Rm(ctx context.Context, id, repo string) (map[string]any, error) {
	if repo != "" {
		return p.land.Run(ctx, []string{"plane", "rm", "--repo", repo}, "")
	}
	return p.land.Run(ctx, []string{"plane", "rm", id}, "")
}

// Logs is the output of the tests the last merge refused (all, or the named one); with run, a command in that test's
// view on land's runner, with your local changes (this replaces the old Local: land runs tests only in its own view).
func (l *Land) Logs(ctx context.Context, name string, run *string) (*LogsAnswer, error) {
	a := []string{"logs"}
	if name != "" {
		a = append(a, name)
	}
	if run != nil {
		a = append(a, "--run", *run)
	}
	return call[LogsAnswer](ctx, l, a)
}

// Secrets are this repository's secrets. A value goes on stdin, never in an argument.
func (l *Land) Secrets() Secrets { return Secrets{l} }

type Secrets struct{ land *Land }

// Set stores one secret.
func (s Secrets) Set(ctx context.Context, name, value string) (map[string]any, error) {
	return s.land.Run(ctx, []string{"secret", "set", name}, value)
}

// SetMany stores every NAME=value line of a .env text.
func (s Secrets) SetMany(ctx context.Context, dotenv string) (map[string]any, error) {
	return s.land.Run(ctx, []string{"secret", "set"}, dotenv)
}

func (s Secrets) List(ctx context.Context) (map[string]any, error) {
	return s.land.Run(ctx, []string{"secret", "list"}, "")
}

func (s Secrets) Rm(ctx context.Context, name string) (map[string]any, error) {
	return s.land.Run(ctx, []string{"secret", "rm", name}, "")
}
