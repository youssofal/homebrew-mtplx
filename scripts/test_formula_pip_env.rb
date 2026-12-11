#!/usr/bin/env ruby
# frozen_string_literal: true

require "minitest/autorun"
require "pathname"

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

  def test_formula_install_wrapper_and_test_block_cover_llguidance_and_homebrew_pip_vars
    source = File.read(File.expand_path("../Formula/mtplx.rb", __dir__))

    assert_includes source, 'LLGUIDANCE_REQUIREMENT = "llguidance>=1.8".freeze'
    assert_includes source, 'export PIP_INDEX_URL="$HOMEBREW_PIP_INDEX_URL"'
    assert_includes source, 'export PIP_EXTRA_INDEX_URL="$HOMEBREW_PIP_EXTRA_INDEX_URL"'
    assert_includes source, 'export PIP_TRUSTED_HOST="$HOMEBREW_PIP_TRUSTED_HOST"'
    assert_includes source, 'export PIP_CERT="$HOMEBREW_PIP_CERT"'
    assert_includes source, '"#{selected_wheel}" "#{LLGUIDANCE_REQUIREMENT}"'
    assert_includes source, "import fastapi, huggingface_hub, llguidance,"
    assert_includes source, "assert constrained.LLGUIDANCE_AVAILABLE"
  end
end
