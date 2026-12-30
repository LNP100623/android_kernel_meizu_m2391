#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

echo "::group::Integrate SukiSU Nova"
rm -rf KernelSU drivers/kernelsu
git clone --depth 1 https://github.com/SukiSU-Nova/SukiSU-Nova.git KernelSU
echo "SukiSU-Nova commit: $(git -C KernelSU rev-parse HEAD)"
ln -s ../KernelSU/kernel drivers/kernelsu
python3 - <<'PY'
p = 'KernelSU/kernel/Kbuild'
s = open(p).read()
old = 'ccflags-y += -I$(KSU_KERNEL_DIR) -I$(KSU_KERNEL_DIR)/include'
new = 'KSU_KERNEL_DIR := $(src)\n' + old
if new not in s:
    assert old in s
    s = s.replace(old, new, 1)
    open(p, 'w').write(s)
print('Kbuild patched for 6.18 src=../drivers/kernelsu')
PY
grep -n -B1 -A1 'KSU_KERNEL_DIR := \$(src)$' KernelSU/kernel/Kbuild | head -10
ls drivers/kernelsu/include/uapi | head
grep -q 'kernelsu' drivers/Makefile || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> drivers/Makefile
python3 - <<'PY'
p = 'drivers/Kconfig'
s = open(p).read()
if 'drivers/kernelsu/Kconfig' not in s:
    s = s.replace('\nendmenu\n', '\nsource "drivers/kernelsu/Kconfig"\n\nendmenu\n')
    open(p, 'w').write(s)
PY
grep -q '^CONFIG_KSU=y' arch/arm64/configs/m2391.config || printf '\n# SukiSU Nova built-in root\nCONFIG_KSU=y\n' >> arch/arm64/configs/m2391.config
grep -q '^# CONFIG_RUST is not set' arch/arm64/configs/m2391.config || printf '\n# CONFIG_RUST is not set\n' >> arch/arm64/configs/m2391.config
grep -q '^# CONFIG_DEBUG_INFO_BTF is not set' arch/arm64/configs/m2391.config || printf '\n# CI: pahole on ubuntu-24.04 cannot encode 6.18 BTF (percpu limit), SukiSU built-in does not need BTF\n# CONFIG_DEBUG_INFO_BTF is not set\n' >> arch/arm64/configs/m2391.config
echo "::endgroup::"

echo "::group::Configure"
make ARCH=arm64 LLVM=1 O=out gki_defconfig m2391.config
grep -E '^CONFIG_(KSU|KSU_|KPM|KPROBES|EXT4_FS|RUST|DEBUG_INFO_BTF)' out/.config || true
grep -q '^CONFIG_KSU=y' out/.config
echo "::endgroup::"

echo "::group::Smoke build kernelsu objects"
make ARCH=arm64 LLVM=1 O=out -j"$(nproc)" prepare
make ARCH=arm64 LLVM=1 O=out -j"$(nproc)" \
  drivers/kernelsu/core/init.o \
  drivers/kernelsu/policy/allowlist.o \
  drivers/kernelsu/feature/kernel_umount.o \
  drivers/kernelsu/feature/mount_hide.o \
  drivers/kernelsu/extension/extension.o
echo "SukiSU smoke build OK"
echo "::endgroup::"

echo "::group::Build Image"
make ARCH=arm64 LLVM=1 O=out -j"$(nproc)" Image
ls -lh out/arch/arm64/boot/Image
cp out/arch/arm64/boot/Image Image
echo "::endgroup::"

echo "::group::AnyKernel3"
rm -rf /tmp/ak3
git clone --depth 1 https://github.com/osm0sis/AnyKernel3.git /tmp/ak3
cp Image /tmp/ak3/Image
cat > /tmp/ak3/anykernel.sh <<'AKSH'
### AnyKernel3 Ramdisk Mod Script
properties() { '
kernel.string=SukiSU Nova v3.0.1 built-in kernel for MEIZU 20 Pro (m2391) Linux 6.18
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=m2391
device.name2=meizu20Pro
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

BLOCK=boot;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

. tools/ak3-core.sh;

split_boot;
flash_boot;
AKSH
(cd /tmp/ak3 && zip -r9 "$GITHUB_WORKSPACE/SukiSU-Nova-m2391-6.18.zip" . -x '.git*')
ls -lh SukiSU-Nova-m2391-6.18.zip
echo "::endgroup::"
