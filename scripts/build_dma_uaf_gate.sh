#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Build all pure seeded-Omega (.om) Lane 1 & Lane 2 gate binaries on Spark AArch64 (ZERO C, ZERO gcc).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
MV="${OMEGA_MV:-$HOME/omega-mv}"
RESIR="${OMEGA_RESIR:-$HOME/workspace/omega-resir}"
OMC="${OMC:-$MV/seed/out/omc}"
PIN="85b84c6de85083e4d9d2368015c1ddcab3d863aada922be0e63d774dddf23134"

got=$(sha256sum "$OMC" | cut -d' ' -f1)
if [ "$got" != "$PIN" ]; then
	echo "build_dma_uaf_gate.sh: FAIL omc sha256=$got expected=$PIN" >&2
	exit 2
fi

mkdir -p "$ROOT/bin" "$ROOT/build"

echo "=== Building omega-vfio-dma-uaf-gate ==="
{
	cat "$MV/si/directives/om2.om"
	cat "$MV/gpu/nvidia/native/nvrm/context.om"
	cat "$ROOT/src/vfio_dma_guard.om"
	cat "$ROOT/src/vfio_dma_uaf_gate.om"
} | "$OMC" > "$ROOT/bin/omega-vfio-dma-uaf-gate.tmp"
chmod 755 "$ROOT/bin/omega-vfio-dma-uaf-gate.tmp"
mv -f "$ROOT/bin/omega-vfio-dma-uaf-gate.tmp" "$ROOT/bin/omega-vfio-dma-uaf-gate"

echo "=== Building omega-sigkill-victim ==="
{
	cat "$MV/si/directives/om2.om"
	cat "$MV/gpu/nvidia/native/nvrm/context.om"
	cat "$MV/gpu/nvidia/native/blackwell/vector.om"
	cat "$MV/gpu/nvidia/native/blackwell/launch.om"
	cat "$MV/om/encoder/bw_enc_sm121.om"
	cat "$ROOT/src/sigkill_victim.om"
} | "$OMC" > "$ROOT/bin/omega-sigkill-victim.tmp"
chmod 755 "$ROOT/bin/omega-sigkill-victim.tmp"
mv -f "$ROOT/bin/omega-sigkill-victim.tmp" "$ROOT/bin/omega-sigkill-victim"

echo "=== Building omega-gb10-contract-100 ==="
{
	cat "$MV/si/directives/om2.om"
	cat "$MV/seed/ng/sha256.om"
	cat "$MV/gpu/nvidia/native/nvrm/context.om"
	cat "$MV/gpu/nvidia/native/blackwell/vector.om"
	cat "$MV/gpu/nvidia/native/blackwell/launch.om"
	cat "$ROOT/src/vfio_dma_guard.om"
	cat "$ROOT/src/gb10_contract_100.om"
} | "$OMC" > "$ROOT/bin/omega-gb10-contract-100.tmp"
chmod 755 "$ROOT/bin/omega-gb10-contract-100.tmp"
mv -f "$ROOT/bin/omega-gb10-contract-100.tmp" "$ROOT/bin/omega-gb10-contract-100"

echo "=== Emitting & Monk-verifying resir_silicon.sass from omega-resir ==="
{
	cat "$MV/si/directives/om2.om"
	cat "$MV/seed/ng/sha256.om"
	cat "$MV/om/encoder/bw_enc_sm121.om"
	cat "$RESIR/baremetal_spark/resir_silicon_sass_emit.om"
} | "$OMC" > "$ROOT/bin/resir-silicon-sass-emit.tmp"
chmod 755 "$ROOT/bin/resir-silicon-sass-emit.tmp"
mv -f "$ROOT/bin/resir-silicon-sass-emit.tmp" "$ROOT/bin/resir-silicon-sass-emit"

"$ROOT/bin/resir-silicon-sass-emit" "$ROOT/build/resir_silicon.sass" "$ROOT/build/resir_silicon.hxp1"
"$RESIR/bin/monk_check" "$ROOT/build/resir_silicon.sass" "$ROOT/build/resir_silicon.sass" "$ROOT/build/resir_silicon.hxp1" | tee "$ROOT/build/resir_silicon_monk.txt"
grep -q "MONK PASS .* hazards=0" "$ROOT/build/resir_silicon_monk.txt"

echo "=== Static ELF Audit (ldd + sha256) ==="
for b in omega-vfio-dma-uaf-gate omega-sigkill-victim omega-gb10-contract-100 resir-silicon-sass-emit; do
	ldd_out=$(ldd "$ROOT/bin/$b" 2>&1 || true)
	printf 'BIN=%s bytes=%s sha256=%s ldd="%s"\n' \
		"$b" "$(stat -c %s "$ROOT/bin/$b")" "$(sha256sum "$ROOT/bin/$b" | cut -d' ' -f1)" "$(echo "$ldd_out" | tr '\n' ' ')"
	echo "$ldd_out" | grep -q "not a dynamic executable"
done
