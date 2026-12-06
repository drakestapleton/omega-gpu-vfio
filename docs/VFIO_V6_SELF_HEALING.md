# Pure Seeded-`OM-2` Self-Healing `omega-vfio-compute-32g-v6` & `gb10-vfio-guard`

Zero C, zero `gcc`, zero Python, zero `nvidia.ko`, zero custom `.ko`. Compiled exclusively by pinned `omc` (`sha256: 28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072`) and verified `CLEAN` under `omega-inspector scan --strict`.

## 1. Forensic Root Cause of `v5` Channel 0 Wedging (`TV_RC=2`)

Forensic inspection of live `omega-vfio-compute-32g-v5` (`/tmp/omega_vfio_holder.log`, live `/tmp/omega_vfio_kern.shm`, live Channel 0 `USERD`, and NVIDIA 580.173.02 `kernel_graphics_context.c` / `clca6f.h`) proved **six compounding root causes**:

1. **Silent `step_stagec_channel2` Failure (`NV_ERR_OBJECT_NOT_FOUND = 0x57`) + Split `GPPut` Counter Corruption (Primary Trigger):**
   - `v5`'s `step_stagec_promote2` omitted per-TSG `NV2080_CTRL_GPU_PROMOTE_CTX_BUFFER_ID_PRIV_ACCESS_MAP (10)` VA promotion (tracked per `KernelGraphicsContextUnicast` in 580.173.02 `kernel_graphics_context.c:1925-1953`) and wrongly re-passed `bInitialize=1` on global buffers `8,9`.
   - Consequently `rm_alloc4_call 10` (`0xcec0`) failed with `res=0x00000057` (`step=52 rc=87`). `v5` silently aliased `cinfo2[0] = cinfo[21]` (Channel 0 GPFIFO/USERD) while maintaining two divergent counters: `g_comp[5]` (`KRN_OP_RAW_PB`, used by `qwen4-35b` & `test-vec-vfio`) and `g_comp[7]` (`KRN_OP_PERSIST_RUN`, used by `su3` & R&D clients).
   - Interleaving `KRN_OP_PERSIST_RUN` after `KRN_OP_RAW_PB` rewound `USERD.GPPut` (`+0x8c`) backward across hundreds of stale `qwen4-35b` GPFIFO entries, forcing Channel 0 to replay stale pushbuffers (confirmed live on silicon: `4.80 s` replay when intact, `>5.0 s` `st=71` timeout / `post_tv=2` wedge when overwritten or heavier!).
2. **VRAM Overlap at `SLICE_UNCACHED = 0x780000000` (`30 GiB`):** `qwen4-35b-vfio` and `su3_gb10_1pflop_engine` both wrote into `pva + 0x780000000`, so `su3` overwrote stale `qwen4` pushbuffer VAs (`0x1788d20000..0x178a120000`) right before Bug #1 replayed them.
3. **Blackwell `0xca6f` Has No Hardware `USERD.GPGet` (`+0x88` Always `0`) + Missing Backpressure & Pre-Flight `OFF_FAULT` Gate:** Verified in `clca6f.h` and live GB10 `USERD` (`GPGet=0, GPPut=128`). Fire-and-forget `KRN_OP_RAW_PB` (`mark_va=0`) had zero ring backpressure or `OFF_FAULT` gate.
4. **Unsynchronized `/tmp/omega_vfio_kern.shm` IPC:** Concurrent clients raced `ksh[8]` and overwrote `ksh[24..128]` with zero `flock` serialization.
5. **Missing Uncached-Window Validation:** `krn_raw_pb_valid` allowed `pb_va`/`mark_va` inside the L2-cached GMMU window `[128 MiB, 30 GiB)` (and `context_vfio.om` uncached bump overflowed `128 MiB` after `4.43 MiB`).
6. **`umask 022` Root-Only SHM Permissions:** Launching under `sudo` created `/dev/shm/omega_vfio_vram.bin` and `/tmp/omega_vfio_{kern,reflex}.shm` as `0644`, causing non-root `test-vec-vfio rc=1`.

## 2. Five Permanent Fixes in `vfio_compute_v6.om`

