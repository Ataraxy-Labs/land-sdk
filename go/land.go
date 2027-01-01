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

// Tests counts a run: how many tests there are, how many ran, and how many were carried because nothing they read
// changed.
type Tests struct {
	Total   int `json:"total"`
	Ran     int `json:"ran"`
	Carried int `json:"carried"`
}

// Local is what a merge made in your repository. Push is the exact command that moves the target to the result, empty
// when nothing landed.
type Local struct {
	Commit string `json:"commit"`
	Push   string `json:"push"`
	Tree   string `json:"tree"`
	Ref    string `json:"ref"`
}

type MergeAnswer struct {
	Landed  []string         `json:"landed"`
	Refused []map[string]any `json:"refused"` // each with who, why, and for a test failure failing
	Result  string           `json:"result"`  // the merge commit land built in your repository
	Local   Local            `json:"local"`
	Tests   *Tests           `json:"tests"`
}

// CheckAnswer is `land check` and `land build`. Restored is set when files came back into the working tree.
type CheckAnswer struct {
	OK       bool             `json:"ok"`
	State    string           `json:"state"`
	Tests    *Tests           `json:"tests"`
	Failing  []map[string]any `json:"failing"`
	Units    []map[string]any `json:"units"`
	Restored any              `json:"restored"`
}

// ShellAnswer is a command run in a held job: its own exit code, and what it printed.
type ShellAnswer struct {
	Exit   int    `json:"exit"`
	Output string `json:"output"`
}

// StatusAnswer is `land status`: who this machine is signed in as, this month's usage, recent merges, a dashboard link.
type StatusAnswer struct {
	SignedIn  bool             `json:"signed_in"`
	Owner     string           `json:"owner"`
	Agent     string           `json:"agent"`
	Usage     map[string]any   `json:"usage"` // landed, refused, computeMinutes, freeMinutes, estimatedChargeUsd and more
	Recent    []map[string]any `json:"recent"`
	Dashboard string           `json:"dashboard"`
}

type AddAnswer struct {
	Added   bool             `json:"added"`
	Repo    string           `json:"repo"`
	Branch  string           `json:"branch"`
	Tree    string           `json:"tree"`
	Failing []map[string]any `json:"failing"`
}

