"""Runs the SDK against the fake `land` in fake, put first on PATH."""
import os
import pathlib
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from land_sdk import Land, RefusedError, StillRunningError, UsageError  # noqa: E402

LOG = os.path.join(tempfile.mkdtemp(prefix="land-sdk-"), "argv")
os.environ["PATH"] = f"{HERE.parent.parent / 'fake'}{os.pathsep}{os.environ['PATH']}"
os.environ["FAKE_LAND_LOG"] = LOG


def argv() -> str:
    return pathlib.Path(LOG).read_text().strip()


class LandTest(unittest.TestCase):
    land = Land()

    def test_merge_returns_the_answer_and_passes_json(self):
        answer = self.land.merge(["sub/ok"], "main")
        self.assertEqual(answer["landed"], ["sub/ok"])
        self.assertEqual(answer["local"]["push"], "git push --atomic origin abc:refs/heads/main refs/land/attestations")
        self.assertEqual(argv(), "merge sub/ok --onto main --json")

    def test_exit_1_is_refused_and_keeps_the_answer(self):
        with self.assertRaises(RefusedError) as e:
            self.land.merge(["sub/bad"], "main")
        self.assertEqual(e.exception.answer["refused"][0]["who"], "sub/bad")

    def test_exit_2_carries_fix_and_docs(self):
        with self.assertRaises(UsageError) as e:
            self.land.logs("users")
        self.assertEqual(e.exception.fix, "land check")
        self.assertEqual(e.exception.docs, "https://useland.dev/docs/errors#exit-2")

    def test_exit_3_is_still_running(self):
        with self.assertRaises(StillRunningError) as e:
            self.land.add()
        self.assertEqual(e.exception.fix, "land add")

    def test_check_build_and_cancel(self):
        self.assertIs(self.land.check(["users"], onto="main", restore=True)["ok"], True)
        self.assertEqual(argv(), "check users --onto main --restore --json")
        with self.assertRaises(RefusedError) as e:
            self.land.check(["broken"])
        self.assertEqual(e.exception.answer["failing"][0]["test"], "broken")
        self.land.build("web")
        self.assertEqual(argv(), "build web --json")
        self.assertIs(self.land.cancel("j1")["cancelled"], True)
        self.assertEqual(argv(), "cancel j1 --json")

    def test_shell_puts_json_before_the_command_and_its_exit_is_an_answer(self):
        self.assertEqual(self.land.shell.list()["held"][0]["job"], 12)
        self.assertEqual(self.land.shell.run(12, "false"), {"exit": 1, "output": "no\n"})
        self.assertEqual(argv(), "shell 12 --json -- false")
        self.land.shell.end(12)
        self.assertEqual(argv(), "shell 12 --end --json")

    def test_runners(self):
        self.assertEqual(len(self.land.runners.list()["runners"]), 1)
        self.land.runners.add("box", label="gpu")
        self.assertEqual(argv(), "runner add box --label gpu --json")
        self.land.runners.rm("box")
        self.assertEqual(argv(), "runner rm box --json")

    def test_status_repos_github_verify(self):
        self.assertEqual(self.land.status()["owner"], "me")
        self.assertEqual(self.land.repos.list()["repos"][0]["repo"], "me/shop")
        self.land.repos.rm("me/shop")
        self.assertEqual(argv(), "repo rm me/shop --yes --json")
        self.assertIs(self.land.github(on=True)["check"], True)
        self.assertEqual(argv(), "github on --json")
        self.assertIs(self.land.verify("HEAD", "keys.json", protected="main")["ok"], True)
        self.assertEqual(argv(), "verify HEAD --pubkey keys.json --protected main --json")

    def test_a_secrets_value_goes_on_stdin(self):
        self.land.secrets.set("STRIPE_KEY", "sk_test_1")
        self.assertEqual(argv(), "secret set STRIPE_KEY --json")
        self.assertEqual(pathlib.Path(LOG + ".stdin").read_text(), "sk_test_1")
        self.land.secrets.set_from("AWS_TOKEN", "oidc:sts.amazonaws.com")
        self.assertEqual(argv(), "secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json")


if __name__ == "__main__":
    unittest.main()
