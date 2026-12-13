# omega-gpu-vfio

100% pure seeded Omega (`.om`) userspace VFIO + ARM SMMUv3 hardware probe, ACPI IORT RMR auditor, and read-only GB20B BAR0 identity verifier for NVIDIA DGX Spark (`000f:01:00.0`, PCI ID `10de:2e12`, GB20B / SM121).

**Zero C. Zero `gcc`. Zero custom `.ko`. Zero `nvidia.ko`.** Every executable is a statically linked AArch64 ELF compiled exclusively by the pinned seeded Omega compiler (`omc`, SHA-256 `28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072`).

## Live Hardware Verdicts (DGX Spark, Linux `7.0.0-1019-nvidia`, 2026-11-28 to 2026-12-07)

| Milestone | Verdict | Measured Hardware Evidence |
|---|---|---|
| **Rung 1 — VFIO Container + ARM SMMUv3 Attach (with Opt-In Early-Initrd ACPI IORT Override)** | **`RUNG1_VFIO_SMMUV3_ATTACH_AND_DMA_PASS`** (`XID_DELTA=0`) | Pure-OM-2 `omega-iort-patch` (`8,312 B`, static ELF) sets `ACPI_IORT_RMR_REMAP_PERMITTED=1` (`flags: 0x10 -> 0x11`, `OEM Rev: 0 -> 1`, valid 8-bit checksum) via `/boot/acpi-iort-override.cpio` (`CONFIG_ACPI_TABLE_UPGRADE=y`, zero UEFI/NVRAM/SPI touch). Live `omega-iort-audit` confirms `NO_STRICT_RMR_FOUND` (`direct-relaxable`), and `omega-vfio-probe` (`23,620 B`, static ELF) passes end-to-end: `device_fd=5`, `BAR0=64 MiB`, `BOOT_0=0x1bb000a1`, `BOOT_42=0x1bba1000` (`pread_match=1`), `FWSEC_0x5e0=0xff`, `MSIX_count=9`, `SMMUv3_DMA_map_1MiB@0xc0000000 rc=0`, `flush_4KiB@0xbffff000 rc=0`, `neg_reserved_0x08000000 rc=-22`, `unmap_rc=0/0`, `0` oopses/SMMU faults. Receipt: [docs/evidence/RUNG1-IORT-OVERRIDE-20261128.txt](docs/evidence/RUNG1-IORT-OVERRIDE-20261128.txt). |
| **Rung 1 (Stock Unpatched IORT Baseline, 2026-11-27)** | **`BLOCKED_HARDWARE` (Firmware ACPI IORT RMR)** | Without the early-initrd IORT override, Linux rejects `VFIO_GROUP_GET_DEVICE_FD("000f:01:00.0")` and `VFIO_DEVICE_BIND_IOMMUFD` with **`-22 (-EINVAL)`** due to `RMR_NODE idx=50` `remap_permitted=0`. |
| **Rung 1A — Read-Only BAR0 Silicon Health (`SYSFS_RESOURCE0_NOT_VFIO`)** | **`PASS` (Non-VFIO MMIO Only)** | Pure-OM-2 `omega-bar0-ident` (`8,068 B`, static ELF) maps `/sys/bus/pci/devices/000f:01:00.0/resource0` read-only (`NO_GPU_OR_VFIO_MOD_LOADED`) and reads live `BOOT_0=0x1bb000a1`, `BOOT_42=0x1bba1000` (GB20B), `FWSEC_0x5e0=0x000000ff`, `GSP_MB0=0x00000000`, `GSP_CPUCTL=0x00000010`, `FAULT_ST=0x00000000`. |
| **ACPI IORT RMR Audit** | **`CONFIRMED_ROOT_CAUSE`** | Pure-OM-2 `omega-iort-audit` (`8,572 B`, static ELF) decodes `/sys/firmware/acpi/tables/IORT` (`3,904 B`, rev 6, 68 nodes): stock `RMR_NODE idx=50` has `flags=0x00000010` (**`remap_permitted=0`**) across 3 carveout ranges (`2,482 MiB` total); overridden table reports `flags=0x00000011` (`remap_permitted=1`). |
| **Rung 2A: Standalone Userspace VFIO GB20B GSP-RM Boot (`vfio_gsp_boot.om`)** | **`NOT_RUN`** | Pure-OM-2 standalone boot program [src/vfio_gsp_boot.om](src/vfio_gsp_boot.om) (`omega-vfio-gsp`, added to `scripts/build.sh` in commit `fc62773`, `2026-12-07`); standalone live silicon run remains unexecuted pending its own receipt. |
| **Rung 2B: Userspace VFIO GSP Bootstrap + M16 `0x16c0ffee` + 10 kHz Reflex** | **`MICROKERNEL_SASS_PASS`** (`XID_DELTA=0`) | Commit `57ce5de` (`src/vfio_compute_v6.om`, `2026-12-06`) verified live on GB10 (`PID=163673` and `PID=56372`, `NVIDIA_MODS=0`, `DMESG_FAULTS=0`, `XID_DELTA=0`): `8/8` `0xcec0` TSG channels promoted, `OMEGA_VFIO_RUNG2B_M16: PASS marker=0x16c0ffee neg_ctrl=0 fault_st=0`, and `REFLEX_10KHZ: MICROKERNEL_SASS_PASS ticks=256 p50_ns=3777..3805 misses_100us=0`. Receipt: [evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md](evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md). |
| **Rung 3: Userspace VFIO 48-SM SM121 Tensor Core (`OMMA.SF.SP.168128`)** | **`FULL_WORKLOAD_GPU_PASS`** (`XID_DELTA=0`) | Commit `57ce5de` (`src/vfio_compute_v6.om`, `2026-12-06`) verified live on 48-SM GB10 (`workload_kind=gemm`, `gemm_shape=16x8x128`, `ctas=48`, `warps=384`, `XID_DELTA=0`, `NVIDIA_MODS=0`, `DMESG_FAULTS=0`): **`1,000.16 TFLOP/s`** (`PID=56372`, `36 --reflex`, `payload_bytes=38654705664`, `26.38 ms`, `oom_score_adj=-1000`, `256 MiB` uncached window) and `989.65 TFLOP/s` (`PID=163673`, `48 --reflex`, `payload_bytes=51539607552`, `26.66 ms`). Receipt: [evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md](evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md). |
| **Rung 3 Fault-Injection Channel Failover (Live Silicon)** | **`NOT_RUN`** | 8-channel allocation verified live on silicon (`8/8` across `PID=163673` and `PID=56372`); fault-injection failover and pool-exhaustion state machine verified in offline selftest only. |

