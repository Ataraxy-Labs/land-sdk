package dev.useland;

import java.io.File;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Typed wrappers over the land CLI.
 *
 * <p>Every call runs {@code land ... --json}, reads the one JSON object it prints on stdout and returns it as a map.
 * A non-zero exit throws a {@link LandException} carrying land's fix and docs. No network code: the CLI does all of
 * that, with your login or LAND_TOKEN.
 */
public final class Land {
    private String bin = "land";
    private File cwd;
    private final Map<String, String> env = new LinkedHashMap<>();

    /** Runs {@code land} on PATH in this process's working directory. */
    public Land() {}

    /** The land executable (default: land on PATH). */
    public Land bin(String path) {
        this.bin = path;
        return this;
    }

    /** The repository to run in (default: this process's working directory). */
    public Land cwd(String dir) {
        this.cwd = new File(dir);
        return this;
    }

    /** Extra environment for the CLI, for example LAND_TOKEN. */
    public Land env(String key, String value) {
        this.env.put(key, value);
        return this;
    }

    /** {@code land verify}'s optional checks. A null leaves that check out. */
    public static final class VerifyOptions {
        public String policy;
        public String protectedBranch;
        public String repo;
    }

    /** Run {@code land <args> --json} and return its JSON. A non-zero exit throws the typed exception. */
    @SuppressWarnings("unchecked")
    public Map<String, Object> run(List<String> args, String stdin) {
        List<String> argv = new ArrayList<>();
        argv.add(bin);
        int at = args.contains("--") ? args.indexOf("--") : args.size(); // the words after -- belong to the command it names
        argv.addAll(args.subList(0, at));
        argv.add("--json");
        argv.addAll(args.subList(at, args.size()));
        int code;
        String out;
        String err;
        try {
            Path errFile = Files.createTempFile("useland", ".err"); // stderr goes to a file so a full pipe can never stall
            try {
                ProcessBuilder b = new ProcessBuilder(argv).redirectError(errFile.toFile());
                if (cwd != null) b.directory(cwd);
                b.environment().putAll(env);
                Process p = b.start();
                try (OutputStream in = p.getOutputStream()) {
                    in.write(stdin.getBytes(StandardCharsets.UTF_8));
                } catch (IOException closed) {
                    // a CLI that exits without reading its stdin closes the pipe
                }
                out = new String(p.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
                code = p.waitFor();
                err = Files.readString(errFile).strip();
            } finally {
                Files.deleteIfExists(errFile);
            }
        } catch (IOException e) {
            throw LandException.of(-1, Map.of("error", "land did not start: " + e.getMessage()));
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw LandException.of(-1, Map.of("error", "interrupted while land was running"));
        }
        String[] lines = out.strip().split("\n");
        String last = lines[lines.length - 1];
        Map<String, Object> answer;
        try {
            answer = last.isEmpty() ? new LinkedHashMap<>() : (Map<String, Object>) Json.parse(last);
        } catch (IllegalArgumentException | ClassCastException e) {
            String tail = err.length() > 500 ? err.substring(err.length() - 500) : err;
            answer = new LinkedHashMap<>(Map.of("error", "land printed no JSON (exit " + code + "): " + tail));
        }
        // a command run in a held job exits with its own code, which is an answer and not an error of land's
        boolean ran = !args.isEmpty() && args.get(0).equals("shell") && answer.containsKey("exit");
        if (code != 0 && !ran) throw LandException.of(code, answer);
        return answer;
    }

    /** Run with nothing on stdin. */
    public Map<String, Object> run(List<String> args) {
        return run(args, "");
    }

    /**
     * Merge branches onto a target on land and prove the result. Exit 1 (some refused) throws LandException.Refused.
     * The answer's {@code local.push} is the command that moves the target.
     */
    public Map<String, Object> merge(List<String> branches, String onto) {
        List<String> a = new ArrayList<>(List.of("merge"));
        a.addAll(branches);
        a.addAll(List.of("--onto", onto));
        return run(a);
    }

    /**
     * Test the working tree on land, uncommitted edits included: every test when nothing is named, or only the named
     * units. Moves no branch. A failing test throws LandException.Refused.
     */
    public Map<String, Object> check(String... units) {
        return check(List.of(units), null, false);
    }

    /**
     * With onto (may be null) it checks against that branch; with restore it also writes the output of each passing
     * {@code keep} line into the working tree.
     */
    public Map<String, Object> check(List<String> units, String onto, boolean restore) {
        List<String> a = new ArrayList<>(List.of("check"));
        a.addAll(units);
        if (onto != null) a.addAll(List.of("--onto", onto));
        if (restore) a.add("--restore");
        return run(a);
    }

    /**
     * Build on land's Linux and copy the result into this checkout: a {@code keep} line of .land/tests by name, or a
     * Rust binary with bin. Either may be null.
     */
    public Map<String, Object> build(String unit, String bin) {
        List<String> a = new ArrayList<>(List.of("build"));
        if (unit != null) a.add(unit);
        if (bin != null) a.addAll(List.of("--bin", bin));
        return run(a);
    }

    /** Stop a check, merge or add that is still running (job in a LandException.StillRunning's answer). */
    public Map<String, Object> cancel(String job) {
        return run(List.of("cancel", job));
    }

    /** Connect this repository, once. */
    public Map<String, Object> add() {
        return run(List.of("add"));
    }

    /** Who this machine is signed in as, this month's usage, recent merges and a dashboard link. */
    public Map<String, Object> status() {
        return run(List.of("status"));
    }

    /** Check a commit's or tree's attestation offline against land's public keys (pubkey, a keys file). */
    public Map<String, Object> verify(String ref, String pubkey, VerifyOptions o) {
        List<String> a = new ArrayList<>(List.of("verify", ref, "--pubkey", pubkey));
        if (o != null && o.policy != null) a.addAll(List.of("--policy", o.policy));
        if (o != null && o.protectedBranch != null) a.addAll(List.of("--protected", o.protectedBranch));
        if (o != null && o.repo != null) a.addAll(List.of("--repo", o.repo));
        return run(a);
    }

    /** The policy hash verify can pin, from the .land files committed at ref. Offline, no keys needed. */
    public Map<String, Object> printPolicy(String ref) {
        return run(List.of("verify", ref, "--print-policy"));
    }

    /** Whether land checks this repository's GitHub pull requests itself; true/false turns it on or off (owner only). */
    public Map<String, Object> github(Boolean on) {
        List<String> a = new ArrayList<>(List.of("github"));
        if (on != null) a.add(on ? "on" : "off");
        return run(a);
    }

    /** What would make this repository's CI faster, measured by land on its recent merges. */
    public Map<String, Object> advise() {
        return run(List.of("advise"));
    }

    /** Tell land what it did wrong (no code, no secrets); body and job may be null. */
    public Map<String, Object> report(String title, String body, String job) {
        List<String> a = new ArrayList<>(List.of("report", "--title", title));
        if (body != null) a.addAll(List.of("--body", body));
        if (job != null) a.addAll(List.of("--job", job));
        return run(a);
    }

    /** Your reports and land's replies. */
    public Map<String, Object> reports() {
        return run(List.of("report", "--list"));
    }

    /** The account's repositories. */
    public Repos repos() {
        return new Repos();
    }

    public final class Repos {
        public Map<String, Object> list() {
            return run(List.of("repo", "list"));
        }

        /** Delete one from the account (kept: {@code land add} in it brings it back). Owner only, not a LAND_TOKEN. */
        public Map<String, Object> rm(String name) {
            return run(List.of("repo", "rm", name, "--yes"));
        }
    }

    /** Your own machines that run this repository's tests. */
    public Runners runners() {
        return new Runners();
    }

    public final class Runners {
        public Map<String, Object> list() {
            return run(List.of("runner", "list"));
        }

        /**
         * Connect the machine ssh calls host, or this one when host is null. With a label (may be null) it takes only
         * the lines of .land/tests that say {@code ;; on=LABEL}.
         */
        public Map<String, Object> add(String host, String label) {
            List<String> a = new ArrayList<>(List.of("runner", "add"));
            if (host != null) a.add(host);
            if (label != null) a.addAll(List.of("--label", label));
            return run(a);
        }

        /** The command to paste on a machine instead. It holds the machine's token, so treat it as a secret. */
        public Map<String, Object> command(String label) {
            List<String> a = new ArrayList<>(List.of("runner", "add", "--print"));
            if (label != null) a.addAll(List.of("--label", label));
            return run(a);
        }

        /** By name or id: it gets no more work. */
        public Map<String, Object> rm(String name) {
            return run(List.of("runner", "rm", name));
        }
    }

    /** Failed {@code runs-on: land} jobs that are still held, so you can look inside. Off until an admin turns it on. */
    public Shell shell() {
        return new Shell();
    }

    public final class Shell {
        public Map<String, Object> list() {
            return Land.this.run(List.of("shell"));
        }

        public Map<String, Object> enable(boolean on) {
            return Land.this.run(List.of("shell", on ? "on" : "off"));
        }

        /** Run one shell line in a held job. exit and output are in the answer; a non-zero exit does not throw. */
        public Map<String, Object> run(String job, String command) {
            return Land.this.run(List.of("shell", job, "--", command));
        }

        /** Let the machine go now. */
        public Map<String, Object> end(String job) {
            return Land.this.run(List.of("shell", job, "--end"));
        }
    }

    /**
     * The whole output of each test that failed in the last check, merge or add on this machine, or of the named one
     * (name may be null). To run one again with your local changes, use check with its name.
     */
    public Map<String, Object> logs(String name) {
        return run(name == null ? List.of("logs") : List.of("logs", name));
    }

    /** This repository's secrets. A value goes on stdin, never in an argument. */
    public Secrets secrets() {
        return new Secrets();
    }

    public final class Secrets {
        /** Store one secret. */
        public Map<String, Object> set(String name, String value) {
            return run(List.of("secret", "set", name), value);
        }

        /** No stored value: a fresh token for every job, such as {@code oidc:sts.amazonaws.com}. */
        public Map<String, Object> setFrom(String name, String source) {
            return run(List.of("secret", "set", name, "--from", source));
        }

        /** Store every NAME=value line of a .env text. */
        public Map<String, Object> setMany(String dotenv) {
            return run(List.of("secret", "set"), dotenv);
        }

        public Map<String, Object> list() {
            return run(List.of("secret", "list"));
        }

        public Map<String, Object> rm(String name) {
            return run(List.of("secret", "rm", name));
        }
    }
}
