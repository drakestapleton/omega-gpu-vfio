# Doc Fix Verification Receipt: `README.md` Rung 2 & Rung 3 Alignment (2026-12-13)

- **Date:** `2026-12-13`
- **Scope:** Mind4D `/api/holonomy` triage live-doc fix (CPU-only documentation sync against already-committed receipts in `57ce5de` and `fc62773`).

## Rung 2A Source (`fc62773`)

- Commit `fc62773` (`src/vfio_gsp_boot.om`, `scripts/build.sh`): standalone pure-OM-2 Rung 2A boot program (`omega-vfio-gsp`); standalone live silicon run remains `NOT_RUN` pending its own receipt.

## Rung 2B Source (`57ce5de`)

- Commit `57ce5de` (`evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md`): `MICROKERNEL_SASS_PASS` (`XID_DELTA=0`, `NVIDIA_MODS=0`, `DMESG_FAULTS=0`) for Rung 2B M16 (`marker=0x16c0ffee`, `neg_ctrl=0`) and 10 kHz reflex (`ticks=256`, `p50_ns=3777..3805`, `misses_100us=0`).

## Rung 3 Source (`57ce5de`)

- Commit `57ce5de` (`evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md`): `FULL_WORKLOAD_GPU_PASS` (`workload_kind=gemm`, `gemm_shape=16x8x128`, `ctas=48`, `warps=384`, `payload_bytes=38654705664`, `XID_DELTA=0`, `NVIDIA_MODS=0`, `DMESG_FAULTS=0`) at `1,000.16 TFLOP/s` (`PID=56372`) and `989.65 TFLOP/s` (`PID=163673`, `payload_bytes=51539607552`).

## Verification

- `node ~/workspace/omega-harness/cli/dist/receipt-lint-cli.js check README.md`: `PASS` (`errors=0 warnings=0`).
- `shasum -a 256 -c evidence/VFIO-V6-SELF-HEALING-20261206/SHA256SUMS.txt`: `8/8 OK` (prior manifest intact).
- `shasum -a 256 -c evidence/README-RUNG2-RUNG3-SYNC-20261213/SHA256SUMS.txt`: `OK` from repo root.
