#!/usr/bin/env bash
# RG52 mini —— 回退到旧内核（从 /data/boot_backup/Image.orig 恢复）
# 用法：bash rollback-kernel.sh
set -uo pipefail
cd "$(dirname "$0")" || exit 1

SERIAL="${SERIAL:-70W5OQOWV4}"
BACKUP_DIR="/data/boot_backup"
export MSYS_NO_PATHCONV=1

say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m[错误] %s\033[0m\n' "$*"; exit 1; }
adb_() { adb -s "$SERIAL" "$@"; }

adb devices | grep -q "^${SERIAL}[[:space:]]*device$" || die "设备未连接（若已完全无法开机，只能走 maskrom）"

adb_ shell "[ -f $BACKUP_DIR/Image.orig ]" || die "设备上没有 $BACKUP_DIR/Image.orig"

say "确认备份文件"
adb_ shell "ls -l $BACKUP_DIR/Image.orig"

say "恢复"
adb_ shell "rm -f /mnt/boot/Image" || die "删除失败"
adb_ shell "cp $BACKUP_DIR/Image.orig /mnt/boot/Image" || die "复制失败"
adb_ shell "sync"
adb_ shell "ls -l /mnt/boot/Image; df -h /mnt/boot"

say "回退完成，重启"
adb_ reboot
