#!/usr/bin/env bash
#---------------------------------------------------------------------------------------
#  Copyright 2026 Loophole AI. All rights reserved.
#  Licensed under the AGPL-3.0 License. See LICENSE.txt for more information.
#---------------------------------------------------------------------------------------
#
# bundle-cli.sh <x64|arm64>
#
# Fetches the released Loophole CLI binary from npm and copies it INTO THE PACKAGED
# APP so the installer ships it and the IDE can spawn the engine on first launch.
#
# RUN THIS AFTER the packaging step (build/<os>/package*.sh or ./build.sh on macOS)
# and BEFORE ./prepare_assets.sh. The packaging step (gulp vscode-<os>-<arch>-min-ci)
# only copies an explicit list of files out of the source tree, so anything dropped
# into vscode/resources/ beforehand never reaches the installer. The packaged app
# lives next to the checkout, not inside it:
#
#   Windows  VSCode-win32-<arch>/resources/loophole-cli.exe
#   Linux    VSCode-linux-<arch>/resources/loophole-cli
#   macOS    VSCode-darwin-<arch>/<name>.app/Contents/Resources/loophole-cli
#
# These are exactly the locations findBinary() in the IDE's loopholeCliChannel.ts
# resolves (<resourcesPath>/loophole-cli).
#
# OS comes from $RUNNER_OS (Windows | macOS | Linux), arch from the first argument.
# npm must already be on PATH (CI installs and pins it right before this runs).
# Set LOOPHOLE_CLI_VERSION to pin a specific release; it defaults to latest.
# Set LOOPHOLE_CLI_DEST_DIR to override the destination directory (local testing).
set -euo pipefail

arch="${1:?'usage: bundle-cli.sh <x64|arm64>'}"
case "$arch" in
  x64 | arm64) ;;
  *) echo "::error::unsupported arch '$arch', expected x64 or arm64"; exit 1 ;;
esac

case "${RUNNER_OS:-}" in
  Windows) os="windows"; platform="win32"; binary="loophole-cli.exe" ;;
  macOS) os="darwin"; platform="darwin"; binary="loophole-cli" ;;
  Linux) os="linux"; platform="linux"; binary="loophole-cli" ;;
  *) echo "::error::unsupported RUNNER_OS '${RUNNER_OS:-}'"; exit 1 ;;
esac

root="$(pwd)"
app_dir="${root}/VSCode-${platform}-${arch}"

if [[ -n "${LOOPHOLE_CLI_DEST_DIR:-}" ]]; then
  dest_dir="${LOOPHOLE_CLI_DEST_DIR}"
else
  if [[ ! -d "$app_dir" ]]; then
    echo "::error::$app_dir does not exist. bundle-cli.sh must run AFTER the packaging step, from the workspace root."
    exit 1
  fi
  if [[ "$os" == "darwin" ]]; then
    shopt -s nullglob
    apps=("$app_dir"/*.app)
    shopt -u nullglob
    if [[ "${#apps[@]}" -ne 1 ]]; then
      echo "::error::expected exactly one .app in $app_dir, found ${#apps[@]}"
      ls -la "$app_dir" || true
      exit 1
    fi
    dest_dir="${apps[0]}/Contents/Resources"
  else
    dest_dir="$app_dir/resources"
  fi
fi

version="${LOOPHOLE_CLI_VERSION:-latest}"
package="@loophole-ai/cli-${os}-${arch}@${version}"

workdir="${root}/.loophole-cli-fetch"
rm -rf "$workdir"
mkdir -p "$workdir"
trap 'rm -rf "$workdir"' EXIT

(
  cd "$workdir"
  npm pack "$package" --silent
  tarball=$(ls -1 ./*.tgz 2>/dev/null | head -n1 || true)
  if [[ -z "$tarball" ]]; then
    echo "::error::npm pack produced no tarball for $package"
    exit 1
  fi
  tar -xzf "$tarball"
  binary_path=$(find . -type f -name "$binary" | head -n1 || true)
  if [[ -z "$binary_path" ]]; then
    echo "::error::$binary not found inside the $package tarball"
    find . -type f | head -n 40
    exit 1
  fi
  mkdir -p "$dest_dir"
  cp -f "$binary_path" "$dest_dir/$binary"
)

if [[ "$os" != "windows" ]]; then
  chmod 755 "$dest_dir/$binary"
fi

# The IDE must never ship without its engine: without the CLI every chat,
# provider and autocomplete feature reports "not found". Fail here, in CI,
# rather than at the user's first launch.
if [[ ! -s "$dest_dir/$binary" ]]; then
  echo "::error::bundled CLI missing or empty at $dest_dir/$binary"
  exit 1
fi
size_mb=$(du -m "$dest_dir/$binary" | cut -f1)
echo "Bundled CLI: $dest_dir/$binary (${size_mb} MB, from $package)"
