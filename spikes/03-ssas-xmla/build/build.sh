#!/usr/bin/env bash
# Build the xmla extension from source against a DuckDB release tag.
# Usage: spikes/03-ssas-xmla/build/build.sh [duckdb tag, default v2.0.1]
# Output: bin/xmla.duckdb_extension (unsigned; load with `duckdb -unsigned`)
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TAG="${1:-v2.0.1}"
SRC="$REPO_ROOT/third_party/xmla-extention"

if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$REPO_ROOT/third_party"
  git clone --depth 1 https://github.com/hugr-lab/xmla-extention.git "$SRC"
fi
git -C "$SRC" submodule update --init --depth 1
# The extension pins a commit on the v2.0 branch. An extension loads only into the
# exact DuckDB version it was built against, so build against the release tag.
git -C "$SRC/duckdb" fetch --depth 1 origin tag "$TAG"
git -C "$SRC/duckdb" checkout -q "$TAG"

docker build -t xmla-build "$REPO_ROOT/spikes/03-ssas-xmla/build"
docker run --rm -u "$(id -u):$(id -g)" -v "$SRC:/src" \
  -e OVERRIDE_GIT_DESCRIBE="$TAG" -e CMAKE_BUILD_PARALLEL_LEVEL="$(nproc)" \
  xmla-build make release

mkdir -p "$REPO_ROOT/bin"
cp "$SRC/build/release/extension/xmla/xmla.duckdb_extension" "$REPO_ROOT/bin/xmla.duckdb_extension"
ls -l "$REPO_ROOT/bin/xmla.duckdb_extension"
