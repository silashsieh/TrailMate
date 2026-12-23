#!/usr/bin/env bash
# Lock every library of the bundled Python in requirements.txt, with hashes.
# Takes the newest versions that requirements.in allows. Needs uv
# (https://docs.astral.sh/uv/). Test on a real iPhone before you ship the result.

set -euo pipefail
cd "$(dirname "$0")/.."

PY_VERSION="$(sed -n 's/^PY_VERSION=.*:-\([0-9]*\.[0-9]*\).*/\1/p' packaging/build.sh)"

uv pip compile packaging/requirements.in \
    --output-file packaging/requirements.txt \
    --upgrade \
    --generate-hashes \
    --python-version "$PY_VERSION" \
    --python-platform aarch64-apple-darwin \
    --custom-compile-command "./packaging/update-requirements.sh" \
    --quiet
echo "✓ Locked $(grep -c '^[^ #].*==' packaging/requirements.txt) packages for Python $PY_VERSION"
