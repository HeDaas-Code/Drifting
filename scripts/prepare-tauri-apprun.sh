#!/usr/bin/env bash
set -euo pipefail

# Tauri CLI 2.11.4 looks for this launcher in its tool cache and copies it
# into the AppImage. Check the payload before placing it there.
tools_dir="${XDG_CACHE_HOME:-$HOME/.cache}/tauri"
asset=AppRun-x86_64
sha256=f30140a43a0a59e46db21bdefdf749b9e9f2c6946e92afabbacf98b8ae73fb4f
url="https://github.com/tauri-apps/binary-releases/releases/download/apprun-old/$asset"
mkdir -p "$tools_dir"
staged=$(mktemp "$tools_dir/$asset.XXXXXXXX")
trap 'if [[ -e "$staged" ]]; then unlink "$staged"; fi' EXIT

for attempt in 1 2 3; do
  download="$url"
  if (( attempt > 1 )); then
    download+="?ci=${GITHUB_RUN_ID:-0}-${GITHUB_RUN_ATTEMPT:-0}-$attempt"
  fi
  if curl --fail --location --silent --show-error --connect-timeout 15 --max-time 60 \
      --output "$staged" "$download" &&
    printf '%s  %s\n' "$sha256" "$staged" | sha256sum --check --status; then
    chmod 0755 "$staged"
    mv -f -- "$staged" "$tools_dir/$asset"
    exit 0
  fi
  printf 'Could not verify Tauri %s on attempt %s\n' "$asset" "$attempt" >&2
done
exit 1
