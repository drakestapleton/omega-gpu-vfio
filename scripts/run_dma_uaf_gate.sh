#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Serialized physical DGX Spark GB10 gate for Lane 1 (negative controls + SIGKILL recovery)
# and Lane 2 (100-cycle omega-helix/omega-resir ABI & SM121 dispatch contract).
# Enforces spark-window exclusive lease, power < 80 W, XID_DELTA=0, and RCCA quarantine.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
OUT_DIR="${1:-$ROOT/evidence/VFIO-DMA-UAF-GATE-20261128}"
mkdir -p "$OUT_DIR"

GATE_BIN="$ROOT/bin/omega-vfio-dma-uaf-gate"
VICTIM_BIN="$ROOT/bin/omega-sigkill-victim"
CONTRACT_BIN="$ROOT/bin/omega-gb10-contract-100"
SASS_PATH="$ROOT/build/resir_silicon.sass"
BOARD="$HOME/handoffs/BOARD.md"
QUAR_NOTICE="$HOME/work/claude-fresh-4c9fe76/kmod/RCCA-QUARANTINE.txt"

read_dmesg() {
	if [ "$(id -u)" -eq 0 ]; then
		dmesg
	else
		sudo -n dmesg
	fi
}

check_power_under_80w() {
	tag="$1"
	line=$(nvidia-smi --query-gpu=temperature.gpu,power.draw,clocks.sm --format=csv,noheader,nounits)
	temp=$(echo "$line" | awk -F',' '{gsub(/ /,"",$1); print $1}')
	pwr=$(echo "$line" | awk -F',' '{gsub(/ /,"",$2); print $2}')
	sm=$(echo "$line" | awk -F',' '{gsub(/ /,"",$3); print $3}')
	pwr_mw=$(awk -v p="$pwr" 'BEGIN { printf "%d", p * 1000 }')
	printf '%s temp_c=%s power_w=%s power_mw=%s sm_mhz=%s\n' "$tag" "$temp" "$pwr" "$pwr_mw" "$sm"
	if [ "$pwr_mw" -ge 80000 ]; then
		echo "FAIL: $tag power_mw=$pwr_mw >= 80000 (80 W ceiling breached)" >&2
		exit 88
	fi
}

WID=""
cleanup() {
	rc=$?
	if [ -n "$WID" ]; then
		spark-window close "$WID" >/dev/null 2>&1 || true
		if [ -f "$BOARD" ]; then
			echo "$(date -u +%FT%H:%MZ) RELEASE $WID (omega-gpu-vfio) rc=$rc" >> "$BOARD"
		fi
	fi
	exit "$rc"
}
trap cleanup EXIT INT TERM

if [ -f "$BOARD" ]; then
	echo "$(date -u +%FT%H:%MZ) CLAIM omega-gpu-vfio to all: Lane1 DMA-UAF neg controls + SIGKILL + Lane2 100-cycle GB10 contract (~3 min, exclusive spark-window)" >> "$BOARD"
fi

WID=$(spark-window open omega-vfio-uaf-20261128 --lease 15 --gb10 exclusive --quiet exclusive --wait | tail -n 1)
printf 'SPARK_WINDOW_ID=%s\n' "$WID" | tee "$OUT_DIR/telemetry.txt"

if [ "$(lsmod | grep -c '^aien_gpu' || true)" -ne 0 ]; then
	echo "FAIL: aien_gpu kernel module loaded (violates RCCA-SPARK-DMA-UAF-20261126 quarantine)" >&2
	exit 89
fi
QUAR_STATUS="absent"
if [ -f "$QUAR_NOTICE" ]; then
	QUAR_STATUS="intact"
fi

DMESG_INIT=$(read_dmesg) || { echo "FAIL: cannot read kernel dmesg (sudo -n dmesg failed)" >&2; exit 87; }
DMESG0=$(printf '%s\n' "$DMESG_INIT" | wc -l)
if [ "$DMESG0" -le 0 ]; then
	echo "FAIL: kernel dmesg returned 0 lines" >&2
	exit 87
fi
XID0=$(printf '%s\n' "$DMESG_INIT" | grep -c "NVRM: Xid" || true)
HELIX_GIT=""
if [ -d "$HOME/git/omega-helix.git" ]; then
	HELIX_GIT="$HOME/git/omega-helix.git"
elif [ -d "$HOME/workspace/omega-helix/.git" ]; then
	HELIX_GIT="$HOME/workspace/omega-helix"
else
	echo "FAIL: omega-helix repo not found for cross-repo ABI verification" >&2
	exit 86
