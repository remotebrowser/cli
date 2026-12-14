#!/usr/bin/env bash
#
# Install the Remote Browser CLI (remotebrowser) from the latest stable GitHub release.
#
#   curl -fsSL https://raw.githubusercontent.com/remotebrowser/cli/main/install.sh | bash
#
# Environment variables:
#   REMOTEBROWSER_INSTALL_DIR  where to put the binary (default: ~/.local/bin)
#   REMOTEBROWSER_VERSION      a version to install instead of the latest, such as 0.2.0
#   REMOTEBROWSER_SKIP_SKILL   set to 1 to not add the skill to Claude Code, Codex and the other tools

# Everything is inside main, so a partial download of this script runs nothing.
main() {
  set -euo pipefail

  local repo=remotebrowser/cli
  local install_dir=${REMOTEBROWSER_INSTALL_DIR:-$HOME/.local/bin}

  command -v curl >/dev/null || fatal "curl is required"
  command -v tar >/dev/null || fatal "tar is required"

  local os arch
  case "$(uname -s)" in
    Linux) os=linux ;;
    Darwin) os=macos ;;
    MINGW* | MSYS* | CYGWIN*) fatal "on Windows, download the zip file from https://github.com/$repo/releases/latest" ;;
    *) fatal "unsupported operating system: $(uname -s)" ;;
  esac

  case "$(uname -m)" in
    x86_64 | amd64) arch=x86_64 ;;
    aarch64 | arm64) arch=aarch64 ;;
    armv7* | armv8l) arch=armv7 ;;
    riscv64) arch=riscv64 ;;
    *) fatal "unsupported architecture: $(uname -m)" ;;
  esac

  # A shell running under Rosetta reports x86_64 on Apple silicon; prefer the native binary.
  if [[ $os == macos && $arch == x86_64 ]] && [[ $(sysctl -n sysctl.proc_translated 2>/dev/null) == 1 ]]; then
    arch=aarch64
  fi

  case "$os-$arch" in
    linux-x86_64 | linux-aarch64 | linux-armv7 | linux-riscv64 | macos-x86_64 | macos-aarch64) ;;
    *) fatal "unsupported platform: $os $arch" ;;
  esac

  # The Linux binary is linked with glibc, and sends its requests with the system libcurl.
  if [[ $os == linux ]]; then
    if compgen -G '/lib/ld-musl-*' >/dev/null; then
      fatal "Linux distributions based on musl, such as Alpine, are not supported"
    fi
    has_libcurl || fatal "libcurl is required; install it with the package manager of your distribution
  Debian, Ubuntu: sudo apt install libcurl4
  Fedora, RHEL:   sudo dnf install libcurl
  openSUSE:       sudo zypper install libcurl4
  Arch:           sudo pacman -S curl"
  fi

  local version=${REMOTEBROWSER_VERSION:-}
  version=${version#v}
  if [[ -z $version ]]; then
    # /releases/latest redirects to the newest release that is not a prerelease or a draft.
    local url
    url=$(curl -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/$repo/releases/latest") ||
      fatal "cannot find the latest release of $repo"
    version=${url##*/tag/v}
    [[ $version != "$url" && -n $version ]] || fatal "cannot find the latest release of $repo"
  fi

  local name=remotebrowser-$version-$os-$arch
  local base=https://github.com/$repo/releases/download/v$version

  # Not local: the EXIT trap runs after main returns.
  tmp=$(mktemp -d)
  trap 'rm -rf "${tmp:-}"' EXIT

  info "Downloading remotebrowser $version for $os $arch"
  curl -fsSL -o "$tmp/$name.tar.gz" "$base/$name.tar.gz" || fatal "cannot download $base/$name.tar.gz"
  curl -fsSL -o "$tmp/SHA256SUMS" "$base/SHA256SUMS" || fatal "cannot download $base/SHA256SUMS"

  local expected actual
  expected=$(awk -v f="$name.tar.gz" '$2 == f || $2 == "*" f { print $1 }' "$tmp/SHA256SUMS")
  [[ -n $expected ]] || fatal "$name.tar.gz is not listed in SHA256SUMS"
  if command -v sha256sum >/dev/null; then
    actual=$(sha256sum "$tmp/$name.tar.gz" | awk '{ print $1 }')
  elif command -v shasum >/dev/null; then
    actual=$(shasum -a 256 "$tmp/$name.tar.gz" | awk '{ print $1 }')
  elif command -v sha256 >/dev/null; then
    actual=$(sha256 -q "$tmp/$name.tar.gz")
  else
    fatal "sha256sum, shasum, or sha256 is required to verify the download"
  fi
  [[ $actual == "$expected" ]] || fatal "checksum mismatch for $name.tar.gz"

  tar -xzf "$tmp/$name.tar.gz" -C "$tmp"
  mkdir -p "$install_dir"
  install -m 755 "$tmp/$name/remotebrowser" "$install_dir/remotebrowser"
  info "Installed $install_dir/remotebrowser"

  case ":$PATH:" in
    *":$install_dir:"*) ;;
    *) info "Add $install_dir to your PATH to run remotebrowser" ;;
  esac

  if [[ ${REMOTEBROWSER_SKIP_SKILL:-} != 1 ]]; then
    install_skill
  fi
}

