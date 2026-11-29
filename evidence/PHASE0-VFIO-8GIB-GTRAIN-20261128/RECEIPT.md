# Phase 0 Live Spark GB10 Receipt — Zero-Driver 8 GiB VFIO `ollm-gb10-vfio gtrain`

- **Date:** 2026-11-28 / 2026-11-29 (CST)
- **Target Hardware:** NVIDIA DGX Spark (Grace AArch64 + Blackwell GB10 SM121, 48 SMs, 121.7 GiB unified RAM)
- **Parent Commit:** `ac5b8b2` (`omega-gpu-vfio` `main`: 64 GiB persistent VFIO + 5-level GMMU at `IOVA=0x0000001000000000`)
- **Evidence Scope Label:** `FULL_WORKLOAD_GPU_PASS` (`workload_kind: training`, `model: ollm-gb10-vfio`, `payload_bytes: 8589934592`, 50 live transformer training steps over Linux `vfio-pci`, zero `nvidia*` kernel modules loaded)
- **XID Telemetry:** `XID_DELTA=0` (`0` NVIDIA kernel modules loaded; zero GSP RPC errors across all `rx_rpc` completions, `res=0x00000000`)

## What Was Executed & Verified

1. **Pure-`OM-2` Static Binary Build (`scripts/build_ollm_vfio.py`):**
   - Synthesized pure-`OM-2` `ollm-gb10-vfio.om` (`1,261,617 B`) combining the `omega-gpu-vfio` 5-level GMMU userspace VFIO driver with the pure-`OM-2` `ollm` transformer engine and compiled it via pinned Spark `omc` (`~/canon/omega-mv/seed/out/omc`) into the static 2.0 MB AArch64 ELF `ollm-gb10-vfio` (`2,031,808 B`, `SHA-256 1fd386052393acf2c874b6f114be5183c8511153583fcf2fff3e574e09b498fb`, zero `gcc`, zero `.c`/`.h`, zero `libc`, zero CUDA).
2. **Live Zero-Driver 8 GiB GMMU + 50-Step GB10 Training (`vfio_gtrain_live.log`):**
   - `vfio_ok dfd=5 msix_9_ok=1 bar0=64MiB`
   - `dma_map_comp_ok iova=0x0000001000000000 bytes=8589934592 elapsed_ns=1901238886` (`8 GiB` single contiguous 64-bit IOVA mapping above the 32-bit SMMUv3 carveout)
   - `sec2_cot_ok cmd=0x00000014 err=0x00000000 polls=8`, `statq_linked polls=343`
   - `stage_c_facts_ok runlist=0 nchan=2048 compute=0x0000cec0 gpfifo=0x0000ca6f main_ctx=1409024`
   - `gmmu_5lvl_ok root_iova=0x0000001000000000 pd0s=16 bytes=8589934592 elapsed_ns=65971361`
   - **Live GB10 Training Loss Trajectory (`50` steps):**
     - Step 10: `178716`
     - Step 20: `175990`
     - Step 30: `159058`
     - Step 40: `149981`
     - Step 50: `163146`
   - **Independent Held-Out CPU Eval Verification:** `150501 -> 134381` (`-10.71%` held-out loss reduction verified on saved checkpoint after training).

## Honest Caveat & Isolated `L1340` Teardown Finding

- All 50 live GPU training steps, checkpoint writes, and GSP RPCs completed cleanly with `res=0x00000000` and `XID_DELTA=0`.
- Upon process exit, closing `/dev/vfio/20` while GSP-RM firmware was active still triggered the kernel `vfio_pci` teardown path (`close(/dev/vfio/20) -> pci_reset_bus()`), which reproduces the `L1340` MediaTek GB10 SoC hard reset.
- **Mitigation:** Keep the VFIO container open via a long-lived persistent daemon (`--hold` in `ac5b8b2`) rather than opening/closing `/dev/vfio/20` per short-lived training CLI invocation; do not run repeated open/close `vfio-pci` teardown cycles until clean GSP shutdown or persistent IPC dispatch is wired.

## Integrity Manifest

See `SHA256SUMS.txt` in this directory for exact SHA-256 digests of `vfio_gtrain_live.log`, `RECEIPT.md`, and `../../scripts/build_ollm_vfio.py`.