> **Important distinction:** `omc` (`28fca13d...`) is **not** the blocker. `omc` already ships built-in AArch64 `vfioctl` (`15204..15218`), `vfiomapw`, `eventfd`, `vfioirq` (`15213/15214`), `mapnew`, `mapget`/`mapset`, and `pread`/`pwrite` — covering every syscall required for Rungs 1–3. The block is strictly between DGX Spark's ACPI IORT firmware table (`BIOS 5.36_0ACUM018`, `MEDTEK MTKSGI`) and stock Linux `7.0.0-1019-nvidia`'s `drivers/iommu/iommu.c` (`__iommu_group_set_domain_internal`).

## Exact Root Cause

1. **ACPI IORT Firmware Table (`/sys/firmware/acpi/tables/IORT`):**
   DGX Spark's firmware declares `RMR_NODE idx=50` (`flags = 0x00000010`, bit 0 `ACPI_IORT_RMR_REMAP_PERMITTED = 0`) covering `000f:00:00.0` (IOMMU group 19) and `000f:01:00.0` (IOMMU group 20) across three physical ranges:
   - `0x00000000a1600000 .. 0x00000000b97fffff` (`386 MiB`)
   - `0x0000000280000000 .. 0x00000002ffffffff` (`2,048 MiB`)
   - `0x0000000300000000 .. 0x0000000302ffffff` (`48 MiB`)
