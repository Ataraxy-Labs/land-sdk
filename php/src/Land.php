<?php
// Typed wrappers over the land CLI.
//
// Every call runs `land ... --json`, reads the one JSON object it prints on stdout and returns it as an array; a
// non-zero exit throws a typed exception carrying land's fix and docs. No network code: the CLI does all of that,
// with your login or LAND_TOKEN.
declare(strict_types=1);

namespace Useland;

/** A non-zero exit of the CLI. $answer is the whole JSON object it printed. */
class LandException extends \RuntimeException
{
    public function __construct(
        string $message,
        public readonly int $exit,
        /** the command that fixes it, or the call to make again */
        public readonly ?string $fix,
        public readonly ?string $docs,
        public readonly array $answer,
    ) {
        parent::__construct($message, $exit);
    }

    /** Map an exit code and the CLI's JSON to the typed exception (for callers that run the CLI themselves). */
    public static function for(int $code, array $answer): self
    {
        $s = fn (string $k): ?string => is_string($answer[$k] ?? null) ? $answer[$k] : null;
        $class = [1 => RefusedException::class, 2 => UsageException::class, 3 => StillRunningException::class,
            4 => CouldNotCheckException::class][$code] ?? self::class;
        return new $class($s('error') ?? "land exited $code", $code, $s('fix') ?? $s('again'), $s('docs'), $answer);
    }
}

/** exit 1: a branch was refused, a check failed, or an add was refused. $answer still holds what landed. */
final class RefusedException extends LandException {}
/** exit 2: a usage or local error; $fix is the command that fixes it. */
final class UsageException extends LandException {}
/** exit 3: land is still working; make the same call again to wait. */
final class StillRunningException extends LandException {}
/** exit 4: land could not check (an engine or infrastructure error); make the same call again. */
final class CouldNotCheckException extends LandException {}

/** This repository's secrets. A value goes on stdin, never in an argument. */
final class Secrets
{
    public function __construct(private readonly Land $land) {}

    /** Store one secret. */
    public function set(string $name, string $value): array { return $this->land->run(['secret', 'set', $name], $value); }
    /** No stored value: a fresh token for every job, such as oidc:sts.amazonaws.com. */
    public function setFrom(string $name, string $source): array { return $this->land->run(['secret', 'set', $name, '--from', $source]); }
    /** Store every NAME=value line of a .env text. */
    public function setMany(string $dotenv): array { return $this->land->run(['secret', 'set'], $dotenv); }
    public function list(): array { return $this->land->run(['secret', 'list']); }
    public function rm(string $name): array { return $this->land->run(['secret', 'rm', $name]); }
}

/** The account's repositories. */
final class Repos
{
    public function __construct(private readonly Land $land) {}

    public function list(): array { return $this->land->run(['repo', 'list']); }

    /** Delete one from the account (kept: `land add` in it brings it back). Owner only, not a LAND_TOKEN. */
    public function rm(string $name): array { return $this->land->run(['repo', 'rm', $name, '--yes']); }
}

/** Your own machines that run this repository's tests. */
final class Runners
{
    public function __construct(private readonly Land $land) {}

    public function list(): array { return $this->land->run(['runner', 'list']); }

    /**
     * Connect this machine, or the one ssh calls $host. With a label it takes only the lines of .land/tests that say
     * `;; on=LABEL`.
     */
    public function add(?string $host = null, ?string $label = null): array
    {
        return $this->land->run(['runner', 'add', ...($host !== null ? [$host] : []),
            ...($label !== null ? ['--label', $label] : [])]);
    }

    /** The command to paste on a machine instead. It holds the machine's token, so treat it as a secret. */
    public function command(?string $label = null): array
    {
        return $this->land->run(['runner', 'add', '--print', ...($label !== null ? ['--label', $label] : [])]);
    }

    /** By name or id: it gets no more work. */
    public function rm(string $name): array { return $this->land->run(['runner', 'rm', $name]); }
}

/** Failed `runs-on: land` jobs that are still held, so you can look inside. Off until an admin turns it on. */
final class Shell
{
    public function __construct(private readonly Land $land) {}

    public function list(): array { return $this->land->run(['shell']); }
    public function enable(bool $on): array { return $this->land->run(['shell', $on ? 'on' : 'off']); }
    /** Run one shell line in a held job. exit and output are in the answer; a non-zero exit does not throw. */
    public function run(int|string $job, string $command): array { return $this->land->run(['shell', (string) $job, '--', $command]); }
    /** Let the machine go now. */
    public function end(int|string $job): array { return $this->land->run(['shell', (string) $job, '--end']); }
}

/** Runs the land CLI. With no arguments it runs `land` on PATH in this process's working directory. */
final class Land
{
    public readonly Secrets $secrets;
    public readonly Repos $repos;
    public readonly Runners $runners;
    public readonly Shell $shell;

    /** @param array<string,string> $env extra environment for the CLI, e.g. LAND_TOKEN */
    public function __construct(
        private readonly string $bin = 'land',
        private readonly ?string $cwd = null,
        private readonly array $env = [],
    ) {
        $this->secrets = new Secrets($this);
        $this->repos = new Repos($this);
        $this->runners = new Runners($this);
        $this->shell = new Shell($this);
    }

