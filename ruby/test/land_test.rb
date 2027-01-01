# frozen_string_literal: true

# Runs the SDK against the fake `land` in fake, put first on PATH.
require "minitest/autorun"
require "tmpdir"
require_relative "../lib/useland"

class LandTest < Minitest::Test
  def setup
    @log = File.join(Dir.mktmpdir, "argv")
    ENV["FAKE_LAND_LOG"] = @log
    fake = File.expand_path("../../fake", __dir__)
    ENV["PATH"] = "#{fake}#{File::PATH_SEPARATOR}#{ENV['PATH']}" unless ENV["PATH"].start_with?(fake)
    @land = Useland::Land.new
  end

  def argv = File.read(@log).strip

  def test_merge_returns_the_answer_and_passes_json
    a = @land.merge(["sub/ok"], onto: "main")
    assert_equal ["sub/ok"], a["landed"]
    assert_equal "git push --atomic origin abc:refs/heads/main refs/land/attestations", a["local"]["push"]
    assert_equal "merge sub/ok --onto main --json", argv
  end

  def test_exit_1_is_refused_and_keeps_the_answer
    e = assert_raises(Useland::RefusedError) { @land.merge(["sub/bad"], onto: "main") }
    assert_equal 1, e.code
    assert_equal 1, e.answer["refused"].length
  end

  def test_exit_2_carries_fix_and_docs
    e = assert_raises(Useland::UsageError) { @land.logs("users") }
    assert_equal "land check", e.fix
    assert_equal "https://useland.dev/docs/errors#exit-2", e.docs
    assert_kind_of Useland::LandError, e
  end

  def test_exit_3_is_still_running
    e = assert_raises(Useland::StillRunningError) { @land.add }
    assert_equal "land add", e.fix
  end

  def test_check_build_and_cancel
    assert_equal true, @land.check(["users"], onto: "main", restore: true)["ok"]
    assert_equal "check users --onto main --restore --json", argv
    e = assert_raises(Useland::RefusedError) { @land.check(["broken"]) }
    assert_equal "broken", e.answer["failing"][0]["test"]
    @land.build("web")
    assert_equal "build web --json", argv
    assert_equal true, @land.cancel("j1")["cancelled"]
    assert_equal "cancel j1 --json", argv
  end

  def test_shell_puts_json_before_the_command_and_its_exit_is_an_answer
    assert_equal({ "exit" => 1, "output" => "no\n" }, @land.shell.run(12, "false"))
    assert_equal "shell 12 --json -- false", argv
    @land.shell.end(12)
    assert_equal "shell 12 --end --json", argv
  end

  def test_runners
    @land.runners.add("box", label: "gpu")
    assert_equal "runner add box --label gpu --json", argv
    @land.runners.rm("box")
    assert_equal "runner rm box --json", argv
  end

  def test_status_repos_github_verify
    assert_equal "me", @land.status["owner"]
    @land.repos.rm("me/shop")
    assert_equal "repo rm me/shop --yes --json", argv
    assert_equal true, @land.github(on: true)["check"]
    assert_equal "github on --json", argv
    assert_equal true, @land.verify("HEAD", pubkey: "keys.json", protected: "main")["ok"]
    assert_equal "verify HEAD --pubkey keys.json --protected main --json", argv
  end

  def test_a_secrets_value_goes_on_stdin
    @land.secrets.set("STRIPE_KEY", "sk_test_1")
    assert_equal "secret set STRIPE_KEY --json", argv
    assert_equal "sk_test_1", File.read("#{@log}.stdin")
    @land.secrets.set_from("AWS_TOKEN", "oidc:sts.amazonaws.com")
    assert_equal "secret set AWS_TOKEN --from oidc:sts.amazonaws.com --json", argv
  end
end
