class Mtplx < Formula
  SOURCE_URL = "https://github.com/youssofal/MTPLX/releases/download/v3.0.0/mtplx-3.0.0.tar.gz".freeze
  # The prebuilt wheels for this formula's Python, so an install never compiles: a source build needs
  # Xcode's newest SDK. macOS 15 and newer get the native executor plus the sparse-prefill kernels; macOS 14
  # gets the native executor. pip checks each download against the sha256 in its URL.
  WHEEL_URL_MACOS15 = "https://github.com/youssofal/MTPLX/releases/download/v3.0.0/mtplx-3.0.0-cp313-cp313-macosx_15_0_arm64.whl#sha256=c61ea830d33ab78142a5adb0439a83477767202c65e9d04b6708be8152348db3".freeze
  WHEEL_URL_MACOS14 = "https://github.com/youssofal/MTPLX/releases/download/v3.0.0/mtplx-3.0.0-cp313-cp313-macosx_14_0_arm64.whl#sha256=805789622f0d6c26587d08413932cd4270f277ce4ec0f1930b78cb4bb1e3bd61".freeze
  # Structured output (json_schema, json_object, strict tool calls) requires llguidance >= 1.8.
  # Installing it alongside the wheel guarantees `brew install` and `brew upgrade` never drop it,
  # even if an older wheel only declared it in [server]. Prebuilt arm64 abi3 wheels exist on PyPI.
  LLGUIDANCE_REQUIREMENT = "llguidance>=1.8".freeze
  PIP_ENV_MAPPINGS = [
    ["PIP_INDEX_URL", %w[HOMEBREW_PIP_INDEX_URL PIP_INDEX_URL]],
    ["PIP_EXTRA_INDEX_URL", %w[HOMEBREW_PIP_EXTRA_INDEX_URL PIP_EXTRA_INDEX_URL]],
    ["PIP_TRUSTED_HOST", %w[HOMEBREW_PIP_TRUSTED_HOST PIP_TRUSTED_HOST]],
    ["PIP_CERT", %w[HOMEBREW_PIP_CERT PIP_CERT]],
  ].freeze

  desc "Native Metal inference engine for local language models on Apple Silicon"
  homepage "https://github.com/youssofal/MTPLX"
  url SOURCE_URL
  sha256 "8a90a02c82da1dd6d86231a637a01feece5cf99df29f9727e139cbcf8b3d7ab0"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "python@3.13"

  # The Python this formula runs on. Homebrew's helper for this path, the bare
  # `formula_opt_bin`, only exists from Homebrew 6.0.3 (June 2026): every 5.x release and
  # 6.0.0 through 6.0.2 raise NoMethodError on it while `brew install` writes the launcher
  # (issue #486). This is the same stable opt path that helper builds, spelled out so the
  # formula loads on every Homebrew, without a formula object as the style cop asks.
  def python_bin
    HOMEBREW_PREFIX/"opt/python@3.13/bin"
  end

  def wheel_url
    if OS.mac? && MacOS.version >= :sequoia
      WHEEL_URL_MACOS15
    else
      WHEEL_URL_MACOS14
    end
  end

  # Resolve pip environment overrides for post_install (#494).
  # bin/brew strips plain PIP_* variables and disables pip.conf via
  # PIP_CONFIG_FILE=/dev/null, while forwarding HOMEBREW_* variables.
  # Passing index settings through ENV instead of CLI args keeps any
  # credentials out of Homebrew's logged command lines; pip redacts
  # passwords in its own output. When unset, stock PyPI stays untouched.
  def self.pip_env(env = ENV)
    resolved = {
      "PIP_NO_INPUT"     => "1",
      "PIP_PROGRESS_BAR" => "on",
    }
    PIP_ENV_MAPPINGS.each do |target, sources|
      value = sources.map { |name| env[name].to_s.strip }.find { |candidate| !candidate.empty? }
      resolved[target] = value if value
    end
    resolved
  end

  def self.pip_install_args(selected_wheel)
    ["-m", "pip", "install", "--progress-bar", "on", selected_wheel, LLGUIDANCE_REQUIREMENT]
  end

  def install
    doc.install "README.md" if File.exist?("README.md")
    prefix.install "LICENSE" if File.exist?("LICENSE")

    selected_wheel = wheel_url
    %w[mtplx mtplx-tune].each do |command|
      (bin/command).write <<~EOS
        #!/bin/bash
        set -euo pipefail

        VENV="${MTPLX_BREW_VENV:-#{var}/mtplx/venv-#{version}}"
        PYTHON="#{python_bin}/python3.13"

        if [ ! -x "$VENV/bin/#{command}" ]; then
          echo "MTPLX runtime is not installed. Bootstrapping with pip..."
          mkdir -p "$(dirname "$VENV")"
          if [ -z "${PIP_INDEX_URL:-}" ] && [ -n "${HOMEBREW_PIP_INDEX_URL:-}" ]; then
            export PIP_INDEX_URL="$HOMEBREW_PIP_INDEX_URL"
          fi
          if [ -z "${PIP_EXTRA_INDEX_URL:-}" ] && [ -n "${HOMEBREW_PIP_EXTRA_INDEX_URL:-}" ]; then
            export PIP_EXTRA_INDEX_URL="$HOMEBREW_PIP_EXTRA_INDEX_URL"
          fi
          if [ -z "${PIP_TRUSTED_HOST:-}" ] && [ -n "${HOMEBREW_PIP_TRUSTED_HOST:-}" ]; then
            export PIP_TRUSTED_HOST="$HOMEBREW_PIP_TRUSTED_HOST"
          fi
          if [ -z "${PIP_CERT:-}" ] && [ -n "${HOMEBREW_PIP_CERT:-}" ]; then
            export PIP_CERT="$HOMEBREW_PIP_CERT"
          fi
          "$PYTHON" -m venv "$VENV"
          "$VENV/bin/python" -m pip install --upgrade pip
          "$VENV/bin/python" -m pip install --progress-bar on "#{selected_wheel}" "#{LLGUIDANCE_REQUIREMENT}"
        fi

        exec "$VENV/bin/#{command}" "$@"
      EOS
    end
  end

  def post_install
    venv = var/"mtplx/venv-#{version}"
    python = python_bin/"python3.13"

    self.class.pip_env.each { |key, value| ENV[key] = value }
    rm_r venv if venv.exist?
    mkdir_p venv.dirname

    system python, "-m", "venv", venv
    system venv/"bin/python", "-m", "pip", "install", "--upgrade", "pip"
    system venv/"bin/python", *self.class.pip_install_args(wheel_url)
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/mtplx --version")
    assert_match "MTPLX", shell_output("#{bin}/mtplx help")
    assert_match "dry-run: no model will be loaded",
                 shell_output("#{bin}/mtplx-tune --model models/not-loaded-in-dry-run --dry-run --yes")
    system var/"mtplx/venv-#{version}/bin/python", "-c",
           "import fastapi, huggingface_hub, llguidance, mlx, mlx_lm, numpy, pydantic, rich, safetensors, uvicorn; " \
           "from mtplx import constrained; " \
           "assert constrained.LLGUIDANCE_AVAILABLE, constrained.LLGUIDANCE_UNAVAILABLE_REASON; " \
           "from mtplx.engine import runtime; assert runtime.available(), runtime.unavailable()"
  end
end
