# `omega-gpu-vfio` Receipt — Multi-MB Persistent GPU Buffer Mode (`vfio_compute.om` & `omega_vfio_launch.om`)

- **Date:** `2026-11-29`
- **Repository:** `omega-gpu-vfio` (`src/vfio_compute.om`, `src/omega_vfio_launch.om`)
- **Compiler:** Pure seeded `OM-2` (`omc` pinned SHA-256 `28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072`; zero C, zero `gcc`, zero `libc`, zero CUDA, zero `nvidia.ko`, zero custom `.ko`)
- **GPU Workload Scope Verdict:** `NOT_RUN` (live physical-GB10 persistent-buffer roundtrip deferred to next planned holder restart to avoid `L1340` `pci_reset_bus` on active holder `pid=93084`; host CPU/SHM loopback selftests and live non-disruptive SHM fail-closed compatibility checks verified below, `XID_DELTA=0`).
- **Built Binaries (Static AArch64 ELF, no section headers):**
  - `bin/omega-vfio-compute`: `178,916 B`, SHA-256 `c8453dddc02bf0896314622caf593ddf81fd1cb66002092a64df11e082423cfb`
  - `bin/omega-vfio-launch`: `56,908 B`, SHA-256 `ef60aa0dfaeab063750bc5bcd76ea1e9f92a719e6fbb06a30259249ff0b09f62`
  - `bin/omega-reflex-client`: `13,652 B`, SHA-256 `8aa607328f6e6399d329220176d7566dc9272e2c4d0b0c3e64ab31f4ca5a4eda`

## 1. Architecture Summary

- **Persistent GPU DRAM Arena (`IOVA_COMP = 0x10_0000_0000`):**
  - `krn_alloc_persist` reserves a 64 KiB-aligned persistent GPU DRAM region inside `IOVA_COMP` via `c_take`: **`256 MiB` (`268,435,456 B`)** in `>= 1 GiB` mode (`64 GiB` default) or **`16 MiB` (`16,777,216 B`)** in `64 MiB` mode, stored in `cinfo[43]` (offset) and `cinfo[44]` (capacity).
- **Backward-Compatible SHM Mailbox (`/tmp/omega_vfio_kern.shm`, `SZ_KSHM = 2 MiB`):**
  - Offsets `0..95` (`KRN_MAGIC`, `req`, `ack`, `gcfg[0..5]`, `lres[0..2]`) are **100% unchanged**.
  - Extended header fields at offsets `96..135` (`p_op`, `p_off`, `p_len`, `out_persist_va`, `out_persist_cap`) default to `0`:
    - `0` (`KRN_OP_LAUNCH`): legacy SM121 launch (`in_va`, `out_va`, plus `persist_va` / `persist_cap` populated in `c[0x0]`).
    - `1` (`KRN_OP_PERSIST_INFO`): publishes `persist_va` (`120`) and `persist_cap` (`128`), zero GPU doorbell.
    - `2` (`KRN_OP_PERSIST_UP`): streams `<= 512 KiB` (`524,288 B`) chunk from SHM `65536..` into persistent DRAM at `p_off` + `cpufence`.
    - `3` (`KRN_OP_PERSIST_DN`): streams `<= 512 KiB` chunk from persistent DRAM at `p_off` to SHM `589824..` + `cpufence`.
    - `4` (`KRN_OP_PERSIST_ZERO`): zeroes arbitrary 4-byte-aligned multi-MB slice `[p_off, p_off + p_len)` in persistent DRAM + `cpufence`.
    - `5` (`KRN_OP_PERSIST_RUN`): launches SM121 SASS with `c[0x0][0x390]` (`krn_cb0[228..229]`) = `persist_va + p_off` and `c[0x0][0x3a0]` (`krn_cb0[232..233]`) = `p_len` (or remaining capacity when `p_len == 0`), while preserving `c[0x0][0x380]` (`in_va`) and `c[0x0][0x388]` (`out_va`).
  - **Fail-Closed Bounds Validator (`krn_persist_valid`):** Overflow-safe (`off <= cap` and `len <= cap - off`), 64-byte offset alignment, 4-byte length alignment, `<= 512 KiB` chunk cap for upload/download, and `op <= 5` rejection (`status = 22` / `EINVAL`).
- **Client CLI (`omega-vfio-launch`):** Added `persist-info`, `persist-zero <off> <len>`, `persist-upload <file> <off>`, `persist-download <off> <len> <file>`, `persist-roundtrip <mib>`, and `persist-launch <sass> <a> <n> <threads> <reps> <buf_off> <buf_len>`.

## 2. Verification & Honest Scope Boundaries

- **Host CPU & Loopback Selftests (verified):**
  - `./bin/omega-vfio-compute selftest`:
    - `OMEGA_VFIO_PERSIST_SELFTEST`: `buf_mib=4 chunks=8 words=1048576 neg_ctrls=7/7` (exercises `krn_fire_qmd` over real 4 MiB anonymous `mapnew` memory: `INFO` -> `ZERO` 4 MiB -> 8x512 KiB `UPLOAD` -> 8x512 KiB `DOWNLOAD` bit-exact across all `1,048,576` `u32` words + OOB `status=22` + `krn_cb0[228..229,232..233]` verification + 7 fail-closed bounds/alignment/u64-wraparound negative controls).
    - `OMEGA_VFIO_MULTIGIB_SELFTEST`: `iova=0x0000001000000000 hi_va=0x0000001ffffff000 pd0s=128 neg_ctrls=3/3`
  - `./bin/omega-vfio-launch selftest`:
    - `OMEGA_VFIO_LAUNCH_SELFTEST`: `grid_1024=1048576 grid_3072=1048576 persist_chunks=16 neg_ctrls=4/4`
- **Live Non-Disruptive SHM Compatibility & Fail-Closed Check (`holder_untouched=1`):**
  - `./bin/omega-vfio-launch bad-control` against live untouched holder (`pid=93084`): `status=22` (`EINVAL`).
  - `./bin/omega-vfio-launch persist-info` against un-upgraded live holder (`pid=93084`): `OMEGA_VFIO_LAUNCH: FAIL rc=22` (fails closed cleanly with zero GPU doorbell).
  - Telemetry: `DMESG_BASE=1505`, `DMESG_AFTER=1505`, `XID0=0`, `XID1=0`, `XID_DELTA=0`.
- **Live Physical-GB10 Persistent-Buffer Roundtrip (`NOT_RUN` — Deferred to Next Planned Holder Restart):**
  - Restarting the live `omega-vfio-compute 64 --reflex` holder (`pid=93084`) closes `/dev/vfio/20`, which triggers `L1340` (`vfio_pci_core_disable` -> `pci_reset_bus`) and disrupts active shared GPU lanes on `~/handoffs/BOARD.md`. Therefore live GPU-resident `OP_PERSIST_UP/DN/ZERO/RUN` against the upgraded holder is explicitly **`NOT_RUN`** here and ready to verify immediately on the next planned holder restart via `./bin/omega-vfio-launch persist-roundtrip 16`.
