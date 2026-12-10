class Mtplx < Formula
  SOURCE_URL = "https://github.com/youssofal/MTPLX/releases/download/v3.0.0/mtplx-3.0.0.tar.gz".freeze
  # The prebuilt wheels for this formula's Python, so an install never compiles: a source build needs
  # Xcode's newest SDK. macOS 15 and newer get the native executor plus the sparse-prefill kernels; macOS 14
  # gets the native executor. pip checks each download against the sha256 in its URL.
  WHEEL_URL_MACOS15 = "https://github.com/youssofal/MTPLX/releases/download/v3.0.0/mtplx-3.0.0-cp313-cp313-macosx_15_0_arm64.whl#sha256=c61ea830d33ab78142a5adb0439a83477767202c65e9d04b6708be8152348db3".freeze
  WHEEL_URL_MACOS14 = "https://github.com/youssofal/MTPLX/releases/download/v3.0.0/mtplx-3.0.0-cp313-cp313-macosx_14_0_arm64.whl#sha256=805789622f0d6c26587d08413932cd4270f277ce4ec0f1930b78cb4bb1e3bd61".freeze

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
    (MacOS.version >= :sequoia) ? WHEEL_URL_MACOS15 : WHEEL_URL_MACOS14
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
          "$PYTHON" -m venv "$VENV"
          "$VENV/bin/python" -m pip install --upgrade pip
          "$VENV/bin/python" -m pip install --progress-bar on "#{selected_wheel}"
        fi

        exec "$VENV/bin/#{command}" "$@"
      EOS
    end
  end

  def post_install
    venv = var/"mtplx/venv-#{version}"
    python = python_bin/"python3.13"

    ENV["PIP_NO_INPUT"] = "1"
    ENV["PIP_PROGRESS_BAR"] = "on"
    rm_r venv if venv.exist?
    mkdir_p venv.dirname

    system python, "-m", "venv", venv
    system venv/"bin/python", "-m", "pip", "install", "--upgrade", "pip"
    system venv/"bin/python", "-m", "pip", "install", "--progress-bar", "on", wheel_url
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/mtplx --version")
    assert_match "MTPLX", shell_output("#{bin}/mtplx help")
    assert_match "dry-run: no model will be loaded",
                 shell_output("#{bin}/mtplx-tune --model models/not-loaded-in-dry-run --dry-run --yes")
    system var/"mtplx/venv-#{version}/bin/python", "-c",
           "import fastapi, huggingface_hub, mlx, mlx_lm, numpy, pydantic, rich, safetensors, uvicorn; " \
           "from mtplx.engine import runtime; assert runtime.available(), runtime.unavailable()"
  end
end
