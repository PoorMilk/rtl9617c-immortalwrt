#!/usr/bin/env bash
# ---------------------------------------------------------
# 将 workflow_dispatch 选择的可选插件 / 额外 package 写入 OpenWrt .config
#
# 由 openwrt-builder.yml 在 Load custom configuration 之后、
# 「强制目标平台与机型 / make defconfig」之前调用（cwd = openwrt）。
#
# 环境变量：
#   OPT_RTL9617C_PON / OPT_RTL9617C_PE / OPT_RTL9617C_QOS_V2 /
#   OPT_RTL9617C_QOS_V1 / OPT_RTL9617C_IPTV_V2 / OPT_RTL9617C_MULTIWAN /
#   OPT_RTL9617C_STATUS_TEMP / OPT_RTL9617C_TOYS
#       true | false（PON/PE/QoS-v2/IPTV/状态挂件/toys 默认 true，QoS-v1/MultiWAN 默认 false）
#   OPT_OPENCLASH / OPT_LUCKY
#       true | false（默认 true，对齐 ipq60xx 插件组合）
#   EXTRA_PACKAGES
#       空格 / 逗号分隔的额外 package 名
#   OPTIONAL_PACKAGES_FILE
#       本次追加的包名清单（默认 $RUNNER_TEMP/optional-packages.txt），
#       供 defconfig 之后的自动校验使用
# ---------------------------------------------------------
set -euo pipefail

CONFIG="${1:-.config}"
if [ ! -f "$CONFIG" ]; then
  echo "::error::$CONFIG 不存在，无法应用可选包"
  exit 1
fi

OUT="${OPTIONAL_PACKAGES_FILE:-${RUNNER_TEMP:-/tmp}/optional-packages.txt}"
: > "$OUT"

enable_pkg() {
  local pkg="$1"
  case "$pkg" in
    ''|[-+.]*|*[!A-Za-z0-9._+-]*)
      echo "::error::非法 package 名: '$pkg'"
      exit 1
      ;;
  esac
  sed -i "/^# CONFIG_PACKAGE_${pkg} is not set\$/d; /^CONFIG_PACKAGE_${pkg}=/d" "$CONFIG"
  echo "CONFIG_PACKAGE_${pkg}=y" >> "$CONFIG"
  printf '%s\n' "$pkg" >> "$OUT"
  echo "  + $pkg"
}

disable_pkg() {
  local pkg="$1"
  sed -i "/^CONFIG_PACKAGE_${pkg}=/d; /^# CONFIG_PACKAGE_${pkg} is not set\$/d" "$CONFIG"
  echo "# CONFIG_PACKAGE_${pkg} is not set" >> "$CONFIG"
  echo "  - $pkg"
}

echo "=========================================="
echo "应用可选插件 / 额外软件包"
echo "=========================================="

# ---------------------------------------------------------
# rtl9617c-packages 组件（PON / PE / QoS / IPTV / MultiWAN / 状态挂件）
# ---------------------------------------------------------
if [ "${OPT_RTL9617C_QOS_V1:-false}" = "true" ] && [ "${OPT_RTL9617C_QOS_V2:-true}" = "true" ]; then
  echo "::error::rtl9617c_qos_v1 与 rtl9617c_qos_v2 互斥，请只勾选其中一个"
  exit 1
fi

if [ "${OPT_RTL9617C_STATUS_TEMP:-true}" = "true" ] && [ "${OPT_RTL9617C_PON:-true}" != "true" ]; then
  echo "::error::rtl9617c_status_temp 依赖 rtl9617c_pon，请同时勾选 PON 组件"
  exit 1
fi

if [ "${OPT_RTL9617C_PON:-true}" = "true" ]; then
  echo "--- 9617c 组件: PON 控制套件 ---"
  enable_pkg rtl9617c-pon-control
  enable_pkg luci-app-rtl9617c-pon
  enable_pkg luci-i18n-rtl9617c-pon-zh-cn