1. **8-Channel Isolated `0xcec0` TSG Pool + Automatic Zero-Reboot Failover (`ch[0..7]`):**
   - Fixes `step_stagec_promote_ch` per 580.173.02: `idx=0` initializes + maps `MAIN(0)`, `PATCH(2)`, `PRIV_ACCESS_MAP(10)`, `UNRESTRICTED_PRIV_ACCESS_MAP(11)`, `gcb[5..6]`; `idx=1..7` initialize per-TSG `MAIN(0)`/`PATCH(2)` and promote VA-only (`bInitialize=0`) for `PRIV_ACCESS_MAP(10)` and `gcb[0..6]`.
   - Expands bottom GPU-uncached GMMU window from `128 MiB` (`gm < 64`) to **`256 MiB` (`gm < 128`, bumped from `192 MiB` after live `192 MiB` silicon proof caught legacy `base_off=64 MiB` `test-vec-vfio` at `192.3 MiB` cleanly via `ERR_CACHED_WIN=23` with zero wedge)**, covering GMMU tables (`96.4 MiB`), all 8 channels (`~15 MiB`), `cinfo` control buffers, and `118+ MiB` of uncached `context_vfio.om` / legacy `q36_serve_vfio` headroom (`63+ MiB` above `192.3 MiB`) while keeping `[256 MiB, 30 GiB)` L2-cached and `[30 GiB, 48 GiB)` GPU-uncached.
   - **Hard Invariant #1 (Unified `ch_put[ch]`):** Every physical channel owns ONE monotonic `ch_put[ch]` and `ch_ack[ch]`; split-counter `GPPut` rewind is structurally impossible even under single-channel fallback.
   - On timeout (`st=71`) or fresh `OFF_FAULT != 0` (with sticky-fault dedup in `ch_pool[5]`), the holder quarantines the wedged TSG (`CH_ST_QUAR=2`) and atomically fails over `active_raw_ch` (`role=0`) or `active_rd_ch` (`role=1`) to the next clean healthy channel (`0 -> 2 -> 3 -> ... -> 7 -> 1 -> ERR_NO_CHANNEL=73`).
2. **Blackwell Semaphore-Backed GPFIFO Backpressure + Pre-Flight `OFF_FAULT` Gate:**
   - Tracks `in_flight = ch_put[ch] - ch_ack[ch]`. At `in_flight >= 512`, injects a per-channel WFI semaphore drain fence (`ch_fifo[ch]+16384/+24576`), updating `ch_ack[ch] = ch_put[ch]` (or triggering automatic failover if wedged!). At `in_flight >= 1022`, fails closed with `st = 24` (`ERR_RING_FULL`).
3. **Strict Uncached-Window Validation (`krn_raw_pb_check`):**
   - Rejects with distinct `st = 23` (`ERR_CACHED_WIN`) any `pb_va` span or `mark_va` touching or crossing the L2-cached window `[256 MiB, 30 GiB)` before touching `USERD` or doorbell.
4. **Automatic `0666` Permissions, Pure-`OM-2` Self-OOM Immunity (`-1000`), & In-Holder IPC Hygiene:**
   - `fopen_rw_666` (`umask 0` + `fchmod 438`) on `/dev/shm/omega_vfio_vram.bin`, `/tmp/omega_vfio_kern.shm`, `/tmp/omega_vfio_reflex.shm`, and `/tmp/omega_vfio_ipc.lock`.
   - `oom_protect_self()` writes `"-1000\n"` to `/proc/self/oom_score_adj` at startup (before pinning VFIO DMA RAM), preventing the Linux OOM killer from ever terminating the VFIO holder under heavy CPU+Lean RAM pressure (which otherwise closes `/dev/vfio/20` and triggers Linux `vfio_pci_core_disable() -> pci_reset_bus()`, causing an `L1340` `MTKID` BERT hardware SoC reset).
   - `krn_alloc_persist` enables the full `SZ_PERSIST_32G` persistent slice starting at `>= 34 GiB` (`36` GiB or `48` GiB launch), allowing `omega-vfio-compute-32g-v6 36 --reflex` to preserve `[30 GiB, 36 GiB)` uncached (`0x780000000` + `0x7c0000000`) while returning `12 GiB` RAM to Grace CPU builds when needed.
   - Acquire/release `cpufence` around `ksh[8]`/`ksh[16]`, mid-flight client race detection (`ksh[232]`), and live telemetry header at `ksh[208..239]`.
