# Pocket AIS (RK3562) SukiSU Nova 编译工程

**完整说明见 [README-LINUX.md](README-LINUX.md)**，这里只放结论。

## 直接下载（不用自己编）

已编译好的内核在 [Releases v3.0.0](https://github.com/laoshucou-code/pocket-ais-sukisu/releases/tag/v3.0.0)：

| 文件 | 说明 |
|---|---|
| `Image` | 内核镜像，30,660,616 字节，版本串 `5.10.226-rg52mini-ngp45ht` |
| `System.map` | 符号表，含 `sys_call_table` |
| `SHA256SUMS.txt` | 校验值 |
| `flash-kernel.sh` / `rollback-kernel.sh` | 刷入与回退脚本 |

刷入前务必确认 `sha256sum` 与 `SHA256SUMS.txt` 一致，并先备份 `/mnt/boot/Image`。

> 设备是 AISLPC **Pocket AIS**（4.5" 1024x768 / RK3562 / 2GB）。
> 内核分支名带 `rg52mini`，是姊妹机型共用的内核，属正常现象。

## 一句话

这台设备是 **非 GKI 内核**，`KALLSYMS_ALL` 没开，实测 `/proc/kallsyms` 里 `sys_call_table` 命中数为 0，
所以 **`.ko` 模块模式无效**，必须把 SukiSU 编进内核：`CONFIG_KSU=y` + `CONFIG_KALLSYMS_ALL=y`。

## 快速开始

```bash
sudo apt install -y build-essential git bc bison flex libssl-dev libelf-dev \
                    lz4 xz-utils python3 gcc-12-aarch64-linux-gnu

chmod +x build_sukisu_kernel.sh
./build_sukisu_kernel.sh          # 默认 builtin
./build_sukisu_kernel.sh --cn     # GitHub 不通时走国内源
```

产物在 `out/`：`Image`（含 SukiSU）、`System.map`、`.config`。

## 必须看到的校验输出

```
内核版本串: Linux version 5.10.226-rg52mini-ngp45ht
  System.map 含 sys_call_table OK
```

## 目录

| 路径 | 用途 |
|---|---|
| `build_sukisu_kernel.sh` | 主编译脚本（builtin / --module / --cn / --clean） |
| `configs/rg52mini_defconfig` | 设备原厂配置（从 `/proc/config.gz` 导出） |
| `README-LINUX.md` | 详细说明：依赖、风险、刷入、回退、maskrom 恢复 |
| `.github/workflows/build.yml` | 没有本地 Linux 时，用 GitHub Actions 编译 |

## 风险

`bmdhacks/kernel_rk3562` 与设备内核同为 5.10.226，但**不保证源码逐行一致**。
刷 Image 前建议先 `--module` 编一次并 `insmod` 验证符号 CRC，能对上再刷。
刷入前务必备份 `/mnt/boot/Image` 到 `/data`，并准备好 maskrom 恢复手段。
