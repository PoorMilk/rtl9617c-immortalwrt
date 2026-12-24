#!/bin/bash
#
# File name: diy-part1.sh
# Description: RTL9617C 主路由固件 DIY script part 1（在 feeds update 之前运行，cwd = openwrt 根目录）
#
# 对齐 ipq60xx-firmware 仓库风格：
#   - 主题：bootstrap / design / footstrap / 7dollar / aurora / maofan / vantage（默认 bootstrap，无 argon）
#   - 插件：OpenClash（feeds 自带）/ ttyd / Lucky / autoreboot（无磁盘类插件/工具）
#   - 螃蟹特色：rtl9617c-packages（PON / PE / QoS v2 / IPTV v2 / MultiWAN / FXS / FTTR）
#              + rtl9617c-toys（状态温度 / 客户端速率 / PON 桥接助手）
#   - 全锥型 NAT：kmod-nft-fullcone（见 configs/taurus.config + files/etc/uci-defaults/98-fullcone-ipv6）
#   - IPv6：彻底关闭
#

set -o pipefail

# 是否注入 FTTR 组件（workflow_dispatch 的 rtl9617c_fttr 开关，默认开）
ADD_FTTR="${ADD_FTTR:-true}"
# 是否注入 FXS 电话组件（workflow_dispatch 的 rtl9617c_fxs 开关，默认开）
ADD_FXS="${ADD_FXS:-true}"

echo "=========================================="
echo "拉取可选插件 (diy-part1.sh - RTL9617C)"
echo "=========================================="

# 修复 crysister/rtl9617c-immortalwrt 上游 image/Makefile 中的包名拼写错误：
# net/conntrack-tools 只产出 conntrack / conntrackd，没有名为 conntrack-tools 的包，
# 在 PER_DEVICE_ROOTFS=y 下会导致最后 apk 组装 rootfs 报 "conntrack-tools (no such package)"。
IMG_MK="target/linux/taurus/image/Makefile"
[ -f "$IMG_MK" ] || IMG_MK="target/linux/rtl9617c/image/Makefile"
if [ -f "$IMG_MK" ] && grep -qw 'conntrack-tools' "$IMG_MK"; then
  sed -i 's/\bconntrack-tools\b/conntrack/g' "$IMG_MK"
  echo "✅ 已修正 $IMG_MK 中的 conntrack-tools -> conntrack"
fi

# ---------------------------------------------------------
# 按机型硬件能力注入功能包（无 WiFi / 无电话 / 无 FTTR 的机型不带对应包）
#
# 上游 image/Makefile 已用 DEVICE_PACKAGES 把 WiFi 限定在带无线的机型；
# 这里把同样按硬件裁剪的 FXS 扩展包和 FTTR 包补进对应机型的 DEVICE_PACKAGES：
#   - FXS：仅带电话口的机型，补 kmod-sound-core / H.248 / LuCI / 中文
#   - FTTR：仅天邑 TYFZA1 四款（2.5G/4GE × FPGA/ASIC），补 openwrt-fttr + LuCI + 驱动
# 无 WiFi / 无电话 / 无 FTTR 的机型不会从全局配置继承这些包。
# 旧 fork（如 jsntit）没有汇总变量时跳过并发出 warning。
# ---------------------------------------------------------
if [ -f "$IMG_MK" ]; then
  PYTHONIOENCODING=utf-8 python3 - "$IMG_MK" <<'PY'
import re
import os
import sys

path = sys.argv[1]
s = open(path, encoding="utf-8").read()
add_fttr = os.environ.get("ADD_FTTR", "true").strip().lower() == "true"
add_fxs = os.environ.get("ADD_FXS", "true").strip().lower() == "true"

if "RTL9617C_FXS_PACKAGES :=" not in s:
    print("::warning::源码 image/Makefile 没有 RTL9617C_FXS_PACKAGES，跳过按机型功能包注入")
    sys.exit(2)

FTTR_VAR = "RTL9617C_TYFZA1_FTTR_PACKAGES"

