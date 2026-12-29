class Mtplx < Formula
  SOURCE_URL = "https://github.com/youssofal/MTPLX/releases/download/v3.2.0/mtplx-3.2.0.tar.gz".freeze
  # The prebuilt wheels for this formula's Python, so an install never compiles: a source build needs
  # Xcode's newest SDK. macOS 15 and newer get the native executor plus the sparse-prefill kernels; macOS 14
  # gets the native executor. pip checks each download against the sha256 in its URL.
  WHEEL_URL_MACOS15 = "https://github.com/youssofal/MTPLX/releases/download/v3.2.0/mtplx-3.2.0-cp313-cp313-macosx_15_0_arm64.whl#sha256=d21c81913d86cff6f74bba34ddfe48fa172e8cf10238688b3e116cc7d1a9e06e".freeze
  WHEEL_URL_MACOS14 = "https://github.com/youssofal/MTPLX/releases/download/v3.2.0/mtplx-3.2.0-cp313-cp313-macosx_14_0_arm64.whl#sha256=56f5c1abb1e3372665279a8f8a05c760463e538c45fed858382be2ad4d42986d".freeze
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
  # Homebrew builds its Python for the newest macOS: 3.13.18 needs a function of 26.3's libexpat, and
  # without it neither venv nor pip starts, with an error that names neither (issue #794).
  PYTHON_CHECK = ["-c", "import pyexpat"].freeze
  PYTHON_TOO_NEW = "Homebrew's Python 3.13 needs a newer macOS than this Mac has. Update macOS and run this " \
                   "again, or use the MTPLX app, which brings its own Python: https://mtplx.com".freeze

  desc "Native Metal inference engine for local language models on Apple Silicon"
  homepage "https://github.com/youssofal/MTPLX"
  url SOURCE_URL
  sha256 "3d4f70cfd5b656cb2e21eb19749736a81d603ec33f51912d0427ffee815d3dc1"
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

  def self.bootstrap_pip_env_shell
    lines = [
      "_mtplx_resolve_pip_var() {",
      '  local target="$1"',
      '  local brew_val="$2"',
      '  local plain_val="${!target:-}"',
      '  brew_val="${brew_val#"${brew_val%%[![:space:]]*}"}"',
      '  brew_val="${brew_val%"${brew_val##*[![:space:]]}"}"',
      '  plain_val="${plain_val#"${plain_val%%[![:space:]]*}"}"',
      '  plain_val="${plain_val%"${plain_val##*[![:space:]]}"}"',
      '  if [ -n "$brew_val" ]; then',
      '    export "$target=$brew_val"',
      '  elif [ -n "$plain_val" ]; then',
      '    export "$target=$plain_val"',
      "  else",
      '    unset "$target"',
      "  fi",
      "}",
    ]
    PIP_ENV_MAPPINGS.each do |target, sources|
      brew_var = sources.first
      lines << "_mtplx_resolve_pip_var #{target} \"${#{brew_var}:-}\""
    end
    lines.join("\n")
  end

  def self.launcher_script(command:, python_bin:, var_dir:, version:, selected_wheel:)
    indented_pip_env = bootstrap_pip_env_shell.lines.map { |line| "  #{line}" }.join
    <<~EOS
      #!/bin/bash
      set -euo pipefail

      VENV="${MTPLX_BREW_VENV:-#{var_dir}/mtplx/venv-#{version}}"
      PYTHON="#{python_bin}/python3.13"

      if [ ! -x "$VENV/bin/#{command}" ]; then
        "$PYTHON" #{PYTHON_CHECK.first} "#{PYTHON_CHECK.last}" 2>/dev/null || { echo "#{PYTHON_TOO_NEW}" >&2; exit 1; }
        echo "MTPLX runtime is not installed. Bootstrapping with pip..."
        mkdir -p "$(dirname "$VENV")"
      #{indented_pip_env}
        "$PYTHON" -m venv "$VENV"
        "$VENV/bin/python" -m pip install --upgrade pip
        "$VENV/bin/python" -m pip install --progress-bar on "#{selected_wheel}" "#{LLGUIDANCE_REQUIREMENT}"
      fi

      exec "$VENV/bin/#{command}" "$@"
    EOS
  end

  def install
    doc.install "README.md" if File.exist?("README.md")
    prefix.install "LICENSE" if File.exist?("LICENSE")

    selected_wheel = wheel_url
    %w[mtplx mtplx-tune].each do |command|
      (bin/command).write self.class.launcher_script(
        command:        command,
        python_bin:     python_bin,
        var_dir:        var,
        version:        version,
        selected_wheel: selected_wheel,
      )
    end
  end

  def post_install
    venv = var/"mtplx/venv-#{version}"
    python = python_bin/"python3.13"

    odie PYTHON_TOO_NEW unless quiet_system python, *PYTHON_CHECK
    self.class.pip_env.each { |key, value| ENV[key] = value }
    rm_r venv if venv.exist?
    mkdir_p venv.dirname

    system python, "-m", "venv", venv
    system venv/"bin/python", "-m", "pip", "install", "--upgrade", "pip"
    system venv/"bin/python", *self.class.pip_install_args(wheel_url)
    remove_old_environments(venv)
  end

  # Every version has an environment of its own, about 500 MB, and nothing removed the old ones (#817). They go when
  # an upgrade is through, as Homebrew's old versions do, and stay when Homebrew is told to keep those. One that a
  # server runs from stays until the next upgrade. A folder with a name the formula does not give is somebody's copy.
  def remove_old_environments(current)
    return if ENV["HOMEBREW_NO_INSTALL_CLEANUP"]

    current.dirname.children.each do |old|
      next if old == current || !old.basename.to_s.match?(/\Avenv-\d+(\.\d+)+\z/)
      next if self.class.in_use?(old)

      ohai "Removing the environment of an older version: #{old}"
      rm_r old
    end
  end

  # Whether a process has one of the environment's libraries loaded. The command line of a server does not say where
  # it runs from. lsof tells by what it prints: its exit status is 1 as soon as one of the files is not open.
  def self.in_use?(environment)
    libraries = environment.glob("lib/python*/site-packages/**/*.so").map(&:to_s)
    libraries.any? && !IO.popen(["/usr/sbin/lsof", "-t", *libraries], err: File::NULL, &:read).strip.empty?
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
