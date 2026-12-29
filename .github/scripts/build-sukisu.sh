#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

echo "::group::Integrate SukiSU Nova"
rm -rf KernelSU drivers/kernelsu
git clone --depth 1 https://github.com/SukiSU-Nova/SukiSU-Nova.git KernelSU
echo "SukiSU-Nova commit: $(git -C KernelSU rev-parse HEAD)"
ln -s ../KernelSU/kernel drivers/kernelsu
printf '\n$(info KSUDBG srctree=$(srctree) objtree=$(objtree) src=$(src) obj=$(obj) KSU_KERNEL_DIR=$(KSU_KERNEL_DIR) srckernel=$(srctree)/$(src))\n' >> KernelSU/kernel/Kbuild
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
grep -q '^# CONFIG_RUST is not set' arch/arm64/configs/m2391.config || printf '# CONFIG_RUST is not set\n' >> arch/arm64/configs/m2391.config
echo "::endgroup::"

echo "::group::Configure"
make ARCH=arm64 LLVM=1 O=out gki_defconfig m2391.config
grep -E '^CONFIG_(KSU|KSU_|KPM|KPROBES|EXT4_FS|RUST)' out/.config || true
grep -q '^CONFIG_KSU=y' out/.config
echo "::endgroup::"

echo "::group::KSU smoke debug"
make ARCH=arm64 LLVM=1 O=out -j"$(nproc)" prepare
set +e
make ARCH=arm64 LLVM=1 O=out V=1 -j"$(nproc)" M="$PWD/drivers/kernelsu" > /tmp/ksu_smoke.log 2>&1
rc=$?
set -e
echo "smoke rc=$rc"
tail -50 /tmp/ksu_smoke.log
exit 1
echo "::endgroup::"