fi

if [ "${OPT_RTL9617C_PE:-true}" = "true" ]; then
  echo "--- 9617c 组件: PE 协处理器 ---"
  enable_pkg rtl9617c-pe-offload
  enable_pkg luci-app-rtl9617c-pe
  enable_pkg luci-i18n-rtl9617c-pe-zh-cn
fi

if [ "${OPT_RTL9617C_QOS_V2:-true}" = "true" ]; then
  echo "--- 9617c 组件: QoS v2 ---"
  enable_pkg luci-app-rtl9617c-qos-v2
  enable_pkg luci-i18n-rtl9617c-qos-v2-zh-cn
fi

if [ "${OPT_RTL9617C_QOS_V1:-false}" = "true" ]; then
  echo "--- 9617c 组件: QoS v1（旧版）---"
  enable_pkg luci-app-rtl9617c-qos
  enable_pkg luci-i18n-rtl9617c-qos-zh-cn
fi

if [ "${OPT_RTL9617C_IPTV_V2:-true}" = "true" ]; then
  echo "--- 9617c 组件: IPTV v2（不编 udpxy / msd_lite / rtp2httpd 外部代理）---"
  enable_pkg luci-app-rtl9617c-iptv-v2
  enable_pkg luci-i18n-rtl9617c-iptv-v2-zh-cn
  # 三个可选外部代理后端默认是 y（会拉进 udpxy / msd_lite / rtp2httpd），
  # 本固件只用包内自带的 rtl9617c-iptv-msd，统一显式关闭
  disable_pkg luci-app-rtl9617c-iptv-v2_WITH_UDPXY
  disable_pkg luci-app-rtl9617c-iptv-v2_WITH_MSD_LITE
  disable_pkg luci-app-rtl9617c-iptv-v2_WITH_RTP2HTTPD
fi

if [ "${OPT_RTL9617C_MULTIWAN:-false}" = "true" ]; then
  echo "--- 9617c 组件: 多宽带业务总控 ---"
  enable_pkg rtl9617c-mwan-tcn
  enable_pkg luci-app-rtl9617c-multiwan
  enable_pkg luci-i18n-rtl9617c-multiwan-zh-cn
fi

if [ "${OPT_RTL9617C_STATUS_TEMP:-true}" = "true" ]; then
  echo "--- 9617c 组件: 状态页温度挂件 ---"
  enable_pkg luci-app-rtl9617c-status-temp
fi

if [ "${OPT_RTL9617C_TOYS:-true}" = "true" ]; then
  echo "--- 9617c 组件: toys 小挂件（客户端速率 / PON 桥接助手）---"
  enable_pkg luci-app-rtl9617c-client-stats
  enable_pkg luci-app-rtl9617c-pon-bridge
fi

if [ "${OPT_OPENCLASH:-true}" = "true" ]; then
  echo "--- 插件: OpenClash（对齐 ipq60xx）---"
  enable_pkg luci-app-openclash
  # OpenClash 硬依赖 dnsmasq-full，与基础配置中的 dnsmasq 互斥
  enable_pkg dnsmasq-full
  disable_pkg dnsmasq
fi

if [ "${OPT_LUCKY:-true}" = "true" ]; then
  echo "--- 插件: Lucky（对齐 ipq60xx）---"
  enable_pkg luci-app-lucky
  enable_pkg luci-i18n-lucky-zh-cn
fi

if [ -n "${EXTRA_PACKAGES:-}" ]; then
  echo "--- 额外 package: ${EXTRA_PACKAGES} ---"
  set -f
  for pkg in $(printf '%s' "$EXTRA_PACKAGES" | tr ',;\t\r\n' '     '); do
    [ -z "$pkg" ] && continue
    enable_pkg "$pkg"
  done
  set +f
fi

sort -u "$OUT" -o "$OUT"
echo "本次可选包: $(tr '\n' ' ' < "$OUT")"