if FTTR_VAR not in s:
    m = re.search(
        r"(?m)^RTL9617C_FXS_PACKAGES[ \t]*:=[ \t]*\\\n"
        r"[ \t]*audio-support kmod-rtl9617c-fxs rtl9617c-fxs-tools[ \t]*$",
        s,
    )
    if m:
        if add_fxs:
            replacement = (
                "RTL9617C_FXS_PACKAGES := \\\n"
                "\taudio-support kmod-sound-core kmod-rtl9617c-fxs rtl9617c-fxs-tools \\\n"
                "\trtl9617c-fxs-h248 luci-app-rtl9617c-fxs luci-i18n-rtl9617c-fxs-zh-cn\n"
            )
        else:
            replacement = "RTL9617C_FXS_PACKAGES :=\n"
        if add_fttr:
            replacement += (
                "\nRTL9617C_TYFZA1_FTTR_PACKAGES := \\\n"
                "\topenwrt-fttr luci-app-fttr kmod-tyfza1-cane-fpga\n"
            )
        s = s[:m.start()] + replacement + s[m.end():]
    elif "kmod-sound-core" not in s or "luci-app-rtl9617c-fxs" not in s:
        print("::error::RTL9617C_FXS_PACKAGES 定义与预期不符，无法注入机型功能包")
        sys.exit(1)

FTTR_DEVICES = [
    "tianyi_tyfza1_2p5g",
    "tianyi_tyfza1_4ge",
    "tianyi_tyfza1_2p5g_asic",
    "tianyi_tyfza1_4ge_asic",
]

for dev in (FTTR_DEVICES if add_fttr else []):
    start = s.find(f"define Device/{dev}\n")
    if start < 0:
        print(f"::error::image/Makefile 缺少 Device/{dev} 定义")
        sys.exit(1)
    end = s.find("\nendef", start)
    if end < 0:
        print(f"::error::image/Makefile Device/{dev} 缺少 endef")
        sys.exit(1)
    block = s[start:end]
    if FTTR_VAR in block:
        continue
    m = re.search(r"(?m)^[ \t]*DEVICE_PACKAGES[ \t]*:=[^\n]*", block)
    if not m:
        print(f"::error::image/Makefile Device/{dev} 缺少 DEVICE_PACKAGES")
        sys.exit(1)
    line = m.group(0).rstrip()
    if line.endswith("\\"):
        line = line[:-1].rstrip() + f" $({FTTR_VAR}) \\"
    else:
        line += f" $({FTTR_VAR})"
    block = block[:m.start()] + line + block[m.end():]
    s = s[:start] + block + s[end:]

# 自检：功能包分组与机型硬件能力必须一一对应，防止上游改动机型表后悄悄串台
CAPS = {
    "FXS": (
        "RTL9617C_FXS_PACKAGES",
        {
            "youhua_pt1500_h10_2p5g",
            "youhua_pt1570_h10_cu_2p5g",
            "youhua_pt1570_h10_ct_2p5g",
            "tianyi_tyfza1_2p5g",
            "tianyi_tyfza1_4ge",
            "tianyi_tyfza1_2p5g_asic",
            "tianyi_tyfza1_4ge_asic",
        },
    ),
    "WIFI": (
        "RTL9617C_WIFI_PACKAGES",
        {
            "youhua_pt1570_h10_cu_2p5g",
            "youhua_pt1570_h10_ct_2p5g",
            "tianyi_tyfza1_2p5g",
            "tianyi_tyfza1_4ge",
            "tianyi_tyfza1_2p5g_asic",
            "tianyi_tyfza1_4ge_asic",
            "tianyi_tyfca1_2p5g",
            "youhua_pt1570_r10_4ge",
        },
    ),
    "FTTR": (
        FTTR_VAR,
        set(FTTR_DEVICES) if add_fttr else set(),
    ),
}

blocks = {}
for m in re.finditer(r"(?ms)^define Device/([A-Za-z0-9_]+)\n(.*?)^endef", s):
    blocks[m.group(1)] = m.group(2)
if not blocks:
    print("::error::image/Makefile 中没有解析到任何 Device 定义")
    sys.exit(1)