// LogsAnswer is the output of failed tests. Of is the command the answer is from, such as "land merge", and Probe the
// command that runs a test again.
type LogsAnswer struct {
	Of      string `json:"of"`
	Failing []struct {
		Branch string `json:"branch"`
		Test   string `json:"test"`
		Output string `json:"output"`
		Why    string `json:"why"`
		Probe  string `json:"probe"`
	} `json:"failing"`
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

// RefusedError is exit 1: a branch was refused, a check failed, or an add was refused. Answer still holds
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
	at := len(args) // the words after -- belong to the command it names, so --json goes before it
	for i, a := range args {
		if a == "--" {
			at = i
			break
		}
	}
	argv := append(append(append([]string{}, args[:at]...), "--json"), args[at:]...)
	cmd := exec.CommandContext(ctx, bin, argv...)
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
	_, ran := answer["exit"]
	// a command run in a held job exits with its own code, which is an answer and not an error of land's
	if code != 0 && !(ran && len(args) > 0 && args[0] == "shell") {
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

// Merge merges branches onto a target on land and proves the result. Exit 1 (some refused) is a *RefusedError. Run
// Local.Push to move the target.
func (l *Land) Merge(ctx context.Context, branches []string, onto string) (*MergeAnswer, error) {
	return call[MergeAnswer](ctx, l, append(append([]string{"merge"}, branches...), "--onto", onto))
}

// CheckOptions are `land check`'s switches. Onto checks against that branch; Restore also writes the output of each
// passing keep line into the working tree.
type CheckOptions struct {
	Onto    string
	Restore bool
}

// Check tests the working tree on land, uncommitted edits included: every test, or only the named units. It moves no
// branch. A failing test is a *RefusedError.
func (l *Land) Check(ctx context.Context, units []string, o CheckOptions) (*CheckAnswer, error) {
	a := append([]string{"check"}, units...)
	if o.Onto != "" {
		a = append(a, "--onto", o.Onto)
	}
	if o.Restore {
		a = append(a, "--restore")
	}
	return call[CheckAnswer](ctx, l, a)
}

// BuildOptions name what to build: a keep line of .land/tests (Unit) or a Rust binary (Bin). Both may be empty.
type BuildOptions struct {
	Unit string
	Bin  string
}

// Build builds on land's Linux and copies the result into this checkout.
func (l *Land) Build(ctx context.Context, o BuildOptions) (*CheckAnswer, error) {
	a := []string{"build"}
	if o.Unit != "" {
		a = append(a, o.Unit)
	}
	if o.Bin != "" {
		a = append(a, "--bin", o.Bin)
	}
	return call[CheckAnswer](ctx, l, a)
}

// Cancel stops a check, merge or add that is still running (job, from a StillRunningError's Answer).
func (l *Land) Cancel(ctx context.Context, job string) (map[string]any, error) {
	return l.Run(ctx, []string{"cancel", job}, "")
}

// Add connects this repository, once.
func (l *Land) Add(ctx context.Context) (*AddAnswer, error) {
	return call[AddAnswer](ctx, l, []string{"add"})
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

// PrintPolicy is the policy hash Verify can pin, from the .land files committed at ref. Offline, no keys needed.
func (l *Land) PrintPolicy(ctx context.Context, ref string) (map[string]any, error) {
	return l.Run(ctx, []string{"verify", ref, "--print-policy"}, "")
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

// Runners are your own machines that run this repository's tests.
func (l *Land) Runners() Runners { return Runners{l} }

type Runners struct{ land *Land }

func (r Runners) List(ctx context.Context) (map[string]any, error) {
	return r.land.Run(ctx, []string{"runner", "list"}, "")
}

// Add connects the machine ssh calls host, or this one when host is empty. With a label it takes only the lines of
// .land/tests that say ;; on=LABEL.
func (r Runners) Add(ctx context.Context, host, label string) (map[string]any, error) {
	a := []string{"runner", "add"}
	if host != "" {
		a = append(a, host)
	}
	if label != "" {
		a = append(a, "--label", label)
	}
	return r.land.Run(ctx, a, "")
}

// Command is the command to paste on a machine instead. It holds the machine's token, so treat it as a secret.
func (r Runners) Command(ctx context.Context, label string) (map[string]any, error) {
	a := []string{"runner", "add", "--print"}
	if label != "" {
		a = append(a, "--label", label)
	}
	return r.land.Run(ctx, a, "")
}

// Rm removes a machine by name or id: it gets no more work.
func (r Runners) Rm(ctx context.Context, name string) (map[string]any, error) {
	return r.land.Run(ctx, []string{"runner", "rm", name}, "")
}

// Shell is failed `runs-on: land` jobs that are still held, so you can look inside. Off until an admin turns it on.
func (l *Land) Shell() Shell { return Shell{l} }

type Shell struct{ land *Land }

func (s Shell) List(ctx context.Context) (map[string]any, error) {
	return s.land.Run(ctx, []string{"shell"}, "")
}

func (s Shell) Enable(ctx context.Context, on bool) (map[string]any, error) {
	if on {
		return s.land.Run(ctx, []string{"shell", "on"}, "")
	}
	return s.land.Run(ctx, []string{"shell", "off"}, "")
}

// Run runs one shell line in a held job. Its exit code is in the answer, and a non-zero one is not an error.
func (s Shell) Run(ctx context.Context, job, command string) (*ShellAnswer, error) {
	return call[ShellAnswer](ctx, s.land, []string{"shell", job, "--", command})
}

// End lets the machine go now.
func (s Shell) End(ctx context.Context, job string) (map[string]any, error) {
	return s.land.Run(ctx, []string{"shell", job, "--end"}, "")
}

// Logs is the whole output of each test that failed in the last check, merge or add on this machine, or of the named
// one. To run one again with your local changes, use Check with its name.
func (l *Land) Logs(ctx context.Context, name string) (*LogsAnswer, error) {
	a := []string{"logs"}
	if name != "" {
		a = append(a, name)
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

// SetFrom stores no value: a fresh token for every job, such as oidc:sts.amazonaws.com.
func (s Secrets) SetFrom(ctx context.Context, name, source string) (map[string]any, error) {
	return s.land.Run(ctx, []string{"secret", "set", name, "--from", source}, "")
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
