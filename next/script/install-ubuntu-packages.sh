#!/usr/bin/env bash
# Install dependencies on Ubuntu x64 GitHub runners. If the runner's mirror
# fails, retry through Canonical's signed archive without editing its sources.
set -euo pipefail

apt_get=(sudo apt-get -o Acquire::Retries=3 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30)
packages=("$@")

install_packages() {
  "${apt_get[@]}" "$@" -o APT::Update::Error-Mode=any update &&
    "${apt_get[@]}" "$@" install --yes "${packages[@]}"
}

if install_packages; then
  exit 0
fi

echo '::warning::Ubuntu runner mirror failed. Retrying via archive.ubuntu.com.'
source_dir=$(mktemp -d)
trap 'rm -rf -- "$source_dir"' EXIT
chmod 755 "$source_dir"
cat > "$source_dir/ubuntu.sources" <<'APT_SOURCES'
Types: deb
URIs: https://archive.ubuntu.com/ubuntu
Suites: noble noble-updates noble-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
APT_SOURCES
install_packages -o "Dir::Etc::sourcelist=$source_dir/ubuntu.sources" -o Dir::Etc::sourceparts=-
