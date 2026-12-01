# Pocket AIS (RK3562) SukiSU Nova 内核 —— 本地 Linux 编译说明

> 设备：AISLPC **Pocket AIS** / RK3562 / 4.5" 1024x768 / 2GB RAM
> 系统：Android 14 GSI (`tdgsi_arm64_ab`)，**装在 TF 卡上**（mmcblk1，119GB）
> eMMC：3.7GB，保留原厂 AisRock，未改动
> 现内核：`5.10.226-rg52mini-ngp45ht`，Rockchip BSP，**非 GKI**
> DTB：`/mnt/boot/rk3562-ngp45ht.dtb`（compatible = `rockchip,rk3562-evb1-lp4x-v10`）
>
> 注：内核分支名带 `rg52mini`（同 SoC 的姊妹机型共用内核），但本机是 Pocket AIS。
> 只替换 `Image`、不动 dtb，硬件适配不受影响。

---

## 先说结论：只能编进内核（builtin），不能用模块

设备实测证据：

```
CONFIG_KALLSYMS=y          # 有
CONFIG_KALLSYMS_ALL        # 没有
CONFIG_MODVERSIONS=y
CONFIG_KPROBES=y           # 有，KSU 的依赖满足
CONFIG_EXT4_FS=y           # 有
CONFIG_LOCALVERSION="-rg52mini"   # 实机版本串是 -rg52mini-ngp45ht

/proc/kallsyms 里 sys_call_table 命中数 = 0
```

`kallsyms` 表是**编译内核时固化**的，`insmod` 一个 `.ko` 根本改不了它。
所以模块模式下 SukiSU 依然拿不到 `sys_call_table`，钩子装不上，
症状会和现在 KernelSU Next 的 `sys_call_table=0x0` 完全一样。

SukiSU 官方也写明：

> Non-GKI / old kernels (3.0+) → **Compile the kernel manually**
> Non-GKI devices additionally require `CONFIG_KALLSYMS=y` and `CONFIG_KALLSYMS_ALL=y`

**因此本脚本默认就是 builtin，`--module` 只留作验源码一致性用。**

---

## 一、环境要求

- x86_64 Linux（物理机 / 虚拟机 / WSL2 均可）
- 磁盘 ≥ 25 GB
- 内存 ≥ 4 GB
- **gcc 12**：设备内核是 Buildroot `aarch64-linux-gcc.br_real 12.3.0` 编的。
  gcc 13/14 编 5.10 老内核容易报错，脚本优先选 `aarch64-linux-gnu-gcc-12`。

```bash
# Debian / Ubuntu
sudo apt update
sudo apt install -y build-essential git bc bison flex libssl-dev libelf-dev \
                    lz4 xz-utils python3 gcc-12-aarch64-linux-gnu

# Fedora
sudo dnf install -y git make bc bison flex openssl-devel elfutils-libelf-devel \
                    lz4 xz python3 gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu

# Arch
sudo pacman -S --needed base-devel git bc bison flex openssl libelf lz4 xz python \
                       aarch64-linux-gnu-gcc
```

---

## 二、编译

把整个目录拷到 Linux，然后：

```bash
chmod +x build_sukisu_kernel.sh
./build_sukisu_kernel.sh          # builtin，默认
```

GitHub 不通时（本机实测 SSL 握手失败）：

```bash
./build_sukisu_kernel.sh --cn     # 走 ghfast.top 代理 + zako 国内源
```

中途失败重来：

```bash
./build_sukisu_kernel.sh --clean && ./build_sukisu_kernel.sh
```

### 脚本做了什么

1. clone 内核源码 `bmdhacks/kernel_rk3562`（Makefile 确认为 `5.10.226`，`EXTRAVERSION` 为空）
2. clone `SukiSU-Nova/SukiSU-Nova` `v3.0.0`
3. `sukisu/kernel` 软链到 `drivers/kernelsu`，并追加 `drivers/Makefile`、`drivers/Kconfig`
4. 用设备原厂配置 `configs/rg52mini_defconfig`（从 `/proc/config.gz` 导出）作为 `.config`
5. 关键项：
   - `CONFIG_LOCALVERSION="-rg52mini-ngp45ht"` → 版本串与设备一致
   - `CONFIG_LOCALVERSION_AUTO` 关闭 → 防止追加 `-gxxxxx`
   - `CONFIG_KALLSYMS_ALL=y` → 补齐 `sys_call_table`（本次核心目标）
   - `CONFIG_KSU=y` → 编进内核
   - `CONFIG_KSU_MANUAL_SU=y` → 非 GKI 的手动 su 模式
   - `CONFIG_KPM=n` → KPM 影响稳定性，先不开
6. **配置自检**：任何一项不达标直接中止，不浪费一小时编译
7. `make Image`

### 自检应该长这样

```
  OK   CONFIG_KALLSYMS        = y
  OK   CONFIG_KALLSYMS_ALL    = y
  OK   CONFIG_KPROBES         = y
  OK   CONFIG_MODULES         = y
  OK   CONFIG_EXT4_FS         = y
  OK   CONFIG_LOCALVERSION    = -rg52mini-ngp45ht
  OK   CONFIG_KSU             = y
```