    /** Run `land <args> --json` and return its JSON; a non-zero exit throws the typed exception. */
    public function run(array $args, string $stdin = ''): array
    {
        $err = tmpfile();   // stderr goes to a file so a full pipe can never stall the call
        $at = array_search('--', $args, true);   // the words after -- belong to the command it names
        $at = $at === false ? count($args) : $at;
        $p = proc_open([$this->bin, ...array_slice($args, 0, $at), '--json', ...array_slice($args, $at)], [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => $err], $pipes,
            $this->cwd, $this->env ? array_merge(getenv(), $this->env) : null);
        if (!is_resource($p)) {
            throw LandException::for(-1, ['error' => 'land did not start']);
        }
        @fwrite($pipes[0], $stdin);   // a CLI that exits without reading its stdin closes the pipe
        fclose($pipes[0]);
        $out = stream_get_contents($pipes[1]);
        fclose($pipes[1]);
        $code = proc_close($p);
        rewind($err);
        $stderr = trim((string) stream_get_contents($err));
        $lines = preg_split('/\R/', trim((string) $out));
        $last = end($lines) ?: '';
        $answer = $last === '' ? [] : json_decode($last, true);
        if (!is_array($answer)) {
            $answer = ['error' => "land printed no JSON (exit $code): " . substr($stderr, -500)];
        }
        // a command run in a held job exits with its own code, which is an answer and not an error of land's
        $ran = ($args[0] ?? '') === 'shell' && isset($answer['exit']);
        if ($code !== 0 && !$ran) {
            throw LandException::for($code, $answer);
        }
        return $answer;
    }

    /**
     * Merge branches onto a target on land and prove the result. Exit 1 (some refused) throws RefusedException. Run
     * $answer['local']['push'] to move the target.
     */
    public function merge(array $branches, string $onto): array
    {
        return $this->run(['merge', ...$branches, '--onto', $onto]);
    }

    /**
     * Test the working tree on land, uncommitted edits included: every test, or only the named units. Moves no branch.
     * A failing test throws RefusedException. $restore also writes the output of each passing `keep` line here.
     */
    public function check(array $units = [], ?string $onto = null, bool $restore = false): array
    {
        return $this->run(['check', ...$units, ...($onto !== null ? ['--onto', $onto] : []),
            ...($restore ? ['--restore'] : [])]);
    }

    /**
     * Build on land's Linux and copy the result into this checkout: a `keep` line of .land/tests by name, or a Rust
     * binary with $bin.
     */
    public function build(?string $unit = null, ?string $bin = null): array
    {
        return $this->run(['build', ...($unit !== null ? [$unit] : []), ...($bin !== null ? ['--bin', $bin] : [])]);
    }

    /** Stop a check, merge or add that is still running (job in a StillRunningException's answer). */
    public function cancel(string $job): array
    {
        return $this->run(['cancel', $job]);
    }

    /** Connect this repository, once. */
    public function add(): array
    {
        return $this->run(['add']);
    }

    /** Who this machine is signed in as, this month's usage, recent merges and a dashboard link. */
    public function status(): array
    {
        return $this->run(['status']);
    }

    /** Check a commit's or tree's attestation offline against land's public keys ($pubkey, a keys file). */
    public function verify(string $ref, string $pubkey, ?string $policy = null, ?string $protected = null,
        ?string $repo = null): array
    {
        $a = ['verify', $ref, '--pubkey', $pubkey];
        foreach (['--policy' => $policy, '--protected' => $protected, '--repo' => $repo] as $k => $v) {
            if ($v !== null) {
                array_push($a, $k, $v);
            }
        }
        return $this->run($a);
    }

    /** The policy hash verify can pin, from the .land files committed at $ref. Offline, no keys needed. */
    public function printPolicy(string $ref): array
    {
        return $this->run(['verify', $ref, '--print-policy']);
    }

    /** Whether land checks this repository's GitHub pull requests itself; true/false turns it on or off (owner only). */
    public function github(?bool $on = null): array
    {
        return $this->run(['github', ...($on === null ? [] : [$on ? 'on' : 'off'])]);
    }

    /** What would make this repository's CI faster, measured by land on its recent merges. */
    public function advise(): array
    {
        return $this->run(['advise']);
    }

    /** Tell land what it did wrong (no code, no secrets); land's answer comes back once. */
    public function report(string $title, ?string $body = null, ?string $job = null): array
    {
        return $this->run(['report', '--title', $title, ...($body !== null ? ['--body', $body] : []),
            ...($job !== null ? ['--job', $job] : [])]);
    }

    /** Your reports and land's replies. */
    public function reports(): array
    {
        return $this->run(['report', '--list']);
    }

    /**
     * The whole output of each test that failed in the last check, merge or add on this machine, or of the named one.
     * To run one again with your local changes, use check([$name]).
     */
    public function logs(?string $name = null): array
    {
        return $this->run(['logs', ...($name !== null ? [$name] : [])]);
    }
}
