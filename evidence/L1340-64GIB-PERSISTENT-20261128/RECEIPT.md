# `omega-gpu-vfio` Live Silicon Receipt — `L1340` 3-Part Fix & Single-Shot `64 GiB` Persistent GB10 VFIO Allocation

- **Date:** `2026-11-28` (`2026-11-29T04:20Z`)
- **Ledger Item:** `L1340` (root-cause diagnosis + live 3-part fix verification on NVIDIA GB10 / `GB20B` `10de:2e12` at `000f:01:00.0`)
- **Compiler:** Pure seeded `OM-2` (`omc` pinned SHA-256 `28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072`; static AArch64 ELF `132,912` bytes, SHA-256 `d04aac597a0e344933c39e2da979fb1d4bcd30033970b739c6da9697af29cc9e`; zero C, zero `gcc`, zero `libc`, zero CUDA, zero `nvidia.ko`, zero custom `.ko`)
- **Hardware & Kernel Scope:**
  - **Host / GPU:** `spark-b87b` (`Linux 7.0.0-1019-nvidia`, one-shot GRUB entry `DGX OS GNU/Linux (Omega VFIO IORT Initrd M2)` with `/boot/initrd.img-7.0.0-1019-nvidia.iort`, stock `/boot/initrd.img-7.0.0-1019-nvidia` byte-identical, `000f:01:00.0` bound exclusively to `vfio-pci` in ARM SMMUv3 IOMMU group `20` (`arm-smmu-v3.1.auto`, 40-bit OAS = 1 TiB), `lsmod` confirmed `0` `nvidia*` modules loaded)
  - **Safety Guardrails Verified:** `/sys/firmware/efi/efivars` mounted `ro` (zero UEFI/NVRAM/SPI writes), `0x06000000`–`0x0600FFFF` untouched, `aien_gpu.ko` untouched (`chmod 000`, `RCCA-SPARK-DMA-UAF-20261126`), `grubenv` `next_entry=` cleared after one-shot boot, zero `BERT` hardware errors on cold boot.
- **GPU Verdicts & Fail-Closed Telemetry (2026-11-28 Audit Standard):**
  - `verdict: FULL_WORKLOAD_GPU_PASS` (`workload_kind=gemm`, `gemm_shape=16x8x128`, `ctas=48`, `warps=384`, `payload_bytes=68719476736`)
  - `microkernel_probe_verdict: MICROKERNEL_SASS_PASS` (`M16` `marker=0x16c0ffee`, `neg_ctrl=0`, `fault_st=0`)
  - `XID_DELTA=0` (`XID0=0`, `XID1=0`, fail-closed `sudo -n dmesg`, `DMESG_BASE=1496`, `DMESG_AFTER=1498`)
  - `DMESG_FAULTS=0` (`0` SMMU/IOMMU faults, `0` FLR, `0` Secondary Bus Resets, `0` `Enabling HDA controller` retries, `0` `BERT` errors in `dmesg` delta)

---

## 1. Root Cause of `L1340` (4 Abrupt Spark SoC Resets on 2026-11-28)

1. **Identical Firmware Hardware Error Record:** All four crash-recovery boots (`-11`, `-9`, `-7`, `-1`) logged the byte-identical MediaTek/GB10 `BERT` record (`MTKID`, GUID `3c1e3f4b-1e1a-43df-af28-59820e958e3c`, length `0x3e`).
2. **Kernel `vfio_pci_core` FLR & Secondary Bus Reset Trigger (`Trap 17` & `Trap 18`):**
   - In boot `-2` (`03:34:43Z`), `/sys/bus/pci/devices/000f:01:00.0/reset_method` remained `flr bus` and `vfio_pci.disable_idle_d3=N`, causing two `32.7 s` FLR timeouts (`21:21:39`, `21:22:41`), `354` runtime-PM `Enabling HDA controller` loops, and a second open / warm GSP boot after M2 exited.
   - In boots `-8` (`16:07:09`) and `-12` (`15:34:30`), even after clearing `reset_method` (`All device reset methods disabled by user`), `vfio_pci_core_disable()` unconditionally sets `vdev->needs_reset = true` and falls through to `vfio_pci_dev_set_try_reset()` → `pci_reset_bus(pdev)`, triggering a `32.7 s` Secondary Bus Reset on every process exit/close.
3. **32-Bit IOVA & Single-PD0 Ceiling:** Prior `vfio_compute.om` placed `IOVA_COMP` at `0xe0000000` (right below 4 GiB) with only one `PD0` (`512 MiB` max = `256 × 2 MiB`) and an unmasked 32-bit PDB low-word write (`not ulong 4095` instead of `0xfffff000`).

---

## 2. Three-Part Fix Implemented

