# Hardware Evidence Receipt — `omega-gpu-vfio` on DGX Spark

- **Date (UTC):** `2026-11-27T04:21:14Z`
- **Host:** `spark-b87b` (`NVIDIA NVIDIA_DGX_Spark/P4242`, BIOS `5.36_0ACUM018 08/06/2025`)
- **Kernel:** `Linux spark-b87b 7.0.0-1019-nvidia #19~24.04.2-Ubuntu SMP PREEMPT_DYNAMIC aarch64`
- **Target Device:** `000f:01:00.0` (`10de:2e12` rev `a1`, GB20B / SM121, ARM SMMUv3 `smmu3.0x0000000013000000`, `IOMMU group 20`, type `DMA`, BAR0 `64 MiB` at `0x24000000`)
- **Pinned Seeded Compiler (`omc`):** `~/canon/omega-mv/seed/out/omc` (`omega-mv` HEAD `b1afd6afe8f366f4724459ae8670ab3944b5eaa0`)
  - SHA-256: `28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072`
- **Pinned Read-Only GSP Microcode (disclosed, not executed due to Rung 1 VFIO block):**
  - `/lib/firmware/nvidia/580.173.02/gsp_ga10x.bin` (`75,012,080 B`)
  - SHA-256: `32cb7cf3e77f97e92f6e92135939ccb3ba382748144569c0dfccf3338d43d963`
- **C / `gcc` / Custom `.ko` / `nvidia.ko` Used:** **ZERO**

## 1. Pure-Omega Static Binary Audit (`MEASURED_DGX_SPARK_GRACE_A64`)

| Binary | Source | Size (bytes) | `ldd` | SHA-256 |
|---|---|---:|---|---|
| `omega-vfio-probe` | [src/vfio_probe.om](../../src/vfio_probe.om) | `23,620` | `not a dynamic executable` | `a23d6da53d14d0018d9aa0038f7e203d2f685e45f464becc579466518fafe123` |
| `omega-bar0-ident` | [src/bar0_ident.om](../../src/bar0_ident.om) | `8,068` | `not a dynamic executable` | `4a9199b97ff1cc73935144dc90f0746146a3ce2cce0dc3f2565c81c751cc5d66` |
| `omega-iort-audit` | [src/iort_audit.om](../../src/iort_audit.om) | `8,572` | `not a dynamic executable` | `3167f7120093977523e4383fe9c65a650af42790a9abfd32eaf4db53e97fb61e` |

All three binaries are standalone static AArch64 ELFs with zero libc and zero dynamic linker.

## 2. Rung Verdicts

- **Rung 1 (VFIO Container + ARM SMMUv3 Attach):** `BLOCKED_HARDWARE` (ACPI IORT RMR `require_direct=1` -> `-22 -EINVAL`)
- **Rung 1A (Non-VFIO Read-Only Sysfs `resource0` BAR0 Identity):** `PASS` (`BOOT_0=0x1bb000a1`, `BOOT_42=0x1bba1000`, `FWSEC_0x5e0=0x000000ff`, `FAULT_ST=0x00000000`)
- **Rung 2 (Userspace VFIO GSP Bootstrap + Channel + M16 `0x16c0ffee`):** `BLOCKED_HARDWARE` (blocked by Rung 1 device-fd refusal; `NOT_RUN` on silicon)
- **Rung 3 (Userspace VFIO 48-SM SM121 `OMMA.SF.16864` / `HMMA.16816` Tensor Core Compute):** `BLOCKED_HARDWARE` (blocked by Rung 1/2; `NOT_RUN` on silicon)

## 3. Raw Live Hardware Outputs

### 3.1 Pure-Omega VFIO Container Probe (`docs/evidence/rung1_vfio_container.txt`)

```text
OMEGA_GPU_VFIO_RUNG1: start
  vfio_api=0 type1v2_ext=1
  group20_flags=0x00000001
OMEGA_GPU_VFIO_RUNG1: FAIL step=9 rc=-22
```

- Steps 1–8 (`fopen /dev/vfio/vfio`, `VFIO_GET_API_VERSION=0`, `VFIO_CHECK_EXTENSION(TYPE1v2=3)=1`, `fopen /dev/vfio/20`, `VFIO_GROUP_GET_STATUS=0x1 VIABLE`, `VFIO_GROUP_SET_CONTAINER=0`, `VFIO_SET_IOMMU(TYPE1v2=3)=0`) all **PASSED** via `omc`'s built-in `vfioctl`.
- Step 9 (`VFIO_GROUP_GET_DEVICE_FD("000f:01:00.0")`, ioctl `15210`) returned kernel **`-22 (-EINVAL)`**.

### 3.2 Modern VFIO cdev + IOMMUFD Cross-Check (`docs/evidence/rung1_vfio_cdev_diag.txt`)

```text
VFIO_DEVICE_BIND_IOMMUFD: ERRNO=22 (Invalid argument)
```

Opening `/dev/vfio/devices/vfio0` + `/dev/iommu` and issuing `VFIO_DEVICE_BIND_IOMMUFD (0x3b76)` fails identically with `EINVAL` (`22`).

### 3.3 Exact Kernel `dmesg` Evidence (`docs/evidence/dmesg_tail.txt`)

