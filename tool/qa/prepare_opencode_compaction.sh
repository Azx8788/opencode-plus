#!/usr/bin/env bash
# Extract and patch only a new source directory; no runtime or user data is changed.
set -euo pipefail

if [[ $# -ne 1 || -z "$1" ]]; then
  echo "Usage: bash $0 NEW_SOURCE_DIRECTORY" >&2
  exit 2
fi

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
revision=ba546ec1598a70db2570e9c6258028d955ba8f58 # OpenCode v2.1.1
patch="$repo/docs/opencode-v2.1.1-exact-compaction.patch"
test -s "$patch"
mkdir -- "$1" # Fail if the destination already exists.
cd -- "$1"

curl -q --fail --silent --show-error --location --retry 3 \
  "https://codeload.github.com/anomalyco/opencode/tar.gz/$revision" -o upstream.tar.gz
tar -xzf upstream.tar.gz --strip-components=1
rm -- upstream.tar.gz
git apply --check -- "$patch"
git apply -- "$patch"
