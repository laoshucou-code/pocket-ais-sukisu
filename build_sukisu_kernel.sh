#!/usr/bin/env bash
# ============================================================
# RG52 mini / Anbernic (Rockchip RK3562) —— SukiSU Nova 内核编译脚本
#
# 设备实测约束（决定了这里只能用 builtin）：
#   内核 5.10.226-rg52mini-ngp45ht，Rockchip BSP，非 GKI
#   CONFIG_KALLSYMS=y 但 CONFIG_KALLSYMS_ALL 未开
#   /proc/kallsyms 里 sys_call_table 命中数 = 0
#   → 加载 .ko 也无法补上 kallsyms 表，模块模式必然钩子失效
#   → 必须 CONFIG_KSU=y 编进 Image，并开启 KALLSYMS_ALL
#
# 用法：
#   ./build_sukisu_kernel.sh            # 内置模式（默认，也是唯一可用模式）
#   ./build_sukisu_kernel.sh --module   # 仅做源码一致性/CRC 验证用，功能不完整
#   ./build_sukisu_kernel.sh --cn       # 走国内镜像克隆
#   ./build_sukisu_kernel.sh --clean    # 清理 build/ 后退出
# ============================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${WORKDIR:-$SCRIPT_DIR/build}"
OUT="$SCRIPT_DIR/out"

KERNEL_REPO="https://github.com/bmdhacks/kernel_rk3562.git"
SUKISU_REPO="https://github.com/SukiSU-Nova/SukiSU-Nova.git"
SUKISU_TAG="v3.0.0"

# 国内可达的备用源
GH_PROXY="https://ghfast.top/"
SUKISU_CN="https://git.zako.shirkneko.top:20004/shirkneko/SukiSU.git"

LOCALVER="-rg52mini-ngp45ht"
ARCH=arm64
MODE="builtin"
USE_CN=0

for arg in "$@"; do
    case "$arg" in
        --builtin) MODE="builtin" ;;
        --module)  MODE="module" ;;
        --cn)      USE_CN=1 ;;
        --clean)   rm -rf "$WORK"; echo "已清理 $WORK"; exit 0 ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "未知参数: $arg"; exit 1 ;;
    esac
