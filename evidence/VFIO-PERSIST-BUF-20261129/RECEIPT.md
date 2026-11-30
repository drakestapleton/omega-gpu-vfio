# `omega-gpu-vfio` Live Silicon Receipt — Multi-MB Persistent GPU Buffer Mode (`vfio_compute.om` & `omega_vfio_launch.om`)

- **Date:** `2026-11-29` (`2026-11-30T05:41Z`)
- **Repository:** `omega-gpu-vfio` (`src/vfio_compute.om`, `src/omega_vfio_launch.om`)
- **Compiler:** Pure seeded `OM-2` (`omc` pinned SHA-256 `28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072`; zero C, zero `gcc`, zero `libc`, zero CUDA, zero `nvidia.ko`, zero custom `.ko`)
- **Hardware & Kernel Scope:**
  - **Host / GPU:** `spark-b87b` (`Linux 7.0.0-1019-nvidia`, one-shot GRUB entry `DGX OS GNU/Linux (Omega VFIO IORT Initrd M2)`, `next_entry=` cleared, `000f:01:00.0` `10de:2e12` bound to `vfio-pci` via `scripts/bind_vfio_safe.sh`, `disable_idle_d3=Y`, `reset_method=<empty>`, `0` `nvidia*` kernel modules loaded)
  - **Live Holder:** `OMEGA_VFIO_HOLDER_READY pid=38696 iova=0x0000001000000000 gib=64 bytes=68719476736 stop_file=/tmp/omega_vfio_stop`
- **GPU Verdicts & Fail-Closed Telemetry (2026-11-28 Audit Standard):**
  - `verdict: FULL_WORKLOAD_GPU_PASS` (`workload_kind=gemm`, `gemm_shape=16x8x128`, `payload_bytes=68719476736`, `ctas=48`, `warps=384`, `tflops_x100=99783`, `64 GiB` GMMU arena + live `256 MiB` persistent GPU DRAM buffer at `va=0x0000001009540000`, `64 MiB` bit-exact roundtrip, and `16 MiB` bit-exact persistence across 10 live 48-SM SM121 launches)
  - `microkernel_probe_verdict: MICROKERNEL_SASS_PASS` (`M16` `marker=0x16c0ffee`, `10kHz` reflex `256` ticks `misses_100us=0`, `axpy.sass` `7,808 B` `3,072` threads `1,048,576` elems exact sum `2748777496576`, `fault=0x00000000`)
  - `XID_DELTA=0` (`XID0=0`, `XID1=0`, fail-closed `sudo -n dmesg`, `DMESG_BASE=1518`, `DMESG_AFTER=1518`, `0` SMMU/IOMMU faults, `0` FLR, `0` Secondary Bus Resets)
- **Built Binaries (Static AArch64 ELF, no section headers):**
  - `bin/omega-vfio-compute`: `178,916 B`, SHA-256 `c8453dddc02bf0896314622caf593ddf81fd1cb66002092a64df11e082423cfb`
  - `bin/omega-vfio-launch`: `56,908 B`, SHA-256 `ef60aa0dfaeab063750bc5bcd76ea1e9f92a719e6fbb06a30259249ff0b09f62`
  - `bin/omega-reflex-client`: `13,652 B`, SHA-256 `8aa607328f6e6399d329220176d7566dc9272e2c4d0b0c3e64ab31f4ca5a4eda`

## 1. Architecture Summary

- **Persistent GPU DRAM Arena (`IOVA_COMP = 0x10_0000_0000`):**
  - `krn_alloc_persist` reserves a 64 KiB-aligned persistent GPU DRAM region inside `IOVA_COMP` via `c_take`: **`256 MiB` (`268,435,456 B`)** in `>= 1 GiB` mode (`64 GiB` default; live `va=0x0000001009540000`) or **`16 MiB` (`16,777,216 B`)** in `64 MiB` mode, stored in `cinfo[43]` (offset) and `cinfo[44]` (capacity).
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

## 2. Live Physical GB10 Verification Results

| Check | Command / Scope | Observed Live Silicon Result |
| :--- | :--- | :--- |
| Host CPU + 4 MiB loopback selftest | `./bin/omega-vfio-compute selftest` | `OMEGA_VFIO_PERSIST_SELFTEST: PASS buf_mib=4 chunks=8 words=1048576 neg_ctrls=7/7` + `OMEGA_VFIO_MULTIGIB_SELFTEST: PASS` |
| Client selftest | `./bin/omega-vfio-launch selftest` | `OMEGA_VFIO_LAUNCH_SELFTEST: PASS (grid_1024=1048576 grid_3072=1048576 persist_chunks=16 neg_ctrls=4/4)` |
| Live `persist-info` | `./bin/omega-vfio-launch persist-info` | `PERSIST_INFO va=0x0000001009540000 cap=268435456 mib=256` |
| Live `16 MiB` GPU DRAM zero | `./bin/omega-vfio-launch persist-zero 0 16777216` | `PERSIST_ZERO off=0 len=16777216 ns=115765252` |
| Live `16 MiB` roundtrip + OOB control | `./bin/omega-vfio-launch persist-roundtrip 16` | `PERSIST_ROUNDTRIP PASS mib=16 bytes=16777216 oob_status=22` |
| Live `64 MiB` roundtrip + OOB control | `./bin/omega-vfio-launch persist-roundtrip 64` | `PERSIST_ROUNDTRIP PASS mib=64 bytes=67108864 oob_status=22` |
| Live `8 MiB` random file upload/download | `persist-upload` / `persist-download` at `off=67108864` | `fnv64=0x3aa3ffa44705c6e3`, `SHA-256 IN == OUT = 3c65c7c1994270e34f6e1b90984e327c77da6413c92b2d00ab04f5fa7fc9a9b5` |
| Live `16 MiB` persistence across 10× 48-SM launches | `persist-upload` (`off=134217728`) -> 5× `persist-launch` + 5× `axpy-grid` (`axpy.sass` `d5ef5851...`, `3072` threads, `1048576` elems) -> `persist-download` | `PERSIST_LAUNCH sum=2748777496576 trap=0 med_ns=401190 fault=0x00000000`; `GRID sum=2748777496576 trap=0 med_ns=401094 fault=0x00000000`; `SHA-256 IN == OUT = 102637750685cec427a460bbd8d61060e456d72b598d440301cb461219323218` |
| Negative control | `./bin/omega-vfio-launch bad-control` | `BAD_CONTROL PASS status=22` |
| Kernel / GPU fault delta | `sudo -n dmesg` | `DMESG_BASE=1518 DMESG_AFTER=1518 XID0=0 XID1=0 XID_DELTA=0` |
