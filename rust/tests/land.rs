//! Runs the SDK against the fake `land` in fake, named as the executable.
use std::path::PathBuf;
use useland::{CheckOptions, Kind, Land, VerifyOptions};

fn fake(name: &str) -> (Land, PathBuf) {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let log = std::env::temp_dir().join(format!("useland-rs-{}-{name}", std::process::id()));
    let mut land = Land::new().env("FAKE_LAND_LOG", log.to_str().unwrap());
    land.bin = Some(root.join("../fake/land"));
    (land, log)
}
fn argv(log: &PathBuf) -> String {
    std::fs::read_to_string(log).unwrap().trim().to_owned()
}

#[test]
fn merge_returns_the_answer_and_passes_json() {
    let (land, log) = fake("merge");
    let a = land.merge(&["sub/ok"], "main").unwrap();
    assert_eq!(a["landed"][0], "sub/ok");
    assert_eq!(a["local"]["push"], "git push --atomic origin abc:refs/heads/main refs/land/attestations");
    assert_eq!(argv(&log), "merge sub/ok --onto main --json");
}

#[test]
fn exit_1_is_refused_and_keeps_the_answer() {
    let (land, _) = fake("refused");
    let e = land.merge(&["sub/bad"], "main").unwrap_err();
    assert_eq!((e.kind, e.code), (Kind::Refused, 1));
    assert_eq!(e.answer["refused"].as_array().unwrap().len(), 1);
}

#[test]
fn exit_2_carries_fix_and_docs() {
    let (land, _) = fake("usage");
    let e = land.logs(Some("users")).unwrap_err();
    assert_eq!(e.kind, Kind::Usage);
    assert_eq!(e.fix.as_deref(), Some("land check"));
    assert_eq!(e.docs.as_deref(), Some("https://useland.dev/docs/errors#exit-2"));
}

#[test]
fn exit_3_is_still_running() {
    let (land, _) = fake("running");
    let e = land.add().unwrap_err();
    assert_eq!(e.kind, Kind::StillRunning);
    assert_eq!(e.fix.as_deref(), Some("land add"));
}

#[test]
fn check_build_and_cancel() {
    let (land, log) = fake("check");
    let o = CheckOptions { onto: Some("main".into()), restore: true };
    assert_eq!(land.check(&["users"], &o).unwrap()["ok"], true);
    assert_eq!(argv(&log), "check users --onto main --restore --json");
    let e = land.check(&["broken"], &CheckOptions::default()).unwrap_err();
    assert_eq!((e.kind, &e.answer["failing"][0]["test"]), (Kind::Refused, &"broken".into()));
    land.build(Some("web"), None).unwrap();
    assert_eq!(argv(&log), "build web --json");
    assert_eq!(land.cancel("j1").unwrap()["cancelled"], true);
    assert_eq!(argv(&log), "cancel j1 --json");
}

#[test]
fn shell_puts_json_before_the_command_and_its_exit_is_an_answer() {
    let (land, log) = fake("shell");
    let a = land.shell().run("12", "false").unwrap();
    assert_eq!((&a["exit"], &a["output"]), (&1.into(), &"no\n".into()));
    assert_eq!(argv(&log), "shell 12 --json -- false");
    land.shell().end("12").unwrap();
    assert_eq!(argv(&log), "shell 12 --end --json");
}

#[test]
fn runners() {
    let (land, log) = fake("runners");
    land.runners().add(Some("box"), Some("gpu")).unwrap();
    assert_eq!(argv(&log), "runner add box --label gpu --json");
    land.runners().rm("box").unwrap();
    assert_eq!(argv(&log), "runner rm box --json");
}

#[test]
fn status_repos_github_verify() {
    let (land, log) = fake("status");
    assert_eq!(land.status().unwrap()["owner"], "me");
    land.repos().rm("me/shop").unwrap();
    assert_eq!(argv(&log), "repo rm me/shop --yes --json");
    assert_eq!(land.github(Some(true)).unwrap()["check"], true);
    assert_eq!(argv(&log), "github on --json");
    let v = land.verify("HEAD", "keys.json", &VerifyOptions { protected: Some("main".into()), ..Default::default() }).unwrap();
    assert_eq!(v["ok"], true);
    assert_eq!(argv(&log), "verify HEAD --pubkey keys.json --protected main --json");
}

#[test]
fn a_secrets_value_goes_on_stdin() {
    let (land, log) = fake("secret");
    land.secrets().set("STRIPE_KEY", "sk_test_1").unwrap();
    assert_eq!(argv(&log), "secret set STRIPE_KEY --json");
    assert_eq!(std::fs::read_to_string(format!("{}.stdin", log.display())).unwrap(), "sk_test_1");
    land.secrets().set_from("AWS_TOKEN", "oidc:sts.amazonaws.com").unwrap();
    assert_eq!(argv(&log), "secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json");
}