for label, (var, expected) in CAPS.items():
    actual = {dev for dev, blk in blocks.items() if var in blk}
    missing = expected - actual
    extra = actual - expected
    if missing or extra:
        print(f"::error::image/Makefile {label} 机型分组与预期不符")
        if missing:
            print("::error::  缺少:", " ".join(sorted(missing)))
        if extra:
            print("::error::  多出:", " ".join(sorted(extra)))
        sys.exit(1)

open(path, "w", encoding="utf-8", newline="\n").write(s)
print(
    f"✅ 机型功能包注入完成（FXS={'on' if add_fxs else 'off'}, "
    f"FTTR={'on' if add_fttr else 'off'}），完成 WiFi/FXS/FTTR 机型分组自检"
)
PY
  rc=$?
  if [ "$rc" -eq 2 ]; then
    echo "⚠️  跳过按机型功能包注入（源码结构不同）"
  elif [ "$rc" -ne 0 ]; then
    exit 1
  fi
fi

PKG_DIR="package/custom"
mkdir -p "$PKG_DIR"

clone() {  # clone <url> <dir> [branch]
  local url="$1" dir="$2" br="$3"
  [ -d "$dir" ] && { echo "已存在，跳过: $dir"; return 0; }
  echo "--- git clone $url -> $dir ---"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" 2>&1 | tail -3
  else
    git clone --depth 1 "$url" "$dir" 2>&1 | tail -3
  fi
  if [ -d "$dir" ]; then
    echo "✅ 克隆成功: $dir"
    return 0
  fi
  echo "::error::克隆失败: $url"
  return 1
}

# ---------------------------------------------------------
# FTTR feeds（设备：天邑 TYFZA1 / RTL9617C）
#
# 1) fengUi/PonWRT-TYFZA1-FTTR：只保留 tyfza1-fttr-olt（当前默认关闭，
#    留着方便切换）。它与下面两个包都会装 luci-app-fttr.json，不能同时开；
#    其余 4 个目录要么不是独立 OpenWrt 包，要么与新 feed 同名，全部清掉。
# 2) LazuliKao/openwrt-fttr @ feat/tianyi-tyfza1：Rust 后端 + TYFZA1 FPGA 驱动
# 3) crysister/luci-app-rtl9617c-fttr @ package：配套 LuCI 控制中心
# 这两个分支正是 crysister/rtl9617c-packages 里的子模块指向版本。
# ---------------------------------------------------------
FTTR_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr-feed"
if [ ! -d "$FTTR_FEED" ]; then
  if ! clone https://github.com/fengUi/PonWRT-TYFZA1-FTTR.git "$FTTR_FEED" main; then
    echo "::error::FTTR feed 源码拉取失败"
    exit 1
  fi
fi
if [ -d "$FTTR_FEED/fttr" ]; then
  rm -rf "$FTTR_FEED/fttr/luci-app-fttr-src" \
         "$FTTR_FEED/fttr/tyfza1-fttr-ni" \
         "$FTTR_FEED/fttr/luci-app-fttr" \
         "$FTTR_FEED/fttr/openwrt-fttr"
  if ! grep -q 'src-link fttr ' feeds.conf.default; then
    echo "src-link fttr $FTTR_FEED/fttr" >> feeds.conf.default
    echo "✅ 已追加 FTTR feed: $FTTR_FEED/fttr"
  fi
  echo "   FTTR 可用包: $(find "$FTTR_FEED/fttr" -mindepth 1 -maxdepth 1 -type d -printf '%f ' 2>/dev/null)"
else
  echo "::error::$FTTR_FEED/fttr 不存在，FTTR feed 未添加"
  exit 1
fi