fi

HELIX_M16="$ROOT/build/helix_aien_m16.om"
HELIX_CTX="$ROOT/build/helix_context.om"
git -C "$HELIX_GIT" show main:native/gpu/aien_m16.om > "$HELIX_M16"
git -C "$HELIX_GIT" show main:native/gpu/context.om > "$HELIX_CTX"

{
	echo "=== OMEGA-HELIX /dev/aien-gpu WIRE ABI CONSTANTS ==="
	for tok in "/dev/aien-gpu" "2154840336" "3224387873" "3222815010" "3225960739" "3222815012" "8332" "144"; do
		grep -qF "$tok" "$HELIX_M16" || { echo "FAIL: missing $tok in omega-helix aien_m16.om" >&2; exit 86; }
		grep -qF "$tok" "$HELIX_CTX" || { echo "FAIL: missing $tok in omega-helix context.om" >&2; exit 86; }
		printf 'ABI_VERIFIED token=%s aien_m16=1 context=1\n' "$tok"
	done
	echo "=== OMEGA-RESIR resir_silicon.sass SHA256 ==="
	sha256sum "$SASS_PATH"
} > "$OUT_DIR/cross_repo_abi.txt"

HELIX_HEAD=$(git -C "$HELIX_GIT" rev-parse main 2>/dev/null || echo "unknown")
RESIR_HEAD=$(git -C "$HOME/git/omega-resir.git" rev-parse main 2>/dev/null || git -C "$HOME/workspace/omega-resir" rev-parse HEAD 2>/dev/null || echo "unknown")
MEM_PRE=$(grep -E '^(MemAvailable|Mapped):' /proc/meminfo | tr '\n' ' ')
PRE_TEL=$(check_power_under_80w "PRE")
printf 'AIEN_GPU_KO_LOADED=0 QUARANTINE_NOTICE=%s XID0=%s DMESG_BASE=%s\nHELIX_HEAD=%s RESIR_HEAD=%s\n%s\nMEM_PRE=%s\n' \
	"$QUAR_STATUS" "$XID0" "$DMESG0" "$HELIX_HEAD" "$RESIR_HEAD" "$PRE_TEL" "$MEM_PRE" | tee -a "$OUT_DIR/telemetry.txt"

# ==================== LANE 1: NEGATIVE CONTROLS ====================
L1_LOG="$OUT_DIR/lane1_neg_controls.log"
: > "$L1_LOG"
pass_neg=0
run_neg() {
	subcmd="$1"
	exp_rc="$2"
	set +e
	out=$("$GATE_BIN" "$subcmd" 2>&1)
	rc=$?
	set -e
	printf '[%s] rc=%s expected=%s\n%s\n' "$subcmd" "$rc" "$exp_rc" "$out" | tee -a "$L1_LOG"
	if [ "$rc" -ne "$exp_rc" ]; then
		echo "FAIL: negative control $subcmd returned rc=$rc expected=$exp_rc" >&2
		exit 1
	fi
	pass_neg=$((pass_neg + 1))
}

run_neg vfio-container-neg 31
run_neg omc-uaf-trap 103
run_neg nc-submit-unmap 21
run_neg nc-double-unmap 22
run_neg nc-stale-iova 23
run_neg nc-alias-rmr 24
run_neg nc-oob-desc 25
run_neg nc-page-bound 26
run_neg nc-gb10-oob-live 27
run_neg nc-gb10-doorbell-neg 28
run_neg nc-gb10-double-submit 29

# ==================== LANE 1: SIGKILL MID-DISPATCH + RECOVERY ====================
SK_LOG="$OUT_DIR/lane1_sigkill_recovery.log"
: > "$SK_LOG"
SIG_OUT="$ROOT/build/sigkill_victim.out"
rm -f "$SIG_OUT"
t_launch_ms=$(date +%s%3N)
"$VICTIM_BIN" > "$SIG_OUT" 2>&1 &
VPID=$!
waited=0
while [ "$waited" -lt 400 ]; do
	if [ -f "$SIG_OUT" ] && grep -q "VICTIM_IN_FLIGHT" "$SIG_OUT"; then
		break
	fi
	sleep 0.005
	waited=$((waited + 1))
done
if ! grep -q "VICTIM_IN_FLIGHT" "$SIG_OUT"; then
	kill -9 "$VPID" 2>/dev/null || true
	echo "FAIL: sigkill_victim did not reach VICTIM_IN_FLIGHT" >&2
	exit 1
