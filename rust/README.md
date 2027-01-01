# land SDK for Rust

Typed wrappers over the `land` command line. Each call runs `land ... --json` and gives you back the JSON it prints as a `serde_json::Value`.
The SDK has no network code of its own, so it signs in the same way the CLI does (your `land login`, or `LAND_TOKEN`
in the environment). Install the `land` CLI first. One dependency, `serde_json`.

It is not published to crates.io yet. Add it from the public repository.

```toml
# Cargo.toml
[dependencies]
useland = { git = "https://github.com/Ataraxy-Labs/land-sdk", tag = "v0.3.0" }
```

```rust
use useland::{CheckOptions, Kind, Land};

let land = Land::new().cwd("/path/to/repo");

match land.merge(&["sub/api", "sub/ledger"], "main") {
    Ok(answer) => println!("{}", answer["local"]["push"]), // the push command that moves main
    Err(e) if e.kind == Kind::Refused => println!("{} {:?}", e.answer["refused"], e.fix),
    Err(e) => return Err(e.into()),
}

land.status()?;                                     // who you are, this month's usage, recent merges
land.check(&["users"], &CheckOptions::default())?;  // test your uncommitted changes on land
land.build(Some("web"), None)?;                     // build on land's Linux and copy the result here
land.logs(Some("users"))?;                          // the output of a failed test
land.runners().list()?;                             // your own machines
land.secrets().set("STRIPE_KEY", &std::env::var("STRIPE_KEY")?)?;
```

Every non-zero exit returns a `LandError` with `kind`, `code`, `fix` (the command that fixes it), `docs` and the whole
`answer`.

| exit | `kind` | means |
|---|---|---|
| 1 | `Kind::Refused` | a branch was refused (the answer still holds what landed), or a check failed |
| 2 | `Kind::Usage` | a usage or local error |
| 3 | `Kind::StillRunning` | land is still working, so make the same call again |
| 4 | `Kind::CouldNotCheck` | land could not check, so make the same call again |

`run` gives the whole JSON object of any call. Tests run against a fake `land` in `fake` with
`cargo test --tests`.
