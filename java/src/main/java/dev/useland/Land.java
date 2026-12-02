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

    /**
     * {@code land add}'s switches. land sizes a check and bounds its time itself; a .land/tests line's
     * {@code ;; cpu=N} sizes that line.
     */
    public static final class AddOptions {
        public boolean dryRun;
        public String plane;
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
        argv.addAll(args);
        argv.add("--json");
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
        if (code != 0) throw LandException.of(code, answer);
        return answer;
    }

    /** Run with nothing on stdin. */
    public Map<String, Object> run(List<String> args) {
        return run(args, "");
    }

    /** Merge branches onto a target on land and prove the result. Exit 1 (some refused) throws LandException.Refused. */
    public Map<String, Object> merge(List<String> branches, String onto) {
        return merge(branches, onto, false);
    }

    /** With resultTree it passes {@code --result tree}. */
    public Map<String, Object> merge(List<String> branches, String onto, boolean resultTree) {
        return merge(branches, onto, resultTree, false);
    }

    /** fresh runs every test command, carrying none (a nightly run that catches flaky tests). */
    public Map<String, Object> merge(List<String> branches, String onto, boolean resultTree, boolean fresh) {
        List<String> a = new ArrayList<>(List.of("merge"));
        a.addAll(branches);
        a.addAll(List.of("--onto", onto));
        if (resultTree) a.addAll(List.of("--result", "tree"));
        if (fresh) a.add("--fresh");
        return run(a);
    }

    /** Connect this repository with the defaults. */
    public Map<String, Object> add() {
        return add(new AddOptions());
    }

    /** Connect this repository (or preview with dryRun). */
    public Map<String, Object> add(AddOptions o) {
        List<String> a = new ArrayList<>(List.of("add"));
        if (o.dryRun) a.add("--dry-run");
        if (o.plane != null) a.addAll(List.of("--plane", o.plane));
        return run(a);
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

    /** The account's self-hosted data planes. Making one needs the owner's browser: {@code land plane create}. */
    public Planes planes() {
        return new Planes();
    }

    public final class Planes {
        public Map<String, Object> list() {
            return run(List.of("plane", "list"));
        }

        /** Remove a plane (and unregister its repositories), or with repo (id null) unregister one repository. */
        public Map<String, Object> rm(String id, String repo) {
            return repo != null ? run(List.of("plane", "rm", "--repo", repo)) : run(List.of("plane", "rm", id));
        }
    }

    /**
     * The output of the tests the last merge refused (all when name is null, or the named one). With run, a command
     * in that test's view on land's runner, with your local changes (this replaces the old local()).
     */
    public Map<String, Object> logs(String name, String run) {
        List<String> a = new ArrayList<>(List.of("logs"));
        if (name != null) a.add(name);
        if (run != null) a.addAll(List.of("--run", run));
        return run(a);
    }

    public Map<String, Object> logs(String name) {
        return logs(name, null);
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
