#!/usr/bin/env bash
# build-linux.sh - compile Kato for Linux with Nuitka, and package it. One script for Bob (a `command` build in
# recipe.vml) and for a terminal; it follows the Linux job in .github/workflows/release.yml step for step.
#
#   packaging/build-linux.sh [VERSION]        (VERSION: read from kato.py when not given)
#
# Results, in dist/:  kato-linux-x86_64.tar.gz  install.sh  kato-amd64.deb  Kato-x86_64.AppImage
# The build tools live in a venv of their own (~/.cache/kato-build/venv, or $KATO_BUILD_VENV), made the first time,
# so the venv you run Kato from is left alone. The first Nuitka build is slow; later ones reuse its cache.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-$(sed -n 's/^VERSION = "\(.*\)"/\1/p' kato.py | head -1)}"
[ -n "$VERSION" ] || { echo "FAILED: can't read the version from kato.py" >&2; exit 1; }
command -v patchelf >/dev/null || { echo "FAILED: patchelf is needed (sudo apt install patchelf)" >&2; exit 1; }

VENV="${KATO_BUILD_VENV:-$HOME/.cache/kato-build/venv}"
if [ ! -x "$VENV/bin/python" ]; then
    echo "==> Making the build venv ($VENV)"
    python3 -m venv "$VENV"
fi
PY="$VENV/bin/python"

echo "==> Kato $VERSION for Linux: the build tools"
"$PY" -m pip install -q --upgrade pip
"$PY" -m pip install -q -r requirements.txt nuitka ordered-set zstandard

echo "==> Compiling with Nuitka"
rm -rf build/kato.dist kato
"$PY" -m nuitka --standalone --assume-yes-for-downloads --enable-plugin=pyside6 \
    --include-module=pynput.keyboard._xorg --include-module=pynput.mouse._xorg \
    --include-module=kato_uinput --include-module=kato_capture \
    --include-package=Xlib --output-dir=build kato.py

echo "==> Packaging"
mv build/kato.dist kato
"$PY" packaging/make_icon.py kato/kato.png
cp packaging/THIRD-PARTY-NOTICES.txt kato/
# The Wayland capture helper is run by the system Python, so it ships as a plain script next to the program.
cp kato_capture_helper.py kato/
cp packaging/kato-input.service kato/
python3 -m py_compile kato_capture_helper.py
mkdir -p dist
rm -f dist/kato-linux-x86_64.tar.gz dist/install.sh dist/kato-amd64.deb dist/Kato-x86_64.AppImage \
      dist/kato_*_amd64.deb dist/Kato-KVM-*-x86_64.AppImage
tar czf dist/kato-linux-x86_64.tar.gz kato
cp packaging/install.sh dist/install.sh
# Linux packages: .deb (Debian/Ubuntu/Mint) + no-FUSE AppImage (all other distros)
chmod +x packaging/linux-package.sh
packaging/linux-package.sh --bundle kato --name kato --app "Kato KVM" \
    --version "$VERSION" --exe kato.bin --icon kato/kato.png \
    --desc "One keyboard and mouse for all your computers. Windows and Linux." \
    --depends "libc6, libgl1, libegl1, libxcb-cursor0, libxkbcommon-x11-0" --out dist
mv dist/kato_*_amd64.deb dist/kato-amd64.deb
mv dist/Kato-KVM-*-x86_64.AppImage dist/Kato-x86_64.AppImage
rm -rf kato

echo "==> Kato $VERSION for Linux is in dist/:"
ls -lh dist | awk 'NR>1 {print "    " $5 "  " $9}'