5. **Isolated Channel Routing & Diagnostics (100% Backward-Compatible):**
   - Existing ops `0..7, 9..11` stay 100% wire-compatible (`KRN_OP_RAW_PB` routes to `active_raw_ch`; `KRN_OP_LAUNCH`/`KRN_OP_PERSIST_RUN` route to isolated `active_rd_ch`).
   - `KRN_OP_CH_STATUS (12)`: returns `n_alloc`, `active_raw_ch`, `active_rd_ch`, `failover_cnt`, `healthy_mask`, `quar_mask`, `ch_put`, `ch_ack`, `hw_fault`, `ipc_race_cnt` in `ksh[120..199]`.
   - `KRN_OP_CH_FAILOVER (13)`: explicit role failover (`ksh[104] = 0|1`), returning `old_ch`/`new_ch` in `ksh[120..128]` (or `st=73` when exhausted).
   - `KRN_OP_RAW_PB_CH (14)`: isolated channel-routed Raw-PB (`ksh[136] = 0` primary, `1` sacrificial R&D, `2..7` explicit channel).

## 3. Exact Drop-In Launch Command (Next Clean Boot — Do NOT Stop Healthy Live Holder)

```sh
# 1. After clean 1x grub-reboot into 'DGX OS GNU/Linux (Omega VFIO IORT Initrd M2)' + bind_vfio_safe.sh:
#    Use 48 GiB (default) or 36 GiB (saves 12 GiB RAM for heavy Lean/CPU coexistence while keeping 32 GiB persist + [30,36) GiB uncached):
sudo -n setsid -f /home/drakestapleton/work/q36-vfio-1pflop/omega-vfio-compute-32g-v6 48 --reflex \
  >/tmp/omega_vfio_holder.log 2>&1 </dev/null

# 2. Verify OOM immunity, boot pool & zero-chmod non-root access (no manual chmod 666 required!):
grep -E "oom_protect_ok|OMEGA_VFIO_V6_POOL_READY|OMEGA_GPU_VFIO_COMPUTE_V6: ALL_PASS|OMEGA_VFIO_HOLDER_READY" /tmp/omega_vfio_holder.log
~/.local/bin/gb10-vfio-guard --check-only

# 3. Wrap all live GPU workloads with pure-OM2 flock + pre_tv/post_tv guard:
~/.local/bin/gb10-vfio-guard -- /abs/path/to/gpu_client [args...]
```

## 4. Build & Offline Host Verification (Zero GPU Hardware Touch)

```sh
sh scripts/build_vfio_v6.sh
```

## 5. Verification Scope & Live Silicon Receipt

See `evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md`, `holder_boot_v6.log`, and `holder_boot_v6_oom_immune_1pflop.log`:
- **Live GB10 Silicon #2 (`PID=56372`, `256 MiB` + `oom_score_adj=-1000` + `36 --reflex`, `0c64e96a`):** `verdict: FULL_WORKLOAD_GPU_PASS` (`workload_kind=gemm`, `gemm_shape=16x8x128`, `ctas=48`, `warps=384`, `payload_bytes=38654705664`, **`1,000.16 TFLOP/s`**, `channels=8/8`, `oom_protect_ok adj=-1000`, `USER_TV_RC=0`, `GUARDED_10X_BURST=PASS`), `MICROKERNEL_SASS_PASS` (`M16` + `REFLEX_10KHZ p50_ns=3805 misses_100us=0 fault_st=0x00000000`), `XID_DELTA=0`, `NVIDIA_MODS=0`.
- **Live GB10 Silicon #1 (`PID=163673`, `192 MiB` + `48 --reflex`, `ab942b3`):** `verdict: FULL_WORKLOAD_GPU_PASS` (`payload_bytes=51539607552`, `989.65 TFLOP/s`, `channels=8/8`, `7,500+` live IPC ops), `MICROKERNEL_SASS_PASS` (`M16` + `REFLEX_10KHZ p50_ns=3777 misses_100us=0`), `XID_DELTA=0`, `NVIDIA_MODS=0`.
- **Offline Host Verification:** `PASS` (`3/3` `omega-inspector scan --strict CLEAN`, pinned `omc rc=0`, `vfio-v6-selftest PASS`, `oom_adj=-1000`). Live silicon fault-injection channel failover remains `NOT_RUN` (8-channel allocation live-verified; failover state machine offline-verified).
