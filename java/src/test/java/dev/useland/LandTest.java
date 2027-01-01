package dev.useland;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Runs the SDK against the fake {@code land} in fake, named as the executable. No test framework, so there is
 * nothing to download: {@code sh test.sh} compiles and runs this, and it exits 0 when every check passes.
 */
public final class LandTest {
    interface Body {
        void run(Land land, Path log) throws Exception;
    }

    static int failed = 0;

    static void test(String name, Body body) {
        Path log = Path.of(System.getProperty("java.io.tmpdir"), "useland-java-" + UUID.randomUUID());
        Land land = new Land().bin(Path.of("..", "fake", "land").toAbsolutePath().normalize().toString())
                .env("FAKE_LAND_LOG", log.toString());
        try {
            body.run(land, log);
            System.out.println("ok   " + name);
        } catch (Throwable e) {
            failed++;
            System.out.println("FAIL " + name + ": " + e);
        }
    }

    static void eq(Object want, Object got) {
        if (!java.util.Objects.equals(want, got)) throw new AssertionError("wanted " + want + ", got " + got);
    }

    static <T extends LandException> T thrown(Class<T> type, Runnable f) {
        try {
            f.run();
        } catch (LandException e) {
            return type.cast(e);
        }
        throw new AssertionError("no " + type.getSimpleName());
    }

    static String argv(Path log) throws Exception {
        return Files.readString(log).strip();
    }

    @SuppressWarnings("unchecked")
    public static void main(String[] args) {
        test("merge returns the answer and passes --json", (land, log) -> {
            Map<String, Object> a = land.merge(List.of("sub/ok"), "main");
            eq(List.of("sub/ok"), a.get("landed"));
            eq("git push --atomic origin abc:refs/heads/main refs/land/attestations",
                    ((Map<String, Object>) a.get("local")).get("push"));
            eq("merge sub/ok --onto main --json", argv(log));
        });
        test("exit 1 is refused and keeps the answer", (land, log) -> {
            LandException.Refused e = thrown(LandException.Refused.class, () -> land.merge(List.of("sub/bad"), "main"));
            eq(1, e.code);
            eq(1, ((List<Object>) e.answer.get("refused")).size());
        });
        test("exit 2 carries fix and docs", (land, log) -> {
            LandException e = thrown(LandException.Usage.class, () -> land.logs("users"));
            eq("land check", e.fix);
            eq("https://useland.dev/docs/errors#exit-2", e.docs);
        });
        test("exit 3 is still running", (land, log) ->
                eq("land add", thrown(LandException.StillRunning.class, land::add).fix));
        test("check, build and cancel", (land, log) -> {
            eq(true, land.check(List.of("users"), "main", true).get("ok"));
            eq("check users --onto main --restore --json", argv(log));
            eq(1, ((List<Object>) thrown(LandException.Refused.class, () -> land.check("broken")).answer.get("failing")).size());
            land.build("web", null);
            eq("build web --json", argv(log));
            eq(true, land.cancel("j1").get("cancelled"));
            eq("cancel j1 --json", argv(log));
        });
        test("shell puts --json before the command, and its exit is an answer", (land, log) -> {
            eq(Map.of("exit", 1L, "output", "no\n"), land.shell().run("12", "false"));
            eq("shell 12 --json -- false", argv(log));
            land.shell().end("12");
            eq("shell 12 --end --json", argv(log));
        });
        test("runners", (land, log) -> {
            land.runners().add("box", "gpu");
            eq("runner add box --label gpu --json", argv(log));
            land.runners().rm("box");
            eq("runner rm box --json", argv(log));
        });
        test("status, repos, github and verify", (land, log) -> {
            eq("me", land.status().get("owner"));
            eq(159L, ((Map<String, Object>) land.status().get("usage")).get("computeMinutes"));
            land.repos().rm("me/shop");
            eq("repo rm me/shop --yes --json", argv(log));
            eq(true, land.github(true).get("check"));
            eq("github on --json", argv(log));
            Land.VerifyOptions v = new Land.VerifyOptions();
            v.protectedBranch = "main";
            eq(true, land.verify("HEAD", "keys.json", v).get("ok"));
            eq("verify HEAD --pubkey keys.json --protected main --json", argv(log));
        });
        test("a secret's value goes on stdin", (land, log) -> {
            land.secrets().set("STRIPE_KEY", "sk_test_1");
            eq("secret set STRIPE_KEY --json", argv(log));
            eq("sk_test_1", Files.readString(Path.of(log + ".stdin")));
            land.secrets().setFrom("AWS_TOKEN", "oidc:sts.amazonaws.com");
            eq("secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json", argv(log));
        });
        test("the JSON reader handles escapes, nesting and numbers", (land, log) -> {
            Map<String, Object> m = (Map<String, Object>) Json.parse(
                    "{\"a\":\"x\\n\\u00e9\\\"\",\"b\":[1,-2.5,1e3,true,null,{}],\"c\":{\"d\":[]}}");
            eq("x\né\"", m.get("a"));
            eq(List.of(1L, -2.5, 1000.0, true), ((List<Object>) m.get("b")).subList(0, 4));
            eq(null, ((List<Object>) m.get("b")).get(4));
        });
        System.out.println(failed == 0 ? "10 passed" : failed + " failed");
        System.exit(failed == 0 ? 0 : 1);
    }
}