FTTR_CORE_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr_core-feed"
# 优先使用 crysister/openwrt-fttr（已补充 TARGET_taurus || TARGET_rtl9617c 双目标支持）
if ! clone https://github.com/crysister/openwrt-fttr.git "$FTTR_CORE_FEED" main; then
  echo "::warning::crysister/openwrt-fttr 拉取失败，回退上游 LazuliKao/openwrt-fttr 并自动补齐 TARGET_taurus 兼容"
  if ! clone https://github.com/LazuliKao/openwrt-fttr.git "$FTTR_CORE_FEED" main; then
    echo "::error::openwrt-fttr (main) 拉取失败"
    exit 1
  fi
  sed -i 's/\bTARGET_rtl9617c\b/TARGET_taurus || TARGET_rtl9617c/g' "$FTTR_CORE_FEED/fttr/Makefile"
  sed -i 's/@TARGET_rtl9617c/@(TARGET_taurus||TARGET_rtl9617c)/g' "$FTTR_CORE_FEED/tyfza1-cane-fpga/Makefile"
fi
if [ -f "$FTTR_CORE_FEED/fttr/Makefile" ] && [ -f "$FTTR_CORE_FEED/tyfza1-cane-fpga/Makefile" ]; then
  if ! grep -q 'src-link fttr_core ' feeds.conf.default; then
    echo "src-link fttr_core $FTTR_CORE_FEED" >> feeds.conf.default
    echo "✅ 已追加 FTTR core feed: $FTTR_CORE_FEED"
  fi
else
  echo "::error::openwrt-fttr 缺少 fttr/Makefile 或 tyfza1-cane-fpga/Makefile"
  exit 1
fi

FTTR_LUCI_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr_luci-feed"
if ! clone https://github.com/crysister/luci-app-rtl9617c-fttr.git "$FTTR_LUCI_FEED" package; then
  echo "::error::luci-app-rtl9617c-fttr (package) 拉取失败"
  exit 1
fi
if [ -f "$FTTR_LUCI_FEED/Makefile" ]; then
  if ! grep -q 'src-link fttr_luci ' feeds.conf.default; then
    echo "src-link fttr_luci $FTTR_LUCI_FEED" >> feeds.conf.default
    echo "✅ 已追加 FTTR LuCI feed: $FTTR_LUCI_FEED"
  fi
else
  echo "::error::$FTTR_LUCI_FEED/Makefile 不存在"
  exit 1
fi

# ---------------------------------------------------------
# ---------------------------------------------------------
# LuCI 主题（对齐 ipq60xx：只装主题包本身，不引入附带应用/插件）
#   luci-theme-bootstrap 为 LuCI 官方内置主题（feeds/luci/themes），无需克隆
# ---------------------------------------------------------
clone_theme() {  # clone_theme <包目录名> <仓库地址> <分支> [仓库内的包子目录]
  local name="$1" repo="$2" branch="$3" subdir="$4" tmp i
  tmp="$(mktemp -d)"
  for i in 1 2 3; do
    if git clone --depth 1 --single-branch -b "$branch" "$repo" "$tmp/src"; then
      break
    fi
    rm -rf "$tmp/src"
    if [ "$i" = 3 ]; then
      echo "::error::clone theme failed: $repo" >&2
      rm -rf "$tmp"
      exit 1
    fi
    sleep 3
  done
  rm -rf "$PKG_DIR/$name"
  if [ -n "$subdir" ]; then
    cp -a "$tmp/src/$subdir" "$PKG_DIR/$name"
  else
    cp -a "$tmp/src" "$PKG_DIR/$name"
  fi
  rm -rf "$PKG_DIR/$name/.git" "$tmp"
  echo "✅ 主题就绪: $name"
}

