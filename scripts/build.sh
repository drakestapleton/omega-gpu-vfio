#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Build all pure seeded-Omega (.om) binaries in omega-gpu-vfio (ZERO C, ZERO gcc).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
OMC="${OMC:-$HOME/canon/omega-mv/seed/out/omc}"
PIN="28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072"

got=$(sha256sum "$OMC" | cut -d' ' -f1)
if [ "$got" != "$PIN" ]; then
	echo "build.sh: FAIL omc sha256=$got expected=$PIN" >&2
	exit 2
fi

mkdir -p "$ROOT/bin"
build_one() {
	src="$1"
	out="$2"
	"$OMC" < "$ROOT/src/$src" > "$ROOT/bin/$out.tmp"
	chmod 755 "$ROOT/bin/$out.tmp"
	mv -f "$ROOT/bin/$out.tmp" "$ROOT/bin/$out"
	printf 'BUILT %s (%s bytes) %s\n' "$out" "$(stat -c %s "$ROOT/bin/$out")" "$(sha256sum "$ROOT/bin/$out" | cut -d' ' -f1)"
}

build_one vfio_probe.om omega-vfio-probe
build_one bar0_ident.om omega-bar0-ident
build_one iort_audit.om omega-iort-audit
build_one iort_patch.om omega-iort-patch
build_one vfio_gsp_boot.om omega-vfio-gsp
