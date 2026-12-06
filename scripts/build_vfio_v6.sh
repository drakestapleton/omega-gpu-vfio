#!/bin/sh
# SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
# Build and offline-verify pure seeded-OM-2 vfio_compute_v6, vfio_v6_selftest, and gb10_vfio_guard.
# ZERO C, ZERO gcc, ZERO Python, ZERO live GPU touch.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
OMC="${OMC:-$HOME/canon/omega-mv/seed/out/omc}"
INSPECTOR="${INSPECTOR:-$HOME/.local/bin/omega-inspector}"
PIN="28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072"

got=$(sha256sum "$OMC" | cut -d' ' -f1)
if [ "$got" != "$PIN" ]; then
	echo "build_vfio_v6.sh: FAIL omc sha256=$got expected=$PIN" >&2
	exit 2
fi

mkdir -p "$ROOT/bin"

for src in src/vfio_compute_v6.om src/vfio_v6_selftest.om src/gb10_vfio_guard.om; do
	if [ -x "$INSPECTOR" ]; then
		"$INSPECTOR" scan "$ROOT/$src" --strict --json
	fi
done

build_one() {
	src="$1"
	out="$2"
	"$OMC" < "$ROOT/$src" > "$ROOT/$out.tmp"
	chmod 755 "$ROOT/$out.tmp"
	mv -f "$ROOT/$out.tmp" "$ROOT/$out"
	printf 'BUILT %s (%s bytes) %s\n' \
		"$out" \
		"$(stat -c %s "$ROOT/$out")" \
		"$(sha256sum "$ROOT/$out" | cut -d' ' -f1)"
}

build_one src/vfio_compute_v6.om bin/omega-vfio-compute-32g-v6
build_one src/vfio_v6_selftest.om bin/vfio-v6-selftest
build_one src/gb10_vfio_guard.om bin/gb10-vfio-guard

"$ROOT/bin/omega-vfio-compute-32g-v6" selftest
if [ -x "/home/drakestapleton/work/q36-vfio-1pflop/omega-vfio-compute-32g-v6" ] && [ -x "$HOME/.local/bin/gb10-vfio-guard" ]; then
	"$ROOT/bin/vfio-v6-selftest"
fi