done

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[警告] %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m[错误] %s\033[0m\n' "$*"; exit 1; }

# ---------- 1. 依赖 ----------
log "检查依赖"
missing=()
for c in git make bc bison flex tar xz; do
    command -v "$c" >/dev/null 2>&1 || missing+=("$c")
done
if [ ${#missing[@]} -gt 0 ]; then
    echo "缺少工具: ${missing[*]}"
    echo "Debian/Ubuntu: sudo apt install -y build-essential git bc bison flex libssl-dev libelf-dev lz4 xz-utils gcc-12-aarch64-linux-gnu"
    echo "Fedora:        sudo dnf install -y git make bc bison flex openssl-devel elfutils-libelf-devel lz4 xz gcc-aarch64-linux-gnu"
    exit 1
fi

# ---------- 2. 交叉编译器 ----------
log "选择交叉编译器"
CC_BIN=""
for cand in aarch64-linux-gnu-gcc-12 aarch64-none-linux-gnu-gcc-12 aarch64-linux-gnu-gcc; do
    if command -v "$cand" >/dev/null 2>&1; then CC_BIN="$cand"; break; fi
done
[ -n "$CC_BIN" ] || die "未找到 aarch64 交叉编译器（建议装 gcc-12-aarch64-linux-gnu）"
export ARCH CROSS_COMPILE="${CC_BIN%gcc*}" CC="$CC_BIN"
echo "编译器: $CC_BIN"
echo "版本  : $("$CC_BIN" --version | head -1)"

# ---------- 3. 源码 ----------
mkdir -p "$WORK" "$OUT"
cd "$WORK"

log "获取内核源码 (bmdhacks/kernel_rk3562, 5.10.226)"
if [ ! -d kernel/.git ]; then
    if [ "$USE_CN" = "1" ]; then
        git clone --depth 1 "${GH_PROXY}${KERNEL_REPO}" kernel || git clone --depth 1 "$KERNEL_REPO" kernel
    else
        git clone --depth 1 "$KERNEL_REPO" kernel
    fi
else
    echo "已存在，跳过"
fi

log "获取 SukiSU-Nova $SUKISU_TAG"
if [ ! -d sukisu/.git ]; then
    if [ "$USE_CN" = "1" ]; then
        git clone --depth 1 --branch "$SUKISU_TAG" "$SUKISU_CN" sukisu \
            || git clone --depth 1 --branch "$SUKISU_TAG" "${GH_PROXY}${SUKISU_REPO}" sukisu \
            || git clone --depth 1 --branch "$SUKISU_TAG" "$SUKISU_REPO" sukisu
    else
        git clone --depth 1 --branch "$SUKISU_TAG" "$SUKISU_REPO" sukisu
    fi
else
    echo "已存在，跳过"
fi

# ---------- 4. 接入内核树 ----------
log "把 SukiSU 接入内核树"
cd "$WORK/kernel"
[ -d drivers ] || die "drivers/ 不存在，源码树异常"
ln -sfn "$(realpath --relative-to=drivers ../sukisu/kernel)" drivers/kernelsu
if ! grep -q 'kernelsu' drivers/Makefile; then
    printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> drivers/Makefile
fi
if ! grep -q 'drivers/kernelsu/Kconfig' drivers/Kconfig; then
    # 追加到末尾，不依赖 endmenu 位置，避免误伤
    printf '\nsource "drivers/kernelsu/Kconfig"\n' >> drivers/Kconfig
fi
echo "drivers/kernelsu -> $(readlink drivers/kernelsu)"
[ -f drivers/kernelsu/Kconfig ] || die "软链目标无效，SukiSU 目录结构不符（应为 kernel/Kconfig）"

# ---------- 5. 配置 ----------
log "写入设备原厂配置并设置关键项"
cp "$SCRIPT_DIR/configs/rg52mini_defconfig" .config

set_opt() { scripts/config --file .config "$@" || true; }
set_opt --set-str LOCALVERSION "$LOCALVER"
set_opt --disable LOCALVERSION_AUTO
set_opt --enable  KALLSYMS
set_opt --enable  KALLSYMS_ALL
set_opt --enable  KPROBES
set_opt --enable  KPROBE_EVENTS
set_opt --enable  MODULES
set_opt --enable  EXT4_FS
set_opt --disable KSU_DEBUG
set_opt --disable KPM            # KPM 影响稳定性，先不开
set_opt --enable  KSU_MANUAL_SU

if [ "$MODE" = "builtin" ]; then
    set_opt --enable KSU          # =y
else
    set_opt --module KSU          # =m
fi

make -s ARCH=$ARCH CROSS_COMPILE="$CROSS_COMPILE" CC="$CC_BIN" olddefconfig

log "配置自检"
fail=0
chk() { # chk 配置项 期望值
    local v
    v=$(grep -E "^$1=" .config | head -1 | cut -d= -f2- | tr -d '"')
    if [ "$v" = "$2" ]; then
        printf '  \033[32mOK\033[0m   %-24s = %s\n' "$1" "$v"
    else
        printf '  \033[31mFAIL\033[0m %-24s = %s (期望 %s)\n' "$1" "${v:-未设置}" "$2"
        fail=1
    fi
}
chk CONFIG_KALLSYMS        y
chk CONFIG_KALLSYMS_ALL    y
chk CONFIG_KPROBES         y
chk CONFIG_MODULES         y
chk CONFIG_EXT4_FS         y
chk CONFIG_LOCALVERSION    "$LOCALVER"
if [ "$MODE" = "builtin" ]; then chk CONFIG_KSU y; else chk CONFIG_KSU m; fi
[ "$(grep -E '^CONFIG_LOCALVERSION_AUTO=' .config | cut -d= -f2)" = "y" ] && { echo "  FAIL LOCALVERSION_AUTO 必须关闭"; fail=1; }
[ "$fail" = "0" ] || die "关键配置未达成，已中止（避免编出无效内核）"
echo "模式: $MODE"

# ---------- 6. 编译 ----------
NJOB="$(nproc 2>/dev/null || echo 4)"
log "编译 Image（-j$NJOB，这一步最久）"
make ARCH=$ARCH CROSS_COMPILE="$CROSS_COMPILE" CC="$CC_BIN" -j"$NJOB" Image

if [ "$MODE" = "builtin" ]; then
    log "校验产物"
    VSTR=$(strings arch/arm64/boot/Image | grep -m1 -o 'Linux version [0-9][^ ]*' || true)
    echo "内核版本串: ${VSTR:-未取到}"
    case "$VSTR" in
        *"5.10.226${LOCALVER}"*) echo "  版本串匹配 OK" ;;
        *) warn "版本串与期望 5.10.226${LOCALVER} 不完全一致，请人工确认" ;;
    esac
    if [ -f System.map ]; then
        if grep -qE ' [A-Za-z] sys_call_table$' System.map; then
            echo "  System.map 含 sys_call_table OK"
        else
            warn "System.map 未找到 sys_call_table，检查 KALLSYMS_ALL 是否真正生效"
        fi
        cp -f System.map "$OUT/System.map"
    fi
else
    log "编译模块"
    make ARCH=$ARCH CROSS_COMPILE="$CROSS_COMPILE" CC="$CC_BIN" -j"$NJOB" modules
    KO=$(find . -name 'kernelsu.ko' | head -1 || true)
    [ -n "$KO" ] && cp -f "$KO" "$OUT/kernelsu.ko"
fi

# ---------- 7. 收集 ----------
log "收集产物"
cp -f arch/arm64/boot/Image "$OUT/Image"
cp -f .config "$OUT/.config"
ls -lh "$OUT"

cat <<EOF

============================================================
产物目录: $OUT

$( [ "$MODE" = "builtin" ] && cat <<'EOT'
刷入步骤（产物拷回 Windows 后我这边执行，或你自己做）：

  # 1) 备份旧 Image 到 /data（boot 分区只剩 20MB，放不下第二份）
  adb shell "mkdir -p /data/boot_backup"
  adb shell "cp /mnt/boot/Image /data/boot_backup/Image.orig"

  # 2) 删旧再写新（boot 是 FAT，必须先腾空间）
  adb shell "rm -f /mnt/boot/Image"
  adb push out/Image /mnt/boot/Image
  adb shell "sync"

  # 3) 重启
  adb reboot

起不来时的回退（前提是新内核仍能起 adbd）：
  adb shell "rm -f /mnt/boot/Image && cp /data/boot_backup/Image.orig /mnt/boot/Image && sync && reboot"

完全起不来（无 adb）时：进 maskrom，用 RKDevTool 刷回官方固件。
EOT
)

$( [ "$MODE" = "module" ] && echo "  ⚠ 模块模式仅用于验证 CRC/源码一致性，功能上装不上钩子。产物: out/kernelsu.ko" )
============================================================
EOF
