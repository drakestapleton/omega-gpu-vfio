#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Build pure seeded-Omega (OM-2) multi-GiB persistent VFIO compute binary (ZERO C, ZERO gcc).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
OMC="${OMC:-$HOME/canon/omega-mv/seed/out/omc}"
PIN="28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072"

got=$(sha256sum "$OMC" | cut -d' ' -f1)
if [ "$got" != "$PIN" ]; then
	echo "build_vfio_compute.sh: FAIL omc sha256=$got expected=$PIN" >&2
	exit 2
fi

mkdir -p "$ROOT/bin"
"$OMC" < "$ROOT/src/vfio_compute.om" > "$ROOT/bin/omega-vfio-compute.tmp"
chmod 755 "$ROOT/bin/omega-vfio-compute.tmp"
mv -f "$ROOT/bin/omega-vfio-compute.tmp" "$ROOT/bin/omega-vfio-compute"
printf 'BUILT omega-vfio-compute (%s bytes) %s\n' \
	"$(stat -c %s "$ROOT/bin/omega-vfio-compute")" \
	"$(sha256sum "$ROOT/bin/omega-vfio-compute" | cut -d' ' -f1)"

"$OMC" < "$ROOT/src/omega_reflex_client.om" > "$ROOT/bin/omega-reflex-client.tmp"
chmod 755 "$ROOT/bin/omega-reflex-client.tmp"
mv -f "$ROOT/bin/omega-reflex-client.tmp" "$ROOT/bin/omega-reflex-client"
printf 'BUILT omega-reflex-client (%s bytes) %s\n' \
	"$(stat -c %s "$ROOT/bin/omega-reflex-client")" \
	"$(sha256sum "$ROOT/bin/omega-reflex-client" | cut -d' ' -f1)"

"$OMC" < "$ROOT/src/omega_vfio_launch.om" > "$ROOT/bin/omega-vfio-launch.tmp"
chmod 755 "$ROOT/bin/omega-vfio-launch.tmp"
mv -f "$ROOT/bin/omega-vfio-launch.tmp" "$ROOT/bin/omega-vfio-launch"
printf 'BUILT omega-vfio-launch (%s bytes) %s\n' \
	"$(stat -c %s "$ROOT/bin/omega-vfio-launch")" \
	"$(sha256sum "$ROOT/bin/omega-vfio-launch" | cut -d' ' -f1)"