---

## 三、产物

`out/` 目录：

| 文件 | 说明 |
|---|---|
| `Image` | 完整内核，**含 SukiSU**，要替换 `/mnt/boot/Image` |
| `System.map` | 符号表，用于核对 `sys_call_table` |
| `.config` | 实际生效配置 |

脚本末尾会打印版本串和 `System.map` 校验结果：

```
内核版本串: Linux version 5.10.226-rg52mini-ngp45ht
  System.map 含 sys_call_table OK
```

**这两行都要看到，才算编对。**

---

## 四、刷入 —— 注意 boot 分区只有 20MB 余量

`/mnt/boot` 共 97MB，已用 77MB，**只剩 20MB**。而 Image 是 30MB，新内核还会略大。

分区里最占地方的是：

```
/mnt/boot/azahar/libazahar-nano-core.so   37.9 MB
/mnt/boot/Image                           30.1 MB（size 30,136,328）
/mnt/boot/initrd.zst                      11.0 MB
```

**所以不能直接放两个 Image，必须先删旧的再写新的。**

正确顺序（我在设备侧执行，或你照做）：

```bash
# 1) 先把旧 Image 备份到 /data（101GB 空闲，随便放）
adb shell "mkdir -p /data/boot_backup"
adb shell "cp /mnt/boot/Image /data/boot_backup/Image.orig"

# 2) 删旧 Image 腾出 30MB
adb shell "rm -f /mnt/boot/Image"

# 3) 写入新 Image
adb push out/Image /mnt/boot/Image
adb shell "sync"

# 4) 重启
adb reboot
```

写入过程**不要断电**。中间态（旧已删、新未写完）是最脆弱的窗口。

---

## 五、回退

### 情况 A：新内核能起来，但 SukiSU 有问题

```bash
adb shell "rm -f /mnt/boot/Image && cp /data/boot_backup/Image.orig /mnt/boot/Image && sync && reboot"
```

### 情况 B：新内核起不来，但 adbd 还活着

同上，adb 能连就能救。

### 情况 C：完全黑屏、adb 也连不上

**不会变砖。** Android 整个装在 TF 卡上，eMMC 里还有原厂 AisRock：

1. **拔掉 TF 卡**，开机 → 进 eMMC 的 AisRock（原厂系统，完好）
2. 把 TF 卡插读卡器 → 打开 FAT 分区（`A96B-415C`）→ 用 `Image.orig.bak` 覆盖 `Image`
3. 插回 TF 卡，开机

不需要 maskrom，不需要 RKDevTool，不需要重刷固件。

---

## 六、风险提示（必须看）

1. **源码一致性风险**：`bmdhacks/kernel_rk3562` 版本号与设备一致（5.10.226），
   但不保证和 GammaOS 实际构建的那份源码**逐行相同**。GammaOS 可能加了私有补丁。
   若差异涉及驱动/DTB，新内核可能起不来。这是本次最大的不确定项。

2. **降低风险的办法**：先跑一次 `--module`，把 `kernelsu.ko` `insmod` 进去。
   - 报 `disagrees about version of symbol` → 源码/配置与设备不一致，**别刷 Image**
   - 能加载（哪怕功能不全）→ 说明 CRC 对得上，源码基本一致，可以放心刷 Image

3. **管理器版本要配套**：内核 v3.0.0 对应 SukiSU 管理器 35000 左右。
   刷完内核再装管理器，版本不匹配会提示「未安装」。

4. **刷内核前，先清掉现在这套 KernelSU Next 的用户态补丁**，否则会互相干扰：
   - `setprop wrap.com.rifsxd.ksunext ""`（清空）
   - `/data/adb/ksuwrap-boot.sh` 改名停用
   - `/vendor/etc/init/lights-rockchip.rc` 里那段 `ksuwrap_boot` 可以留着（脚本不存在时会失败但不影响启动），或 truncate 回退

---

## 七、常见问题

**Q: `git clone` 卡住 / SSL 错误**
用 `--cn`。仍不行就手动把两个仓库下载成 zip 解压到 `build/kernel`、`build/sukisu`，脚本会跳过 clone。

**Q: 编译报 `unknown type name 'xxx'` 一堆错**
gcc 版本太新。装 gcc-12 并确保 `aarch64-linux-gnu-gcc-12` 在 PATH 里。

**Q: 编出来 Image 超过 50MB**
不太可能（KALLSYMS_ALL 只增加几百 KB）。若真发生，说明配置被 olddefconfig 改动了，把 `out/.config` 发我核对。

**Q: 一定要重编吗？现在 KernelSU Next 不是能用吗**
能用，靠的是用户态 fd 注入 + wrap 那套绕过方案（管理器不会常驻、没有官方授权界面）。
换成 SukiSU 是想拿到完整的管理器体验，代价就是必须重编内核。
