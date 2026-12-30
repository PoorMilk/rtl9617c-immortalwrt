# RTL9617C · Taurus ImmortalWrt

Realtek Taurus（RTL9617C / RTL9615C / RTL9607DM）平台的 ImmortalWrt 固件，基于 ImmortalWrt master（Linux 6.18），fork 自 [crysister/rtl9617c-immortalwrt](https://github.com/crysister/rtl9617c-immortalwrt)。

本仓库是个人自用分支：只编三款机型，按**主路由**定位裁剪插件，由 GitHub Actions 云编译后发布到 Release。

## 机型

| 机型 | Profile | 硬件 |
| :--- | :--- | :--- |
| 友华 PT1500-H01 2.5G | `youhua_pt1500_h01_2p5g` | 1× 2.5G + 3× 1G，10G PON |
| 天邑 TYFZA1 2.5G | `tianyi_tyfza1_2p5g` | 1× 2.5G + 3× 1G，10G PON，RTL8852CE + RTL8192XBE Wi-Fi 6，FXS，FTTR FPGA |
| 天邑 TYFCA1 2.5G | `tianyi_tyfca1_2p5g` | 1× 2.5G + 1× 1G，GPON / EPON，RTL8852CE + RTL8192XBE Wi-Fi 6 |

三款均为 256 MiB SPI-NAND，闪存布局一致（见下方「闪存与升级」）。上游 target 还支持 PT1500-H10、PT1570-H10、TYFZA1 4GE / ASIC 等机型，本仓库的 workflow 只放开了上面三款。

## 固件内容

- **主题**：只装 **MaoFan**（[huladabang/luci-theme-maofan](https://github.com/huladabang/luci-theme-maofan)：`luci-theme-maofan` + `luci-app-maofan` + `maofan-data` + `maofan-stun`，ucode 模板），`luci-light` 集合对 bootstrap 的依赖已替换为 maofan；bootstrap / design / argon / footstrap / 7dollar / aurora / vantage 等其他主题全部不编。
- **插件**：OpenClash（用 `dnsmasq-full`）、Lucky、autoreboot，不装任何磁盘类插件；ttyd（本固件 1.7.7-r1 启动即退出，不可用）不编；UPnP 在动态公网 IPv4 主路由下用不到，不编。
- **转发**：`kmod-nft-fullcone` + firewall4 `fullcone`（UDP 全锥，IPv6 侧保持关闭），BBR、nft-tproxy 随 `configs/release.config` 合并进来；WireGuard、SQM(CAKE)（只有内核模块、无 LuCI 入口且用不上）不编。
- **IPTV**：用 `rtl9617c-packages` 的 `luci-app-rtl9617c-iptv-v2`，只用包内自带的 `rtl9617c-iptv-msd`，不编 udpxy / msd_lite / rtp2httpd 等外部代理。
- **IPv6**：彻底关闭 —— 不编 `odhcp6c` / `odhcpd-ipv6only` / `ip6tables`，开机由 `sysctl.d/99-disable-ipv6.conf` 禁用，并删掉 ULA 前缀。
- **螃蟹套件**：`rtl9617c-packages` 的 PON 控制、PE 协处理器、QoS v2、IPTV v2、状态页温度与 toys 小挂件；天邑 TYFZA1 额外带 FTTR（`openwrt-fttr` + `luci-app-fttr` + `tyfza1-cane-fpga`）与 FXS（`kmod-rtl9617c-fxs` + H.248 + LuCI）。
- **默认值**：时区 `Asia/Shanghai`，LAN `192.168.1.1`，root 无密码，主机名与版本号保持上游原样。

## 产物与下载

每次构建在 Release 里放 6 个文件，取最新一份（保留最近 6 个 Release）：

| 文件 | 用途 |
| :--- | :--- |
| `rtl9617c-<profile>-initramfs.itb` | 内存引导镜像，首次刷机 / 变砖恢复用 |
| `rtl9617c-<profile>-sysupgrade.itb` | 写闪存的正式固件 |

## 刷机

> 原厂系统不认这里的固件格式，**不能**直接在原厂 LuCI 里升级。第一次必须走串口 + U-Boot。

1. 先确认机型和 profile 对得上：`cat /tmp/sysinfo/board_name`。
2. 首次刷机：U-Boot 下用 TFTP 把 `initramfs.itb` 加载到内存并 `bootm` 启动（此时还没写闪存，断电即回原厂）。
3. 进系统后核对网口、光口注册、Wi-Fi，再写闪存：
   ```bash
   sysupgrade -n /tmp/rtl9617c-<profile>-sysupgrade.itb
   ```
4. 已经是本固件的，之后可直接 LuCI → 系统 → 备份/升级，或 `sysupgrade -n <itb>`。
5. 恢复：重新 TFTP 引导 initramfs；或刷回事先备份的原厂 `fit` 卷内容。

### 闪存与升级

| 分区 | 偏移 | 大小 | 说明 |
| :--- | :--- | :--- | :--- |
| `boot` | `0x0` | 2 MiB | U-Boot，只读 |
| `env` / `env2` | `0x280000` / `0x2c0000` | 256 KiB × 2 | U-Boot 环境，只读 |
| `static_conf` | `0x300000` | 256 KiB | 只读 |
| `ubi_device` | `0x340000` | 245.75 MiB | UBI：`fit` 卷放固件，`factory` 卷放 MAC / SN / 光模块与 Wi-Fi 校准 |

升级用 `fitblk` 只覆盖 `fit` 卷，`boot` / `env` / `static_conf` 和 `factory` 校准卷都不会被碰；`sysupgrade -T` 可先校验镜像元数据。

## 云编译

- **定时**：每周五 18:00 UTC（周六 02:00 CST）自动编三款。
- **手动**：Actions → `RTL9617C Firmware` → Run workflow，可选单机型、开关各插件 / 组件、填额外包。
- **流程**：`diy-part1.sh`（修上游 `conntrack-tools` 包名、按机型注入 FXS / FTTR 包并自检机型分组、拉 maofan 主题套件与 Lucky、追加 FTTR 相关 feeds）→ `feeds update/install` → `diy-part2.sh`（时区、主题依赖替换、校验 `files/www/iptv.m3u8`）→ `apply-extra-packages.sh`（按开关写 `.config`）→ 锁定单机型并 `defconfig` → 编译 → 校验关键包 → 发布 Release。

## 本地编译

需要额外装 `clang` / `lld`（编 PE 协处理器的 MIPS 固件）和 Rust（OMCI 控制程序与 FTTR 后端）。顺序和 workflow 一致：

```bash
./diy-part1.sh
./scripts/feeds update -a && ./scripts/feeds install -a
cp configs/taurus.config .config
./diy-part2.sh
# 追加你要的包，然后锁定机型
echo 'CONFIG_TARGET_taurus=y
CONFIG_TARGET_taurus_generic=y
CONFIG_TARGET_DEVICE_taurus_generic_DEVICE_tianyi_tyfza1_2p5g=y
CONFIG_TARGET_DEVICE_PACKAGES_taurus_generic_DEVICE_tianyi_tyfza1_2p5g=""' >> .config
make defconfig && make -j$(nproc)
```

产物在 `bin/targets/taurus/generic/`。

## 目录

| 路径 | 内容 |
| :--- | :--- |
| `target/linux/taurus/` | target 本体：DTS、`files-6.18` 驱动、`patches-6.18`、`image/Makefile`、升级脚本 |
| `configs/taurus.config` | 主路由固件配置（seed config，配合 `make defconfig`） |
| `configs/release.config` | 追加的转发 / 全锥 / BBR 精简包 |
| `files/` | 进 rootfs 的覆盖文件（IPv6 关闭、全锥 NAT、默认主题、IPTV 列表） |
| `diy-part1.sh` / `diy-part2.sh` | 构建前后处理脚本 |
| `.github/workflows/openwrt-builder.yml` | 云编译与发布 |

## 许可

GPL-2.0-only，与上游一致。