fi
kill -9 "$VPID"
t_kill_ms=$(date +%s%3N)
set +e
wait "$VPID"
VRC=$?
set -e
kill_elapsed_ms=$((t_kill_ms - t_launch_ms))
printf 'SIGKILL_VICTIM pid=%s exit=%s kill_elapsed_ms=%s output=%s\n' "$VPID" "$VRC" "$kill_elapsed_ms" "$(tr '\n' ' ' < "$SIG_OUT")" | tee -a "$SK_LOG"
if [ "$VRC" -ne 137 ]; then
	echo "FAIL: sigkill_victim exit=$VRC expected=137" >&2
	exit 1
fi
if grep -q "VICTIM_ALREADY_FINISHED" "$SIG_OUT"; then
	echo "FAIL: sigkill_victim kernel finished before SIGKILL arrived" >&2
	exit 1
fi
if [ -d "/proc/$VPID" ]; then
	echo "FAIL: victim pid $VPID still exists after SIGKILL" >&2
	exit 1
fi
sleep 0.5
DMESG_MID=$(read_dmesg) || { echo "FAIL: cannot read kernel dmesg after SIGKILL" >&2; exit 87; }
XID_MID=$(printf '%s\n' "$DMESG_MID" | grep -c "NVRM: Xid" || true)
if [ "$XID_MID" -ne "$XID0" ]; then
	echo "FAIL: Xid increased during SIGKILL test ($XID0 -> $XID_MID)" >&2
	exit 1
fi
"$CONTRACT_BIN" "$SASS_PATH" 1 "$HELIX_M16" | tee -a "$SK_LOG"
pass_neg=$((pass_neg + 1))

# Also re-run immutable omega-iort-audit (with sudo -n for ACPI IORT access)
if [ -x "$ROOT/bin/omega-iort-audit" ]; then
	sudo -n "$ROOT/bin/omega-iort-audit" | tee -a "$L1_LOG"
	grep -q "VERDICT=NON_RELAXABLE_DIRECT_RMR_PRESENT" "$L1_LOG"
fi
printf 'LANE1_SUMMARY pass=%s total=12\n' "$pass_neg" | tee -a "$L1_LOG"

MID_TEL=$(check_power_under_80w "MID")
printf '%s\n' "$MID_TEL" | tee -a "$OUT_DIR/telemetry.txt"

# ==================== LANE 2: 100-CYCLE CONTRACT ====================
L2_LOG="$OUT_DIR/lane2_contract_100.log"
"$CONTRACT_BIN" "$SASS_PATH" 100 "$HELIX_M16" | tee "$L2_LOG"
grep -q "CROSS_REPO_ABI_CONTRACT=PASS" "$L2_LOG"
grep -q "CONTRACT_100 PASS cycles=100 passed=100 failed=0" "$L2_LOG"
grep -q "fd_delta=0" "$L2_LOG"

# ==================== POST-FLIGHT TELEMETRY & DMESG AUDIT ====================
POST_TEL=$(check_power_under_80w "POST")
DMESG_FINAL=$(read_dmesg) || { echo "FAIL: cannot read post-flight kernel dmesg" >&2; exit 87; }
DMESG1=$(printf '%s\n' "$DMESG_FINAL" | wc -l)
XID1=$(printf '%s\n' "$DMESG_FINAL" | grep -c "NVRM: Xid" || true)
XID_DELTA=$((XID1 - XID0))
MEM_POST=$(grep -E '^(MemAvailable|Mapped):' /proc/meminfo | tr '\n' ' ')
printf '%s\n' "$DMESG_FINAL" | tail -n +"$((DMESG0 + 1))" > "$OUT_DIR/dmesg_delta.txt"
FAULTS=$(grep -ciE "NVRM: Xid|NVRM: nvAssertOkFailed|NV_ERR_TIMEOUT|smmu.*fault|iommu.*fault|unable to handle kernel|soft lockup|bad rss-counter|oops" "$OUT_DIR/dmesg_delta.txt" || true)

printf '%s\nXID1=%s XID_DELTA=%s DMESG_END=%s DMESG_FAULTS=%s\nMEM_POST=%s\n' \
	"$POST_TEL" "$XID1" "$XID_DELTA" "$DMESG1" "$FAULTS" "$MEM_POST" | tee -a "$OUT_DIR/telemetry.txt"

if [ "$XID_DELTA" -ne 0 ] || [ "$FAULTS" -ne 0 ]; then
	echo "FAIL: XID_DELTA=$XID_DELTA FAULTS=$FAULTS" >&2
	exit 1
fi

echo "GATE_ALL_PASS XID_DELTA=0 FAULTS=0"
