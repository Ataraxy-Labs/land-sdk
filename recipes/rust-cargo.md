# rust-cargo

Rust from rustup with crates vendored so tests run offline. Every test binary is built once (without debug info or
incremental caches), then each crate's library tests, its doctests, its binary tests and each integration test run after
it, from that crate's own folder. The units are the targets that the manifests say `cargo test --workspace` tests, however
deep or oddly placed; the patterns below stand for the usual layout.

when: Cargo.toml

## setup.sh

```sh
#!/bin/sh
set -e
apt-get update -qq && apt-get install -y -qq curl ca-certificates gcc libc6-dev
export HOME=/root RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo
curl -fsSL https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal --default-toolchain stable
ln -sfn "$(/opt/cargo/bin/rustc --print sysroot)" /opt/rust
mkdir -p .cargo vendor && PATH=/opt/rust/bin:$PATH GIT_DIR=/nonexistent /opt/rust/bin/cargo vendor vendor > .cargo/config.toml
chmod -R a+rX /opt/rustup vendor .cargo Cargo.lock
```

## tests

```
# name  folder  files  command
build   .       -  PATH=/opt/rust/bin:$PATH CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0 CARGO_INCREMENTAL=0 cargo test --offline --workspace --no-run ;; keep cpu=4
lib     .       {src/lib.rs,*/src/lib.rs,*/*/src/lib.rs,*/*/*/src/lib.rs}  cd {dir}/.. && PATH=/opt/rust/bin:$PATH CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0 CARGO_INCREMENTAL=0 cargo test --offline --lib ;; after=build
doc     .       {src/lib.rs,*/src/lib.rs,*/*/src/lib.rs,*/*/*/src/lib.rs}  cd $(dirname {file})/.. && PATH=/opt/rust/bin:$PATH CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0 CARGO_INCREMENTAL=0 cargo test --offline --doc ;; after=build
bin     .       {src,*/src,*/*/src,*/*/*/src}/{main.rs,bin/*.rs,bin/*/main.rs}  cd {dir}/.. && PATH=/opt/rust/bin:$PATH CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0 CARGO_INCREMENTAL=0 cargo test --offline --bins ;; after=build
tests   .       {tests,*/tests,*/*/tests,*/*/*/tests}/{*.rs,*/main.rs}  cd $(dirname {file})/.. && PATH=/opt/rust/bin:$PATH CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0 CARGO_INCREMENTAL=0 cargo test --offline --test $(basename {file} .rs) ;; after=build
```