2. **Linux `drivers/acpi/arm64/iort.c` (`iort_get_rmrs()`):**
   Because `ACPI_IORT_RMR_REMAP_PERMITTED == 0`, Linux tags all three ranges as strict `IOMMU_RESV_DIRECT` (visible in `/sys/kernel/iommu_groups/20/reserved_regions` as `direct`) rather than `IOMMU_RESV_DIRECT_RELAXABLE`, setting `dev->iommu->require_direct = 1`.
3. **Linux `drivers/iommu/iommu.c` (`__iommu_group_set_domain_internal()`):**
   On `7.0.0-1019-nvidia` (`CONFIG_IOMMUFD_VFIO_CONTAINER=y`; legacy `vfio_iommu_type1` is not built), both `VFIO_GROUP_GET_DEVICE_FD` and `VFIO_DEVICE_BIND_IOMMUFD` enter `iommufd_device_bind()` -> `iommu_group_claim_dma_owner()`, which attempts to attach `group->blocking_domain` (`IOMMU_DOMAIN_BLOCKED`). Linux unconditionally rejects any `blocking_domain` attachment when `dev->iommu->require_direct == 1`:
   ```text
   vfio-pci 000f:01:00.0: Firmware has requested this device have a 1:1 IOMMU mapping, rejecting configuring the device without a 1:1 mapping. Contact your platform vendor.
   ```
   returning `-EINVAL` (`-22`). Furthermore, `nvgrace-gpu-vfio-pci` does not include `10de:2e12` in its PCI ID table and uses the same `iommufd_device_bind()` path.

## Safety Discipline Observed on Spark

- **Trap 18 FLR/SBR mitigation:** Before any `vfio-pci` open/unbind, `/sys/bus/pci/devices/000f:01:00.0/reset_method` was explicitly cleared via `echo "" > .../reset_method` (`dmesg`: `vfio-pci 000f:01:00.0: All device reset methods disabled by user`) and `vfio-pci` was loaded with `disable_idle_d3=1`. Never touched sysfs `reset`, UEFI, NVRAM, or SPI.
- **Clean hardware hand-back:** After measurement, `000f:01:00.0` was cleanly unbound from `vfio-pci`, `driver_override` cleared, `vfio_pci`/`vfio_pci_core`/`vfio`/`iommufd` unloaded (`NO_GPU_OR_VFIO_MOD_LOADED`), with `0` kernel oopses and `0` stray processes.

## Sanctioned Unblock Paths

1. **Kernel / Platform IORT Fix (to run pure-Omega VFIO on Linux):** Either a BIOS/ACPI IORT update setting `ACPI_IORT_RMR_REMAP_PERMITTED` (`flags |= 1`) on unused ranges or an upstream Linux `drivers/acpi/arm64/iort.c` / `drivers/iommu/iommu.c` patch allowing `iommufd` to preserve `IOMMU_RESV_DIRECT` 1:1 mappings across `iommu_group_claim_dma_owner()` instead of unconditionally rejecting `blocking_domain`.
2. **Bare-Metal Pure-Omega Kernel (`aienux`):** Boot directly on Spark without Linux `iommu.c` in the middle, programming ARM SMMUv3 STE/CD tables in pure `.om` while keeping the three IORT RMR ranges mapped 1:1 alongside GPU DMA allocations.
3. **Pinned GSP Firmware Disclosure:** Any future GB20B Rung 2/3 run still requires NVIDIA's RSA-signed read-only microcode `/lib/firmware/nvidia/580.173.02/gsp_ga10x.bin` (`sha256 32cb7cf3e77f97e92f6e92135939ccb3ba382748144569c0dfccf3338d43d963`).