| Part | Implementation | Verified Effect |
| :--- | :--- | :--- |
| **1. Persistent VFIO Binding & Holder** | `/etc/modprobe.d/omega-vfio-gb10.conf` (`options vfio_pci disable_idle_d3=1`), `/etc/udev/rules.d/99-omega-gb10-vfio-reset.rules` (`echo > .../reset_method`), `scripts/bind_vfio_safe.sh`, and `omega-vfio-compute 64 --hold` | `reset_method` cleared automatically at boot (`t = 6.365 s`), `disable_idle_d3=Y`, `PID 163374` holds `/dev/vfio/20` open with `0` FLR, `0` Secondary Bus Resets, `0` `Enabling HDA controller` lines |
| **2. 64-Bit SMMUv3 IOVA Relocation** | Relocated `IOVA_COMP` to `0x0000001000000000` (`64 GiB`, 1:1 identity with `VA_COMP`), completely above all three `IORT` RMR carveouts (`max 0x302ffffff`) and inside `arm-smmu-v3.1.auto` 40-bit OAS (`1 TiB`); fixed 64-bit PDB low-word mask (`0xfffff000`) | Single-shot `mapnew` + `VFIO_IOMMU_MAP_DMA` pinned **`68,719,476,736` bytes (`64 GiB`)** in **`9.50 s`** (`VmPin: 67,326,984 kB`, `45.75 GiB` `MemAvailable` remaining) |
| **3. Multi-GiB 5-Level Blackwell GMMU** | `gmmu_map_all` / `gmmu_map_pd0` / `gmmu_map_one` allocate `128` `PD0` tables (`PD1[128..255]`) and `32,768` `PT` tables covering `[0x1000000000, 0x2000000000)` 1:1 | Built all `128` `PD0` / `32,768` `PT` tables in **`0.532 s`** (`root_iova=0x0000001000000000`); GSP-RM accepted `agpu_rpdes`, `tlb_invalidate`, and `channel_0xcec0` (`fault_st=0x00000000`) |

---

## 3. Live Silicon Execution & Negative Controls (`PID 163374`)

| Gate / Probe | Scope / Target | Observed Result |
| :--- | :--- | :--- |
| **CPU Selftest (`selftest`)** | 64-bit `0x1000000000`–`0x1ffffff000` GMMU + PDB `mapset` + 3 negative controls (`pa=0`, unaligned, `>= 2^52`) | `OMEGA_VFIO_MULTIGIB_SELFTEST: PASS ... neg_ctrls=3/3` |
| **CLI Bounds Negative Control** | `omega-vfio-compute 65` (`> 64 GiB` `omc` single-handle limit) | Rejected fail-closed (`rc=22`) |
| **Safe VFIO Bind (`bind_vfio_safe.sh`)** | `000f:01:00.0` | `BIND_VFIO_SAFE: PASS disable_idle_d3=Y reset_method=<empty> group=/dev/vfio/20` |
| **Single-Shot 64 GiB DMA Map** | `IOVA=0x0000001000000000`, `payload_bytes=68719476736` | `dma_map_comp_ok ... elapsed_ns=9498721951` (`9.50 s`), `VmPin=67326984 kB` |
| **5-Level Multi-PD0 GMMU** | `128` `PD0`s, `32,768` `PT`s (`[64 GiB, 128 GiB)`) | `gmmu_5lvl_ok root_iova=0x0000001000000000 pd0s=128 elapsed_ns=532047111` (`0.532 s`) |
| **Rung 2B `M16` Semaphore Probe** | `MICROKERNEL_SASS_PASS` + 100 ms doorbell withhold negative control | `PASS marker=0x16c0ffee neg_ctrl=0 fault_st=0` |
| **Rung 3 Low-VA Tensor Core** | `FULL_WORKLOAD_GPU_PASS`, `workload_kind=gemm`, `gemm_shape=16x8x128`, `ctas=48`, `warps=384` | **`997.92 TFLOP/s`** (`26.44 ms`, `d0=0x4a2000a0`) |
| **Top-of-64-GiB High-VA Probe** | `FULL_WORKLOAD_GPU_PASS`, `STG.E` to **`0x0000001ffffff000`** (`64 GiB - 4 KiB`, `PD0 #127` / `PT #32767`) | **`990.26 TFLOP/s`**, `OMEGA_VFIO_MULTIGIB_HIGH_PROBE: PASS d0=0x4a2000a0 d1=0xffffffff fault_st=0x00000000` |
| **Persistent VFIO Holder (`--hold`)** | Resident `PID 163374`, `DMESG_BASE=1496`, `DMESG_AFTER=1498` | `OMEGA_VFIO_HOLDER_READY pid=163374 ...`, `XID_DELTA=0`, `DMESG_FAULTS=0`, `ZERO_FAULTS_AND_ZERO_RESETS_PASS` |
| **Downstream `ollm-gb10-vfio`** | Full training bridge re-integration | `NOT_RUN` (deferred to next step while persistent `PID 163374` holds `/dev/vfio/20`) |
