#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Safe L1340-hardened VFIO bind helper for NVIDIA GB10/GB20B (000f:01:00.0).
# Enforces:
#   1) /sys/firmware/efi/efivars read-only (never touches UEFI/NVRAM/SPI)
#   2) Zero nvidia* modules loaded
#   3) ACPI IORT RMR remap_permitted=1 (NO_STRICT_RMR_FOUND)
#   4) vfio_pci loaded with disable_idle_d3=1
#   5) reset_method cleared BEFORE vfio-pci bind/open (zero FLR on open)
set -eu

BDF="000f:01:00.0"
DEV="/sys/bus/pci/devices/$BDF"

if ! mount | grep -E '/sys/firmware/efi/efivars .*\bro\b' >/dev/null 2>&1; then
    echo "bind_vfio_safe: FAIL efivarfs is not mounted ro" >&2
    exit 10
fi

if lsmod | grep -E '^nvidia' >/dev/null 2>&1; then
    echo "bind_vfio_safe: FAIL nvidia kernel module is loaded; cold-boot with nvidia blacklisted" >&2
    exit 11
fi

if grep -E '\bdirect$' /sys/kernel/iommu_groups/20/reserved_regions >/dev/null 2>&1; then
    echo "bind_vfio_safe: FAIL strict non-relaxable RMR present in IOMMU group 20 (boot IORT override initrd first)" >&2
    exit 12
fi

if [ -f /sys/module/vfio_pci/parameters/disable_idle_d3 ]; then
    d3=$(cat /sys/module/vfio_pci/parameters/disable_idle_d3)
    if [ "$d3" != "Y" ]; then
        echo "bind_vfio_safe: WARN vfio_pci already loaded with disable_idle_d3=$d3; reloading" >&2
        if [ -e "$DEV/driver" ]; then
            echo "bind_vfio_safe: FAIL $BDF already bound with disable_idle_d3=$d3; refusing hot unbind (Trap 18)" >&2
            exit 13
        fi
        sudo -n modprobe -r vfio_pci
    fi
fi

sudo -n modprobe vfio_pci disable_idle_d3=1
d3=$(cat /sys/module/vfio_pci/parameters/disable_idle_d3)
if [ "$d3" != "Y" ]; then
    echo "bind_vfio_safe: FAIL disable_idle_d3=$d3 (expected Y)" >&2
    exit 14
fi

echo "" | sudo -n tee "$DEV/reset_method" >/dev/null
rm_now=$(cat "$DEV/reset_method")
if [ -n "$rm_now" ]; then
    echo "bind_vfio_safe: FAIL reset_method='$rm_now' (expected empty)" >&2
    exit 15
fi

if [ ! -e "$DEV/driver" ]; then
    printf 'vfio-pci' | sudo -n tee "$DEV/driver_override" >/dev/null
    printf '%s' "$BDF" | sudo -n tee /sys/bus/pci/drivers/vfio-pci/bind >/dev/null
    # Re-verify reset_method stayed empty after bind
    echo "" | sudo -n tee "$DEV/reset_method" >/dev/null
fi

drv=$(basename "$(readlink -f "$DEV/driver")")
rm_after=$(cat "$DEV/reset_method")
if [ "$drv" != "vfio-pci" ] || [ -n "$rm_after" ] || [ ! -c /dev/vfio/20 ]; then
    echo "bind_vfio_safe: FAIL drv=$drv reset_method='$rm_after' /dev/vfio/20=$(ls -l /dev/vfio/20 2>&1 || true)" >&2
    exit 16
fi

echo "BIND_VFIO_SAFE: PASS bdf=$BDF drv=$drv disable_idle_d3=$d3 reset_method=<empty> group=/dev/vfio/20"
