#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "pathname"
require "tmpdir"

# Minimal Homebrew Formula stub so Formula/mtplx.rb can be loaded and unit-tested
# with stock system Ruby (no Homebrew runtime or network required).
class Formula
  class << self
    def desc(_value = nil); end
    def homepage(_value = nil); end
    def url(_value = nil); end
    def sha256(_value = nil); end
    def license(_value = nil); end
    def depends_on(*_args, **_kwargs); end
    def test(&block)
      @test_block = block
    end
    attr_reader :test_block
  end
end

require_relative "../Formula/mtplx"

class MtplxFormulaPipTest < Minitest::Test
  def test_stock_pypi_default_untouched_when_no_pip_env_set
    env = Mtplx.pip_env({})

    assert_equal "1", env["PIP_NO_INPUT"]
    assert_equal "on", env["PIP_PROGRESS_BAR"]
    refute env.key?("PIP_INDEX_URL"), "stock PyPI default must stay untouched"
    refute env.key?("PIP_EXTRA_INDEX_URL")
    refute env.key?("PIP_TRUSTED_HOST")
    refute env.key?("PIP_CERT")
  end

  def test_blank_values_leave_stock_pypi_untouched
    env = Mtplx.pip_env(
      "HOMEBREW_PIP_INDEX_URL"       => "   ",
      "PIP_INDEX_URL"                => "",
      "HOMEBREW_PIP_EXTRA_INDEX_URL" => " ",
      "PIP_TRUSTED_HOST"             => "",
      "HOMEBREW_PIP_CERT"            => "\t",
    )

    refute env.key?("PIP_INDEX_URL")
    refute env.key?("PIP_EXTRA_INDEX_URL")
    refute env.key?("PIP_TRUSTED_HOST")
    refute env.key?("PIP_CERT")
  end

  def test_homebrew_pip_index_url_sets_pip_index_url
    env = Mtplx.pip_env(
      "HOMEBREW_PIP_INDEX_URL" => " https://mirror.corp.example/simple ",
    )

    assert_equal "https://mirror.corp.example/simple", env["PIP_INDEX_URL"]
  end

  def test_plain_pip_env_vars_honored_when_homebrew_vars_unset
    env = Mtplx.pip_env(
      "PIP_INDEX_URL"       => "https://private.example/simple",
      "PIP_EXTRA_INDEX_URL" => "https://extra.example/simple",
      "PIP_TRUSTED_HOST"    => "private.example extra.example",
      "PIP_CERT"            => "/etc/ssl/corp-ca.pem",
    )

    assert_equal "https://private.example/simple", env["PIP_INDEX_URL"]
    assert_equal "https://extra.example/simple", env["PIP_EXTRA_INDEX_URL"]
    assert_equal "private.example extra.example", env["PIP_TRUSTED_HOST"]
    assert_equal "/etc/ssl/corp-ca.pem", env["PIP_CERT"]
  end

  def test_homebrew_pip_vars_take_precedence_over_plain_pip_vars
    env = Mtplx.pip_env(
      "HOMEBREW_PIP_INDEX_URL"       => "https://brew-mirror.example/simple",
      "PIP_INDEX_URL"                => "https://plain.example/simple",
      "HOMEBREW_PIP_EXTRA_INDEX_URL" => "https://brew-extra.example/simple",
      "PIP_EXTRA_INDEX_URL"          => "https://plain-extra.example/simple",
      "HOMEBREW_PIP_TRUSTED_HOST"    => "brew-mirror.example",
      "PIP_TRUSTED_HOST"             => "plain.example",
      "HOMEBREW_PIP_CERT"            => "/etc/ssl/brew-ca.pem",
      "PIP_CERT"                     => "/etc/ssl/plain-ca.pem",
    )

    assert_equal "https://brew-mirror.example/simple", env["PIP_INDEX_URL"]
    assert_equal "https://brew-extra.example/simple", env["PIP_EXTRA_INDEX_URL"]
    assert_equal "brew-mirror.example", env["PIP_TRUSTED_HOST"]
    assert_equal "/etc/ssl/brew-ca.pem", env["PIP_CERT"]
  end

  def test_pip_install_args_installs_wheel_and_llguidance_without_leaking_index_url
    args = Mtplx.pip_install_args(Mtplx::WHEEL_URL_MACOS15)

    assert_equal(
      ["-m", "pip", "install", "--progress-bar", "on", Mtplx::WHEEL_URL_MACOS15, "llguidance>=1.8"],
      args,
    )
    refute args.any? { |arg| arg.include?("--index-url") || arg.include?("--extra-index-url") }
  end

  def run_bootstrap_pip_env(env)
    script = <<~SH
      set -euo pipefail
      #{Mtplx.bootstrap_pip_env_shell}
      /usr/bin/ruby -rjson -e 'puts JSON.generate(%w[PIP_INDEX_URL PIP_EXTRA_INDEX_URL PIP_TRUSTED_HOST PIP_CERT].each_with_object({}) { |k, h| h[k] = ENV[k] if ENV.key?(k) })'
    SH
    clean_env = {
      "PATH"                         => ENV["PATH"],
      "HOMEBREW_PIP_INDEX_URL"       => nil,
      "PIP_INDEX_URL"                => nil,
      "HOMEBREW_PIP_EXTRA_INDEX_URL" => nil,
      "PIP_EXTRA_INDEX_URL"          => nil,
      "HOMEBREW_PIP_TRUSTED_HOST"    => nil,
      "PIP_TRUSTED_HOST"             => nil,
      "HOMEBREW_PIP_CERT"            => nil,
      "PIP_CERT"                     => nil,
    }.merge(env)
    stdout, stderr, status = Open3.capture3(clean_env, "/bin/bash", "-c", script)
    assert status.success?, "bootstrap pip env shell failed: #{stderr}"
    JSON.parse(stdout)
  end

  def test_bootstrap_wrapper_matches_post_install_precedence_for_all_pip_vars
    cases = [
      {},
      {
        "HOMEBREW_PIP_INDEX_URL"       => "https://brew-mirror.example/simple",
        "PIP_INDEX_URL"                => "https://plain.example/simple",
        "HOMEBREW_PIP_EXTRA_INDEX_URL" => "https://brew-extra.example/simple",
        "PIP_EXTRA_INDEX_URL"          => "https://plain-extra.example/simple",
        "HOMEBREW_PIP_TRUSTED_HOST"    => "brew-mirror.example",
        "PIP_TRUSTED_HOST"             => "plain.example",
        "HOMEBREW_PIP_CERT"            => "/etc/ssl/brew-ca.pem",
        "PIP_CERT"                     => "/etc/ssl/plain-ca.pem",
      },
      {
        "HOMEBREW_PIP_INDEX_URL"       => "   ",
        "PIP_INDEX_URL"                => " https://plain.example/simple ",
        "HOMEBREW_PIP_EXTRA_INDEX_URL" => "",
        "PIP_EXTRA_INDEX_URL"          => "https://plain-extra.example/simple",
        "HOMEBREW_PIP_TRUSTED_HOST"    => "\t",
        "PIP_TRUSTED_HOST"             => "   ",
        "HOMEBREW_PIP_CERT"            => " /etc/ssl/brew-ca.pem ",
        "PIP_CERT"                     => "/etc/ssl/plain-ca.pem",
      },
    ]

    pip_keys = %w[PIP_INDEX_URL PIP_EXTRA_INDEX_URL PIP_TRUSTED_HOST PIP_CERT]
    cases.each do |input_env|
      expected = Mtplx.pip_env(input_env).select { |k, _| pip_keys.include?(k) }
      actual = run_bootstrap_pip_env(input_env)
      assert_equal expected, actual, "mismatch between post_install and bootstrap for #{input_env.inspect}"
    end
  end

  def test_launcher_script_is_valid_bash_and_covers_llguidance_and_homebrew_pip_vars
    script = Mtplx.launcher_script(
      command:        "mtplx",
      python_bin:     "/opt/homebrew/opt/python@3.13/bin",
      var_dir:        "/opt/homebrew/var",
      version:        "3.0.0",
      selected_wheel: Mtplx::WHEEL_URL_MACOS15,
    )
    _out, err, status = Open3.capture3("/bin/bash", "-n", stdin_data: script)
    assert status.success?, "generated launcher script has bash syntax error: #{err}"

    assert_includes script, "_mtplx_resolve_pip_var PIP_INDEX_URL"
    assert_includes script, "_mtplx_resolve_pip_var PIP_EXTRA_INDEX_URL"
    assert_includes script, "_mtplx_resolve_pip_var PIP_TRUSTED_HOST"
    assert_includes script, "_mtplx_resolve_pip_var PIP_CERT"
    assert_includes script, Mtplx::WHEEL_URL_MACOS15
    assert_includes script, Mtplx::LLGUIDANCE_REQUIREMENT

    source = File.read(File.expand_path("../Formula/mtplx.rb", __dir__))
    assert_includes source, 'LLGUIDANCE_REQUIREMENT = "llguidance>=1.8".freeze'
    assert_includes source, "import fastapi, huggingface_hub, llguidance,"
    assert_includes source, "assert constrained.LLGUIDANCE_AVAILABLE"
  end

  # Homebrew's Python 3.13.18 cannot load pyexpat before macOS 26.3, and pip needs it (issue #794).
  def test_launcher_says_when_homebrews_python_needs_a_newer_macos
    Dir.mktmpdir do |dir|
      File.write("#{dir}/python3.13", "#!/bin/bash\nexit 1\n")
      File.chmod(0755, "#{dir}/python3.13")
      script = Mtplx.launcher_script(command: "mtplx", python_bin: dir, var_dir: dir, version: "3.2.0",
                                     selected_wheel: Mtplx::WHEEL_URL_MACOS15)
      out, err, status = Open3.capture3({ "MTPLX_BREW_VENV" => nil }, "/bin/bash", "-c", script)

      refute status.success?
      assert_empty out
      assert_includes err, "needs a newer macOS"
      assert_equal ["python3.13"], Dir.children(dir)
    end
  end

  # The folders of the report (#817) and one that somebody copied.
  REPORTED = %w[venv-2.11.3 venv-2.12.3 venv-2.13.3 venv-3.1.0 venv-3.2.0 venv-2.11.3.before-my-change].freeze

  # What is left of the reported folders when the upgrade to 3.2.0 is through, while something runs from `used`.
  def left_after_an_upgrade(used: nil, env: {})
    Dir.mktmpdir do |dir|
      root = Pathname(dir).realpath
      library = "lib/python3.13/site-packages/mlx/core.cpython-313-darwin.so"
      REPORTED.each do |name|
        (root/name/library).dirname.mkpath
        (root/name/library).write(name)
      end
      formula = Mtplx.new
      formula.define_singleton_method(:ohai) { |_text| nil }
      formula.define_singleton_method(:rm_r) { |folder| FileUtils.rm_r(folder) }
      ENV.update(env)
      opened = File::NULL
      opened = root/used/library if used
      File.open(opened) { formula.remove_old_environments(root/"venv-3.2.0") }
      root.children.map { |folder| folder.basename.to_s }.sort
    ensure
      env.each_key { |name| ENV.delete(name) }
    end
  end

  def test_an_upgrade_removes_the_environments_of_older_versions
    assert_equal %w[venv-2.11.3.before-my-change venv-3.2.0], left_after_an_upgrade
  end

  def test_an_environment_that_something_runs_from_stays
    assert_equal %w[venv-2.11.3.before-my-change venv-3.1.0 venv-3.2.0], left_after_an_upgrade(used: "venv-3.1.0")
  end

  def test_everything_stays_when_homebrew_keeps_old_versions
    assert_equal REPORTED.sort, left_after_an_upgrade(env: { "HOMEBREW_NO_INSTALL_CLEANUP" => "1" })
  end
end
