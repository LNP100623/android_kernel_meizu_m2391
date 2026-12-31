#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

echo "::group::Integrate SukiSU Nova (LKM mode)"
rm -rf KernelSU drivers/kernelsu
git init KernelSU
git -C KernelSU remote add origin https://github.com/SukiSU-Nova/SukiSU-Nova.git
if git -C KernelSU fetch --depth 1 origin 4d2be92086794b33afad813e7e032dab99a97623; then
  git -C KernelSU checkout --detach FETCH_HEAD
else
  git -C KernelSU fetch --depth 1 origin main
  git -C KernelSU checkout --detach FETCH_HEAD
fi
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
grep -q 'kernelsu' drivers/Makefile || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> drivers/Makefile
python3 - <<'PY'
p = 'drivers/Kconfig'
s = open(p).read()
if 'drivers/kernelsu/Kconfig' not in s:
    s = s.replace('\nendmenu\n', '\nsource "drivers/kernelsu/Kconfig"\n\nendmenu\n')
    open(p, 'w').write(s)
PY
grep -q '^# CONFIG_RUST is not set' arch/arm64/configs/m2391.config || printf '\n# CONFIG_RUST is not set\n' >> arch/arm64/configs/m2391.config
grep -q '^# CONFIG_DEBUG_INFO_BTF is not set' arch/arm64/configs/m2391.config || printf '\n# CI: pahole on ubuntu-24.04 cannot encode 6.18 BTF; LKM build does not need BTF\n# CONFIG_DEBUG_INFO_BTF is not set\n' >> arch/arm64/configs/m2391.config
echo "::endgroup::"

echo "::group::Configure (KSU stays OUT of .config for LKM build)"
make ARCH=arm64 LLVM=1 O=out gki_defconfig m2391.config
./scripts/config --file out/.config -d KSU -d KSU_MANUAL_SU -d KPM || true
make ARCH=arm64 LLVM=1 O=out olddefconfig
if grep -qE '^CONFIG_KSU=' out/.config; then
  echo 'ERROR: CONFIG_KSU present in .config, refusing LKM build'
  grep -E '^CONFIG_KSU' out/.config
  exit 1
fi
grep -E '^CONFIG_(MODULES|KPROBES|KALLSYMS_ALL|MODVERSIONS|RUST|DEBUG_INFO_BTF|LTO_)' out/.config || true
echo "::endgroup::"

echo "::group::Build Image (provides vmlinux + Module.symvers)"
make ARCH=arm64 LLVM=1 O=out -j"$(nproc)" Image
if [ ! -f out/Module.symvers ] && [ -f out/vmlinux.symvers ]; then
  cp out/vmlinux.symvers out/Module.symvers
  echo "copied vmlinux.symvers -> Module.symvers"
fi
ls -lh out/arch/arm64/boot/Image out/vmlinux out/Module.symvers out/vmlinux.symvers
cp out/arch/arm64/boot/Image Image
echo "::endgroup::"

echo "::group::Build SukiSU Nova LKM kernelsu.ko"
export ARCH=arm64
export LLVM=1
# Call kbuild directly (skip SukiSU wrapper's check_symbol step).
# KBUILD_MODPOST_WARN=1: symbols not exported by the build tree (path_umount, init_mm, ...)
# stay as undefined references and are resolved at load time by the device kernel,
# which does export them (proven by the working author-supplied kernelsu.ko referencing the same set).
make -C out M="$GITHUB_WORKSPACE/KernelSU/kernel" src="$GITHUB_WORKSPACE/KernelSU/kernel" \
  CONFIG_KSU=m CONFIG_KPM=y KBUILD_MODPOST_WARN=1 -j"$(nproc)" modules
ls -lh KernelSU/kernel/kernelsu.ko
cp KernelSU/kernel/kernelsu.ko "$GITHUB_WORKSPACE/kernelsu.ko"
python3 - <<'PY'
import re
d = open('KernelSU/kernel/kernelsu.ko', 'rb').read()
m = re.search(rb'vermagic=([^\x00]+)', d)
print('vermagic:', m.group(1).decode() if m else None)
print('size:', len(d))
print('KernelSU count:', d.count(b'KernelSU'), 'com.sukisu.nova count:', d.count(b'com.sukisu.nova'))
for m2 in list(re.finditer(rb'[ -~]{0,40}KernelSU version [0-9]+[ -~]{0,40}', d))[:3]:
    print('ver:', m2.group(0))
PY
echo "::endgroup::"

echo "::group::Package LKM zip"
cd "$GITHUB_WORKSPACE"
python3 - <<'PY'
import zipfile
z = zipfile.ZipFile('SukiSU-Nova-m2391-6.18.zip', 'w', zipfile.ZIP_DEFLATED)
z.write('kernelsu.ko', 'kernelsu.ko')
z.close()
print('zip written')
PY
ls -lh SukiSU-Nova-m2391-6.18.zip kernelsu.ko
echo "::endgroup::"