# Whether the dynamic loader can find libcurl, under one of the names that distributions use.
has_libcurl() {
  local ldconfig
  for ldconfig in ldconfig /sbin/ldconfig /usr/sbin/ldconfig; do
    if command -v "$ldconfig" >/dev/null; then
      "$ldconfig" -p 2>/dev/null | grep -qE 'libcurl(-gnutls)?\.so\.4 ' && return 0
      break
    fi
  done
  # Without ldconfig, look in the usual library directories.
  compgen -G '/usr/lib*/libcurl.so.4' >/dev/null || compgen -G '/usr/lib*/*/libcurl*.so.4' >/dev/null ||
    compgen -G '/lib*/*/libcurl*.so.4' >/dev/null
}

# The tools that load skills from a directory. Each line: name|the directory that shows the tool is
# installed|the directory of its skills|"shared" if the tool also reads ~/.agents/skills. To support
# another tool, add a line.
skill_targets() {
  local claude codex grok hermes config
  claude=$(absolute_or "${CLAUDE_CONFIG_DIR:-}" "$HOME/.claude")
  codex=$(absolute_or "${CODEX_HOME:-}" "$HOME/.codex")
  grok=$(absolute_or "${GROK_HOME:-}" "$HOME/.grok")
  hermes=$(absolute_or "${HERMES_HOME:-}" "$HOME/.hermes")
  config=$(absolute_or "${XDG_CONFIG_HOME:-}" "$HOME/.config")
  # ~/.gemini is also the directory of Gemini CLI, which does not read ~/.gemini/config/skills.
  cat <<EOF
Antigravity|$HOME/.gemini/antigravity|$HOME/.gemini/config/skills|
Antigravity|$HOME/.gemini/antigravity-ide|$HOME/.gemini/config/skills|
Antigravity|$HOME/.gemini/antigravity-cli|$HOME/.gemini/config/skills|
Antigravity|$HOME/.gemini/config|$HOME/.gemini/config/skills|
Claude Code|$claude|$claude/skills|
Cline|$HOME/.cline|$HOME/.cline/skills|
Codex|$codex|$codex/skills|shared
Grok Build|$grok|$grok/skills|
Hermes Agent|$hermes|$hermes/skills|
OpenCode|$config/opencode|$config/opencode/skills|shared
Pi|$HOME/.pi|$HOME/.pi/agent/skills|shared
EOF
}

# The value if it is an absolute path, else the default. The XDG spec says to ignore a relative path.
absolute_or() {
  if [[ $1 == /* ]]; then printf '%s' "$1"; else printf '%s' "$2"; fi
}

# Copies the skill into the skills directory of every tool that is installed. If the user already
# has the shared directory ~/.agents/skills, the tools that read it get one copy there instead. The
# script never creates ~/.agents. A failure here only warns, because remotebrowser itself is
# installed by now.
install_skill() {
  local url=${REMOTEBROWSER_SKILL_URL:-https://remotebrowser.ai/skills/remote-browser/SKILL.md}
  local name marker skills shared found="" seen="|" names=() dir message
  [[ -n ${HOME:-} ]] || return 0
  local agents=$HOME/.agents/skills

  # Each line of found: the message before the path|the skills directory.
  while IFS='|' read -r name marker skills shared; do
    if [[ ! -d $marker ]]; then
      continue
    elif [[ $shared == shared && -d $agents ]]; then
      names+=("$name")
    elif [[ $seen != *"|$skills|"* ]]; then
      found+="Added the skill for $name: |$skills"$'\n'
      seen+="$skills|"
    fi
  done < <(skill_targets)
  if [[ -d $agents ]]; then
    case ${#names[@]} in
      0) message="Added the skill to " ;;
      1) message="Found $(tilde "$agents"), so ${names[0]} shares one copy: " ;;
      *) message="Found $(tilde "$agents"), so $(join_names "${names[@]}") share one copy: " ;;
    esac
    found+="$message|$agents"$'\n'
  fi
  if [[ -z $found ]]; then
    info "To use the skill, install Claude Code, Codex or another tool, then run this script again."
    return 0
  fi

  info "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):"
  dir=$(mktemp -d) || return 0
  if ! curl -fsSL -o "$dir/SKILL.md" "$url"; then
    warn "Cannot download the skill from $url"
  elif [[ $(head -n 1 "$dir/SKILL.md") != "---" ]] || ! grep -q '^name: remote-browser' "$dir/SKILL.md"; then
    warn "$url did not send a valid skill"
  else
    while IFS='|' read -r message skills; do
      [[ -n $skills ]] || continue
      if mkdir -p "$skills/remote-browser" && cp "$dir/SKILL.md" "$skills/remote-browser/.SKILL.md.tmp" &&
        mv -f "$skills/remote-browser/.SKILL.md.tmp" "$skills/remote-browser/SKILL.md"; then
        info "$message$(tilde "$skills/remote-browser")"
      else
        warn "Cannot add the skill to $skills/remote-browser"
      fi
    done <<<"$found"
  fi
  rm -rf "$dir"
}

# Joins names as "A and B" or "A, B and C".
join_names() {
  local out=$1
  shift
  while (($# > 1)); do
    out+=", $1"
    shift
  done
  printf '%s and %s' "$out" "$1"
}

tilde() {
  case $1 in
    "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;;
    *) printf '%s' "$1" ;;
  esac
}

warn() {
  printf 'install.sh: warning: %s\n' "$*" >&2
}

info() {
  printf '%s\n' "$*"
}

fatal() {
  printf 'install.sh: %s\n' "$*" >&2
  exit 1
}

# tests/install_skill.sh sources this file to test install_skill alone.
if [[ -n ${BASH_SOURCE[0]:-} && ${BASH_SOURCE[0]} != "$0" ]]; then
  return 0
fi

main "$@"