clone_theme luci-theme-design    https://github.com/0x676e67/luci-theme-design js
# design 是 Lua 模板主题（luasrc/view/themes/design/*.htm），需要 Lua 运行时桥接才能渲染
sed -i 's|^LUCI_DEPENDS:=.*|LUCI_DEPENDS:=+luci-lua-runtime +luci-compat|' "$PKG_DIR/luci-theme-design/Makefile"
clone_theme luci-theme-footstrap https://github.com/VizzleTF/luci-theme-footstrap main luci-theme-footstrap
clone_theme luci-theme-7dollar   https://github.com/itsmaiGe/luci-theme-7dollar main
# OpenWrt master 的 luci.mk 会用宿主 ucode 预编译 .ut 模板（ucode -T -c），
# 7dollar 的模板 import 了主题自带的 ucode 模块 luci.7dollar，编译期找不到该模块会直接报错。
# 像 luci.mk 对 luci.core 那样把它声明为运行时动态链接即可（luci.mk 里是 ?=，这里覆盖生效）。
if ! grep -q 'dynlink=luci\.7dollar' "$PKG_DIR/luci-theme-7dollar/Makefile"; then
  sed -i 's|^include \$(TOPDIR)/feeds/luci/luci\.mk|LUCI_UT_CFLAGS?=no-interp,dynlink=luci.core,dynlink=luci.7dollar,dynlink=digest,dynlink=log,dynlink=nl80211,dynlink=resolv,dynlink=rtnl,dynlink=ubus,dynlink=uci,dynlink=uloop\n&|' "$PKG_DIR/luci-theme-7dollar/Makefile"
fi
# 7dollar 的 menu.d 会按“当前主题是 7dollar”条件注入 admin/home、admin/clients、admin/apps 三个菜单。
# LuCI 把菜单树缓存在浏览器 sessionStorage 里，切换主题不会刷新缓存，残留的 Home/设备/Apps 在别的主题里
# 点开就会 404（Request path "admin/home" is invalid）。这里只保留“外观”页，去掉这三个条件菜单。
cat > "$PKG_DIR/luci-theme-7dollar/root/usr/share/luci/menu.d/luci-theme-7dollar.json" <<'EOF'
{
	"admin/system/appearance": {
		"title": "Appearance",
		"order": 3,
		"action": {
			"type": "view",
			"path": "7dollar/appearance"
		},
		"depends": {
			"acl": [ "luci-theme-7dollar" ]
		}
	}
}
EOF
clone_theme luci-theme-aurora    https://github.com/eamonxg/luci-theme-aurora master
clone_theme luci-theme-maofan    https://github.com/huladabang/luci-theme-maofan main packages/luci-theme-maofan
clone_theme luci-theme-vantage   https://github.com/anothaDev/luci-theme-vantage main luci-theme-vantage

# ---------------------------------------------------------
# 插件（对齐 ipq60xx：OpenClash 直接取 immortalwrt/luci feed 自带版本；
# Lucky 从上游仓库克隆；不再装 mini-diskmanager / partexp 等磁盘类插件）
# ---------------------------------------------------------

# Lucky：反向代理 + 证书申请 + DDNS（monorepo，拆出 luci-app-lucky 与 lucky）
LUCKY_TMP="$(mktemp -d)"
if git clone --depth 1 --single-branch --branch main https://github.com/sirpdboy/luci-app-lucky.git "$LUCKY_TMP/src"; then
  rm -rf "$PKG_DIR/luci-app-lucky" "$PKG_DIR/lucky"
  cp -a "$LUCKY_TMP/src/luci-app-lucky" "$PKG_DIR/luci-app-lucky"
  cp -a "$LUCKY_TMP/src/lucky" "$PKG_DIR/lucky"
  rm -rf "$PKG_DIR/luci-app-lucky/.git" "$PKG_DIR/lucky/.git"
  echo "✅ 插件就绪: luci-app-lucky + lucky"
else
  echo "::error::luci-app-lucky 拉取失败"
  rm -rf "$LUCKY_TMP"
  exit 1
fi
rm -rf "$LUCKY_TMP"

# 磁盘类插件（partexp 分区扩容 / mini-diskmanager 磁盘管理）已按主路由定位全部移除

# 自检：默认启用的插件源码必须存在，否则 defconfig 会静默剔除
for d in luci-theme-design luci-theme-footstrap luci-theme-7dollar luci-theme-aurora luci-theme-maofan luci-theme-vantage \
         luci-app-lucky lucky; do
  if [ ! -f "$PKG_DIR/$d/Makefile" ]; then
    echo "::error::$PKG_DIR/$d/Makefile 不存在，插件/主题未就绪"
    exit 1
  fi
done

echo "=========================================="
echo "diy-part1.sh 完成"
echo "=========================================="
