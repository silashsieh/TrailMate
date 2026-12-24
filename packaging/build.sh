#!/usr/bin/env bash
# Build the bundled Python runtime + deps for TrailMate.app.
# Output: TrailMate/PythonResources/ (folder-referenced by Xcode).
#
# Idempotent — re-running rebuilds from scratch but reuses the PBS download
# in packaging/.cache/.
#
# Bump PBS_TAG / PY_VERSION when a newer python-build-standalone release ships
# (https://github.com/astral-sh/python-build-standalone/releases). Both pins
# below can be overridden via env vars without editing this file.
#
# Every library is pinned to an exact version and hash in requirements.txt, not
# only pymobiledevice3: the bundle that was tested is then the bundle that ships,
# and no new transitive dep can arrive unseen under a less friendly license (see
# THIRD-PARTY-LICENSES.md / LICENSING.md). To upgrade, edit requirements.in, run
# update-requirements.sh, and rebuild — step 7 regenerates the license manifest
# and warns if a new copyleft dependency entered the tree.

set -euo pipefail

PBS_TAG="${PBS_TAG:-20261215}"
PY_VERSION="${PY_VERSION:-3.15.3}"

ARCH_TAG="aarch64-apple-darwin"
PBS_ASSET="cpython-${PY_VERSION}+${PBS_TAG}-${ARCH_TAG}-install_only_stripped.tar.gz"
PBS_URL="https://github.com/astral-sh/python-build-standalone/releases/download/${PBS_TAG}/${PBS_ASSET}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/PythonResources"
CACHE="$ROOT/packaging/.cache"
REQUIREMENTS="$ROOT/packaging/requirements.txt"

mkdir -p "$CACHE"

# 1. Download PBS tarball (cached).
if [ ! -f "$CACHE/$PBS_ASSET" ]; then
    echo "→ Downloading $PBS_ASSET"
    curl -L --fail --progress-bar -o "$CACHE/$PBS_ASSET.partial" "$PBS_URL"
    mv "$CACHE/$PBS_ASSET.partial" "$CACHE/$PBS_ASSET"
else
    echo "→ Using cached $PBS_ASSET"
fi

# 2. Reset output dir and extract PBS. Clear contents in-place rather than
# rmdir-ing $OUT — Finder can recreate .DS_Store between rm's scan and final
# directory removal, breaking `rm -rf` under `set -e`.
mkdir -p "$OUT"
find "$OUT" -mindepth 1 -delete 2>/dev/null || \
    find "$OUT" -mindepth 1 -exec rm -rf {} + 2>/dev/null || true
echo "→ Extracting CPython $PY_VERSION"
tar -xzf "$CACHE/$PBS_ASSET" -C "$OUT"   # produces $OUT/python/

PY="$OUT/python/bin/python3"
[ -x "$PY" ] || { echo "✗ Expected interpreter at $PY"; exit 1; }

# 3. Install pmd3 and its locked dependencies into python-libs/.
# The bundled interpreter selects compatible arm64 wheels or builds from source.
echo "→ Installing $(grep -c '^[^ #].*==' "$REQUIREMENTS") locked packages"
"$PY" -m pip install \
    --target "$OUT/python-libs" \
    --no-compile \
    --upgrade \
    --quiet \
    --require-hashes \
    --requirement "$REQUIREMENTS"

# 4. Copy daemon + privileged wrapper scripts into the bundle root.
echo "→ Copying daemon scripts"
cp "$ROOT/PythonDaemon/tm_daemon.py" "$OUT/"
cp "$ROOT/PythonDaemon/tm_list_devices.py" "$OUT/"
cp "$ROOT/PythonDaemon/tm_tunnel.sh" "$OUT/"
chmod +x "$OUT/tm_tunnel.sh"
cp "$ROOT/PythonDaemon/tm_tunneld.sh" "$OUT/"
chmod +x "$OUT/tm_tunneld.sh"

# 5. Trim caches. Keep *.dist-info — some packages query their own metadata
# at runtime via importlib.metadata, and stripping it triggers obscure failures
# deep in the dependency tree.
echo "→ Trimming"
find "$OUT" -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null || true
find "$OUT" -name '*.pyc' -delete 2>/dev/null || true

# 6. Load the shipped entry points without opening a device connection.
echo "→ Verifying bundled interpreter"
(
    export PYTHONHOME="$OUT/python" PYTHONPATH="$OUT/python-libs" PYTHONNOUSERSITE=1
    export PYTHONDONTWRITEBYTECODE=1
    "$PY" - "$OUT" <<'PYTHON'
import runpy
import sys
from importlib.metadata import version
from pathlib import Path

from pymobiledevice3.remote.tunnel_service import start_tunnel

for script in ("tm_daemon.py", "tm_list_devices.py"):
    runpy.run_path(str(Path(sys.argv[1]) / script))
print(f"Python {sys.version.split()[0]}, pymobiledevice3 {version('pymobiledevice3')}: daemon and lister imports OK")
PYTHON
    "$PY" -m pymobiledevice3 remote tunneld --host 127.0.0.1 --port 49151 -p tcp --help >/dev/null
    "$PY" -m pymobiledevice3 lockdown start-tunnel --udid smoke-test --script-mode --help >/dev/null
)

# 7. Regenerate the third-party license inventory from the freshly-installed
# deps. Warns on stderr if a new GPL/LGPL/MPL package entered the tree — a
# copyleft dep can change the license of the distributed aggregate (LICENSING.md).
echo "→ Regenerating THIRD-PARTY-LICENSES.md"
"$PY" "$ROOT/packaging/gen-third-party-licenses.py" "$OUT"

echo
echo "✓ Bundle ready: $OUT"
du -sh "$OUT"