## Repository Layout

- [src/vfio_probe.om](src/vfio_probe.om) — Rung 1 pure-OM-2 VFIO container + ARM SMMUv3 probe (`23,620 B` static ELF).
- [src/bar0_ident.om](src/bar0_ident.om) — Read-only sysfs `resource0` GB20B identity & health probe (`8,068 B` static ELF, non-VFIO).
- [src/iort_audit.om](src/iort_audit.om) — Pure-OM-2 ACPI IORT RMR table parser (`8,572 B` static ELF).
- [src/iort_patch.om](src/iort_patch.om) — Pure-OM-2 opt-in early-initrd ACPI IORT RMR override builder (`8,312 B` static ELF).
- [src/vfio_gsp_boot.om](src/vfio_gsp_boot.om) - Standalone pure-OM-2 Rung 2A GB20B GSP-RM boot program (`omega-vfio-gsp`, commit `fc62773`, standalone live silicon run pending its own receipt).
- [src/vfio_compute_v6.om](src/vfio_compute_v6.om) - Pure-OM-2 self-healing 8-channel VFIO holder with Rung 2B M16, 10 kHz reflex ring, and Rung 3 48-SM SM121 Tensor Core path (`1,000.16 TFLOP/s`, `XID_DELTA=0`).
- [evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md](evidence/VFIO-V6-SELF-HEALING-20261206/RECEIPT.md) - Live GB10 silicon receipt for Rung 2B and Rung 3 (commit `57ce5de`).
- [scripts/build.sh](scripts/build.sh) — Builds all three pure-Omega binaries using pinned `omc` (zero C / zero `gcc`).
- [docs/evidence/RECEIPT.md](docs/evidence/RECEIPT.md) — Complete live hardware receipts, `dmesg` logs, binary digests, and root-cause verification.
- [docs/evidence/SHA256SUMS.txt](docs/evidence/SHA256SUMS.txt) — Verifiable SHA-256 manifest (`shasum -a 256 -c docs/evidence/SHA256SUMS.txt` from repo root).

## Build & Verify (On Spark AArch64)

```sh
sh scripts/build.sh
shasum -a 256 -c docs/evidence/SHA256SUMS.txt
```

## Multi-MB Persistent GPU Buffer Mode (`vfio_compute.om` & `omega_vfio_launch.om`)

- **Arena:** Reserves a 64 KiB-aligned persistent GPU DRAM buffer inside `IOVA_COMP` (`0x10_0000_0000`): **`256 MiB`** in `>= 1 GiB` mode (`64 GiB` default) or **`16 MiB`** in `64 MiB` mode.
- **Backward-Compatible SHM Mailbox (`/tmp/omega_vfio_kern.shm`):** Extends offsets `96..135` (`p_op`, `p_off`, `p_len`, `out_persist_va`, `out_persist_cap`) with fail-closed overflow-safe bounds checks (`status = 22`) while keeping `p_op = 0` 100% compatible with existing `omega-vfio-launch` commands.
- **SM121 Constant Bank Wiring:** Exposes `persist_va` (`c[0x0][0x390]`, `krn_cb0[228..229]`) and `persist_len` (`c[0x0][0x3a0]`, `krn_cb0[232..233]`) alongside `in_va` (`c[0x0][0x380]`) and `out_va` (`c[0x0][0x388]`).
- **CLI Commands (`bin/omega-vfio-launch`):**
  - `persist-info`, `persist-zero <off> <len>`, `persist-upload <file> <off>`, `persist-download <off> <len> <file>`, `persist-roundtrip <mib>`, `persist-launch <sass> <a> <n> <threads> <reps> <buf_off> <buf_len>`
- **Receipt:** [evidence/VFIO-PERSIST-BUF-20261129/RECEIPT.md](evidence/VFIO-PERSIST-BUF-20261129/RECEIPT.md)
