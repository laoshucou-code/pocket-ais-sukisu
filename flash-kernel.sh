#!/usr/bin/env bash
# ============================================================
# RG52 mini —— 刷入 SukiSU 内核 Image（安全版：备份 → 腾空间 → 校验）
#
# 前置：adb 可用、设备已 root、kernel_build/out/Image 已就位
# 用法：bash flash-kernel.sh [--dry-run]
# ============================================================
set -uo pipefail
cd "$(dirname "$0")" || exit 1

SERIAL="${SERIAL:-70W5OQOWV4}"
NEW_IMG="out/Image"
BACKUP_DIR="/data/boot_backup"
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

export MSYS_NO_PATHCONV=1

say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[警告] %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m[错误] %s\033[0m\n' "$*"; exit 1; }
adb_() { adb -s "$SERIAL" "$@"; }

# ---------- 0. 前置检查 ----------
say "检查设备连接"
adb devices | grep -q "^${SERIAL}[[:space:]]*device$" || die "设备 $SERIAL 未连接或未授权"
adb_ shell true 2>/dev/null || die "adb shell 不可用"
adb_ shell 'id -u' | grep -q '^0$' || die "adbd 不是 root（需要 root 才能写 /mnt/boot）"

[ -f "$NEW_IMG" ] || die "找不到 $NEW_IMG，先把编译产物放到 out/ 下"

NEW_SIZE=$(stat -c %s "$NEW_IMG" 2>/dev/null || stat -f %z "$NEW_IMG")
OLD_SIZE=$(adb_ shell "stat -c %s /mnt/boot/Image" 2>/dev/null | tr -d '\r')
[ -n "$OLD_SIZE" ] || die "读不到设备上的 /mnt/boot/Image"

mb() { awk -v s="$1" 'BEGIN{printf "%.1f", s/1048576}'; }
say "大小对比"
printf '  新 Image : %s 字节 (%s MB)\n' "$NEW_SIZE" "$(mb "$NEW_SIZE")"
printf '  旧 Image : %s 字节 (%s MB)\n' "$OLD_SIZE" "$(mb "$OLD_SIZE")"

# ---------- 1. 版本串核对 ----------
say "核对新内核版本串"
VSTR=$(strings "$NEW_IMG" | grep -m1 -o 'Linux version [0-9][^ ]*' || true)
echo "  $VSTR"
case "$VSTR" in
    *5.10.226-rg52mini-ngp45ht*) ;;
    *) warn "版本串不是 5.10.226-rg52mini-ngp45ht，继续前请确认这是给本设备编的" ;;
esac

# ---------- 2. 空间核算 ----------
say "核算 /mnt/boot 空间"
AVAIL=$(adb_ shell "df /mnt/boot" | awk 'NR>1 && $4 ~ /^[0-9]+$/ {v=$4} END{print v+0}' | tr -d '\r')
echo "  当前可用: $((AVAIL/1024)) KB"
# 删旧 Image 后可腾出 OLD_SIZE（FAT 按簇对齐，保守按 0.9 折算）
NEED=$NEW_SIZE
FREED_AFTER=$((AVAIL + OLD_SIZE))
if [ "$FREED_AFTER" -lt "$NEED" ]; then
    warn "删除旧 Image 后仍不够（可用 $((FREED_AFTER/1048576)) MB < 需要 $((NEED/1048576 + 1)) MB）"
    echo "  可考虑先把 /mnt/boot/azahar 目录移到 /data 腾出约 36MB："
    echo "    adb shell 'mkdir -p /data/boot_payload && mv /mnt/boot/azahar /data/boot_payload/'"
    die "空间不足，已中止"
fi
echo "  删除旧 Image 后可用: $((FREED_AFTER/1048576)) MB，满足"

if [ "$DRY" = "1" ]; then
    say "dry-run 结束，未做任何改动"
    exit 0
fi

# ---------- 3. 备份 ----------
say "备份旧 Image 到 $BACKUP_DIR 与本地"
adb_ shell "mkdir -p $BACKUP_DIR"
if adb_ shell "[ -f $BACKUP_DIR/Image.orig ]"; then
    echo "  设备上已有备份，跳过覆盖"
else
    adb_ shell "cp /mnt/boot/Image $BACKUP_DIR/Image.orig" || die "设备端备份失败"
fi
adb_ shell "md5sum $BACKUP_DIR/Image.orig" | tr -d '\r'
adb_ pull "$BACKUP_DIR/Image.orig" ./Image.orig.bak >/dev/null 2>&1 && \
    echo "  本地副本: $(pwd)/Image.orig.bak"
OLD_MD5=$(adb_ shell "md5sum $BACKUP_DIR/Image.orig | cut -d' ' -f1" | tr -d '\r')
echo "  备份 md5: $OLD_MD5"

# ---------- 4. 腾空间 ----------
say "删除旧 Image（腾出空间）"
adb_ shell "rm -f /mnt/boot/Image" || die "删除失败"
adb_ shell "sync"

# ---------- 5. 写入 ----------
say "推送新 Image"
adb_ push "$NEW_IMG" /mnt/boot/Image || {
    warn "推送失败，立即回滚"
    adb_ shell "cp $BACKUP_DIR/Image.orig /mnt/boot/Image; sync"
    die "已回滚到旧内核"
}
adb_ shell "sync"

# ---------- 6. 校验 ----------
say "校验写入结果"
NEW_MD5_LOCAL=$(md5sum "$NEW_IMG" | cut -d' ' -f1)
NEW_MD5_DEV=$(adb_ shell "md5sum /mnt/boot/Image | cut -d' ' -f1" | tr -d '\r')
echo "  本地 md5: $NEW_MD5_LOCAL"
echo "  设备 md5: $NEW_MD5_DEV"
if [ "$NEW_MD5_LOCAL" != "$NEW_MD5_DEV" ]; then
    warn "md5 不一致，回滚"
    adb_ shell "rm -f /mnt/boot/Image; cp $BACKUP_DIR/Image.orig /mnt/boot/Image; sync"
    die "已回滚"
fi
echo "  md5 一致 OK"

bash -c "adb -s $SERIAL shell 'ls -l /mnt/boot/Image; df -h /mnt/boot'"

cat <<EOF

============================================================
刷入完成。重启生效：
    adb -s $SERIAL reboot

若起不来（但 adb 还能连）：
    adb -s $SERIAL shell "rm -f /mnt/boot/Image && cp $BACKUP_DIR/Image.orig /mnt/boot/Image && sync && reboot"

或直接运行：bash rollback-kernel.sh

完全黑屏、adb 连不上：
  1) 拔掉 TF 卡，开机进 eMMC 里的原厂 AisRock
  2) TF 卡插读卡器，用 Image.orig.bak 覆盖 FAT 分区里的 Image
  3) 插回开机
不需要 maskrom，不会变砖。
============================================================
EOF
