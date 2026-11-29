# `omega-gpu-vfio` Live Silicon Receipt — Zero-Reboot Shared-Memory `sm_121` SASS Kernel Launcher

- **Date:** `2026-11-29` (`2026-11-29T21:16Z`)
- **Host / GPU:** `spark-b87b` (`Linux 7.0.0-1019-nvidia`, `DGX OS GNU/Linux (Omega VFIO IORT Initrd M2)`, NVIDIA GB10 / `GB20B` `10de:2e12` at `000f:01:00.0`, `vfio-pci` in ARM SMMUv3 IOMMU group `20`, `0` `nvidia*` kernel modules loaded)
- **Compiler & Binaries:** Pure seeded `OM-2` (`omc` SHA-256 `28fca13d44054e26f78c33d1753fd5c005d08e9144d95985c90bd75b60885072`; zero C, zero `gcc`, zero `libc`, zero CUDA, zero custom `.ko`)
  - `omega-vfio-compute` (`162,944` bytes, SHA-256 `df7ff653585cc2f56939dab20d759859f702289d848f82c52458134da943a79e`, resident `PID 125311`)
  - `omega-vfio-launch` (`24,324` bytes, SHA-256 `f6201faaccb88b702cced3ca2b1e5a7e36217448b45950b1c02ba6796038087d`)
  - `omega-reflex-client` (`13,652` bytes, SHA-256 `8aa607328f6e6399d329220176d7566dc9272e2c4d0b0c3e64ab31f4ca5a4eda`)
- **Timing Window:** `spark-window` `20261129T211613Z-3233c8` (exclusive chip + quiet lock, `load1=5.18`, verdict: `quiet machine`)
- **GPU Scope & Fail-Closed Telemetry (2026-11-28 Audit Standard):**
  - `verdict: MICROKERNEL_SASS_PASS` (`workload_kind=axpy_grid`, `elements=1048576`, `ctas=48`, `threads_per_cta=64`, `total_threads=3072`, `code_bytes=7808`, `insns=488`, `payload_bytes=196608`, `out_bytes=49152`; plus `M16` `marker=0x16c0ffee` and `omega-reflex-client live 256` `fault_st=0`)
  - `XID_DELTA=0` (`XID0=0`, `XID1=0`, fail-closed `sudo -n dmesg`, `DMESG_BASE=1509`, `DMESG_AFTER=1520`)
  - `DMESG_FAULTS=0` (`0` SMMU/IOMMU faults, `0` FLR, `0` Secondary Bus Resets, `0` `BERT` errors)

## What Was Built & Verified

1. **Zero-Reboot `/tmp/omega_vfio_kern.shm` Dispatch Mailbox (`src/vfio_compute.om`, `src/omega_vfio_launch.om`):**
   - Extends `omega-vfio-compute 64 --reflex` with a `2 MiB` lock-free shared-memory QMD/SASS launch mailbox (`KRN_MAGIC=5714301938159472177` `"OMGVKRN1"`), a `64 x 64 KiB` (`4 MiB`) rotating fresh-ICache code ring, `256`-word (`1024 B`) `VECTOR_1D` `c[0x0]` constant-bank DMA upload (`0x358..0x398`), configurable `(n_threads, block_x, gpr_count)`, per-request unique completion marker (`0x1b000000 | (req & 0xffff)`), and `L2_FLUSH_DIRTY` before completion.
   - Eliminates `/dev/vfio/20` close/reopen cycles (`L1340` `pci_reset_bus()`) for all subsequent `.sass` kernel launches.
2. **CPU Selftests (Zero GPU Touch):**
   - `omega-vfio-compute selftest`: `OMEGA_VFIO_MULTIGIB_SELFTEST: PASS iova=0x0000001000000000 hi_va=0x0000001ffffff000 pd0s=128 neg_ctrls=3/3` (including `krn_valid`, `krn_cb0`, `qmd1` checks).
   - `omega-vfio-launch selftest`: `OMEGA_VFIO_LAUNCH_SELFTEST: PASS (grid_1024=1048576 grid_3072=1048576 neg_ctrls=2/2)`.
3. **Live Physical GB10 Execution (`omega-mv` `irsm121.om` `axpy.sass` `d5ef5851f64091cbcea58c80d8e10e22c61b97bedc6599ff97733ffbbee88954`):**

| Check | Scope | Observed Result |
|---|---|---|
| `bad-control` (`code_bytes=100`) | Fail-closed mailbox bounds control | `BAD_CONTROL PASS status=22` |
| `axpy-single` (`run 3 0 1000`) | 1 thread on physical GB10 | `SINGLE sum=2498500 trap=0 ns=4729112 fault=0x00000000` (exact match to `Sum[3*i+(2*i+1),{i,0,999}]`) |
| `axpy-grid` (`1024` threads, `7` reps) | `1,048,576` elements (`16` CTAs x `64` threads) | `GRID sum=2748777496576 trap=0 min_ns=878581 med_ns=1006133 max_ns=1398359 fault=0x00000000` |
| `axpy-grid` (`3072` threads, `7` reps) | `1,048,576` elements (`48` CTAs x `64` threads, all 48 GB10 SMs) | `GRID sum=2748777496576 trap=0 min_ns=470291 med_ns=506035 max_ns=633955 fault=0x00000000` |
| `axpy_sub.sass` (`add -> sub` mutant) | Negative control on physical GB10 (`3072` threads) | `GRID sum=549754241024 trap=0 med_ns=505874 fault=0x00000000` (`!= 2748777496576`, caught) |
| `omega-reflex-client live 256` | Co-resident 10 kHz BAR0+0xbb0090 doorbell (`MICROKERNEL_SASS_PASS`) | `p50_ns=9088 p99_ns=20240 fault_st=0 XID_DELTA=0` |

## Integrity Manifest

See `SHA256SUMS.txt` in this directory for SHA-256 digests of `src/vfio_compute.om`, `src/omega_vfio_launch.om`, `scripts/build_vfio_compute.sh`, and `RECEIPT.md`.
