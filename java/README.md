# land SDK for Java

Typed wrappers over the `land` command line. Each call runs `land ... --json` and gives you back the JSON it prints as a `Map<String, Object>`.
The SDK has no network code of its own, so it signs in the same way the CLI does (your `land login`, or `LAND_TOKEN`
in the environment). Install the `land` CLI first. No dependencies, Java 17 or newer.

It is not published to Maven Central yet. Build it from the public repository.

```sh
git clone --branch v0.3.0 https://github.com/Ataraxy-Labs/land-sdk
cd land-sdk/java && mvn install    # then depend on dev.useland:useland:0.3.0
# or with no Maven: javac -d out $(find src/main -name '*.java') and put out on the classpath
```

```java
import dev.useland.Land;
import dev.useland.LandException;

Land land = new Land().cwd("/path/to/repo");

try {
    Map<String, Object> answer = land.merge(List.of("sub/api", "sub/ledger"), "main");
    System.out.println(((Map<?, ?>) answer.get("local")).get("push")); // the push command that moves main
} catch (LandException.Refused e) {
    System.out.println(e.answer.get("refused") + " " + e.fix);
}

land.status();                                 // who you are, this month's usage, recent merges
land.check("users");                           // test your uncommitted changes on land
land.build("web", null);                       // build on land's Linux and copy the result here
land.logs("users");                            // the output of a failed test
land.runners().list();                         // your own machines
land.secrets().set("STRIPE_KEY", System.getenv("STRIPE_KEY"));
```

Every non-zero exit throws an unchecked exception with `code`, `fix` (the command that fixes it), `docs` and the whole
`answer`. Each one extends `LandException`, so catching that catches them all.

| exit | exception | means |
|---|---|---|
| 1 | `LandException.Refused` | a branch was refused (the answer still holds what landed), or a check failed |
| 2 | `LandException.Usage` | a usage or local error |
| 3 | `LandException.StillRunning` | land is still working, so make the same call again |
| 4 | `LandException.CouldNotCheck` | land could not check, so make the same call again |

`run` gives the whole JSON object of any call. A JSON object is a `Map`, an array a `List`, and a number a `Long` or a
`Double`. Tests run against a fake `land` in `fake` with `sh test.sh`, which needs only `javac`.