```text
[ 5388.491405] VFIO - User Level meta-driver version: 0.3
[ 5388.510322] vfio-pci 000f:01:00.0: vgaarb: VGA decodes changed: olddecodes=io+mem,decodes=none:owns=none
[ 5388.532956] iommufd: IOMMUFD is providing /dev/vfio/vfio, not VFIO.
[ 5388.532985] vfio-pci 000f:01:00.0: Firmware has requested this device have a 1:1 IOMMU mapping, rejecting configuring the device without a 1:1 mapping. Contact your platform vendor.
[ 5451.943479] vfio-pci 000f:01:00.0: All device reset methods disabled by user
[ 5800.980601] vfio-pci 000f:01:00.0: Firmware has requested this device have a 1:1 IOMMU mapping, rejecting configuring the device without a 1:1 mapping. Contact your platform vendor.
[ 5800.999071] vfio-pci 000f:01:00.0: Firmware has requested this device have a 1:1 IOMMU mapping, rejecting configuring the device without a 1:1 mapping. Contact your platform vendor.
[ 5801.015565] vfio-pci 000f:01:00.0: vgaarb: VGA decodes changed: olddecodes=none,decodes=io+mem:owns=none
```

Zero kernel oopses, zero soft-lockups, zero PCIe FLR/SBR resets.

### 3.4 Pure-Omega ACPI IORT RMR Audit (`docs/evidence/iort_audit.txt`)

```text
OMEGA_IORT_AUDIT: table=/sys/firmware/acpi/tables/IORT len=3904 rev=6 nodes=68
  RMR_NODE idx=50 flags=0x00000010 remap_permitted=0 mem_ranges=3
    range[0]: base=0x0000000300000000 len=0x0000000003000000 end=0x0000000302ffffff
    range[1]: base=0x0000000280000000 len=0x0000000080000000 end=0x00000002ffffffff
    range[2]: base=0x00000000a1600000 len=0x0000000018200000 end=0x00000000b97fffff
OMEGA_IORT_AUDIT: VERDICT=NON_RELAXABLE_DIRECT_RMR_PRESENT (causes Linux iommu.c require_direct=1 -> VFIO/IOMMUFD -EINVAL)
```

Matching `/sys/kernel/iommu_groups/20/reserved_regions`:
```text
0x0000000008000000 0x00000000080fffff msi
0x00000000a1600000 0x00000000b97fffff direct
0x0000000280000000 0x0000000302ffffff direct
```

### 3.5 Pure-Omega Read-Only BAR0 Health Check (`docs/evidence/rung1_bar0_sysfs_readonly.txt`)

*(Explicitly labeled `SYSFS_RESOURCE0_READONLY_NOT_VFIO` — confirms GB20B silicon is cold, responsive, and fault-free with zero kernel GPU drivers loaded.)*

```text
OMEGA_BAR0_IDENT (SYSFS_RESOURCE0_READONLY_NOT_VFIO):
  BOOT_0=0x1bb000a1 BOOT_1=0x00000000 BOOT_42=0x1bba1000
  FWSEC_0x5e0=0x000000ff GSP_MB0=0x00000000 GSP_CPUCTL=0x00000010 FAULT_ST=0x00000000
OMEGA_BAR0_IDENT: PASS chip=GB20B boot0=0x1bb000a1 boot42=0x1bba1000 fwsec_done=1
```

## 4. Compiler Capability Audit (`omc`)

`~/canon/omega-mv/seed/out/omc` (`28fca13d...`) already implements all required VFIO/IOMMU syscalls in pure AArch64 program mode:
- `vfioctl` (keyword 228): `15204` (`GET_API_VERSION`), `15205` (`CHECK_EXTENSION`), `15206` (`SET_IOMMU` TYPE1v2=3), `15207` (`GROUP_GET_STATUS`), `15208` (`GROUP_SET_CONTAINER`), `15210` (`GROUP_GET_DEVICE_FD`), `15211` (`DEVICE_GET_INFO`), `15212` (`DEVICE_GET_REGION_INFO`), `15217` (`IOMMU_MAP_DMA`), `15218` (`IOMMU_UNMAP_DMA`).
- `vfiomap` (229) / `vfiomapw` (230): checked shared MMIO mapping with `DSB SY`-bracketed `mapget`/`mapset`.
- `eventfd` (231) + `vfioirq` (232): `15213` (`GET_IRQ_INFO`) and `15214` (`SET_IRQS`, up to 64 vectors — sufficient for GB20B's 9 MSI-X vectors).
- `pread` / `pwrite`: PCI config-space BusMaster / Memory enable on `devfd`.

No `omc` compiler extension was missing for Rungs 1–3; the sole blocker is DGX Spark's non-relaxable ACPI IORT RMR (`flags=0x00000010`) colliding with Linux `7.0.0-1019-nvidia` `drivers/iommu/iommu.c` (`dev->iommu->require_direct == 1` rejecting `group->blocking_domain` during `iommu_group_claim_dma_owner()`).

## 5. Clean Post-Run Machine State (`docs/evidence/host_env.txt`)

- `000f:01:00.0`: unbound (`NO_GPU_OR_VFIO_MOD_LOADED`), `reset_method` cleared (`[]`) prior to unbind so zero PCIe FLR/SBR occurred.
- `spark-window status`: clear.
- `~/handoffs/BOARD.md`: `CLAIM` and `RELEASE` recorded cleanly.
