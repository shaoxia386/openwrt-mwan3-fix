#!/bin/sh
# ============================================================================
# openwrt-mwan3-fix —— 一键在 OpenWrt 24.10 上装好 mwan3
#
# 用法（在路由器上跑）：
#   sh install.sh              # 完整安装
#   sh install.sh --check      # 只检查环境，不改动
#   sh install.sh --force      # 跳过版本检查
#
# 前置：本脚本与 pkgs/ 目录需一起上传到路由器（如 /tmp/openwrt-mwan3-fix/）
# ============================================================================
set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
PKG_DIR="$SCRIPT_DIR/pkgs"
KMOD_DIR="$PKG_DIR/kmods"
CHECK_ONLY=0
FORCE=0

for arg in "$@"; do
    case "$arg" in
        --check) CHECK_ONLY=1 ;;
        --force) FORCE=1 ;;
    esac
done

say()  { echo "==> $*"; }
warn() { echo "!!! $*"; }
die()  { echo "XXX $*"; exit 1; }

# ---------------------------------------------------------------- 环境检测
say "检测环境……"
[ -f /etc/openwrt_release ] || die "这不是 OpenWrt"
. /etc/openwrt_release

ARCH=$(grep 'DISTRIB_ARCH' /etc/openwrt_release | cut -d"'" -f2)
KREL=$(uname -r)
say "  OpenWrt : $DISTRIB_RELEASE ($DISTRIB_REVISION)"
say "  架构    : $ARCH"
say "  内核    : $KREL"

case "$DISTRIB_RELEASE" in
    24.10*) : ;;
    *)
        if [ "$FORCE" = "0" ]; then
            warn "本脚本针对 24.10.x 编写，当前是 $DISTRIB_RELEASE"
            warn "如确认要继续，加 --force"
            exit 1
        fi
        ;;
esac

case "$ARCH" in
    aarch64_cortex-a53) : ;;
    *)
        if [ "$FORCE" = "0" ]; then
            warn "预编译包只提供 aarch64_cortex-a53，当前是 $ARCH"
            warn "其他架构请用 scripts/build.sh 自行编译，或加 --force 跳过此检查"
            exit 1
        fi
        ;;
esac

# 已装就跳过
if opkg list-installed 2>/dev/null | grep -q '^mwan3 '; then
    say "mwan3 已安装："
    opkg list-installed | grep '^mwan3 '
    say "无需重复安装。如需重装，先 opkg remove mwan3"
    exit 0
fi

if [ "$CHECK_ONLY" = "1" ]; then
    say "--check 模式，环境检查通过，未做任何改动"
    exit 0
fi

# ---------------------------------------------------------------- 部署文件
say "部署 iptables / ipset / ip-tiny ……"

# 1) 二进制与库
if [ -d "$PKG_DIR/rootfs" ]; then
    ( cd "$PKG_DIR/rootfs" && tar cf - . ) | ( cd / && tar xf - )
    say "  文件已解压到 /"
else
    warn "找不到 $PKG_DIR/rootfs，跳过文件部署"
fi

# 2) 内核模块（必须匹配 uname -r）
if [ -d "$KMOD_DIR" ]; then
    if [ -d "$KMOD_DIR/$KREL" ]; then
        cp -f "$KMOD_DIR/$KREL"/*.ko /lib/modules/$KREL/ 2>/dev/null
        say "  内核模块已复制（$KREL）"
    else
        warn "没有匹配内核 $KREL 的模块（$KMOD_DIR 下只有：$(ls "$KMOD_DIR" 2>/dev/null | tr '\n' ' ')）"
        warn "内核模块不匹配会导致 mwan3 无法工作！"
    fi
fi

# 3) 权限
chmod +x /usr/sbin/xtables-legacy-multi 2>/dev/null
chmod +x /usr/libexec/ip-tiny 2>/dev/null
chmod +x /usr/sbin/ipset 2>/dev/null

# 4) 符号链接（tar 打包时丢失了，必须手工重建）
say "  重建符号链接……"
# iptables 系列 -> xtables-legacy-multi
for n in iptables iptables-legacy iptables-legacy-save iptables-legacy-restore \
         iptables-save iptables-restore ip6tables ip6tables-legacy \
         ip6tables-legacy-save ip6tables-legacy-restore ip6tables-save ip6tables-restore; do
    ln -sf /usr/sbin/xtables-legacy-multi "/usr/sbin/$n" 2>/dev/null
done
# 库的 soname 链接
[ -f /usr/lib/libxtables.so.12.7.0 ] && ln -sf libxtables.so.12.7.0 /usr/lib/libxtables.so.12
[ -f /usr/lib/libip4tc.so.2.0.0 ]    && ln -sf libip4tc.so.2.0.0    /usr/lib/libip4tc.so.2
[ -f /usr/lib/libip6tc.so.2.0.0 ]    && ln -sf libip6tc.so.2.0.0    /usr/lib/libip6tc.so.2
[ -f /usr/lib/libipset.so.13.4.0 ]   && ln -sf libipset.so.13.4.0   /usr/lib/libipset.so.13
[ -f /usr/lib/libmnl.so.0.2.0 ]      && ln -sf libmnl.so.0.2.0      /usr/lib/libmnl.so.0
# ip 命令指向 ip-tiny
ln -sf /usr/libexec/ip-tiny /sbin/ip 2>/dev/null
say "  符号链接已重建（12 个 iptables 入口 + 5 个库链接 + ip）"

# ---------------------------------------------------------------- 加载模块
say "加载内核模块（顺序很重要）……"
MODS="x_tables ip_tables ip6_tables iptable_filter iptable_mangle ip6table_filter ip6table_mangle xt_connmark xt_conntrack xt_statistic xt_length xt_mark xt_multiport xt_tcpudp xt_comment xt_limit ip_set xt_set"
for m in $MODS; do
    [ -f "/lib/modules/$KREL/$m.ko" ] || continue
    insmod "/lib/modules/$KREL/$m.ko" 2>/dev/null
done

# ipset 子模块
for f in /lib/modules/$KREL/ip_set_*.ko; do
    [ -f "$f" ] || continue
    insmod "$f" 2>/dev/null
done

# 持久化：写 /etc/modules.d
mkdir -p /etc/modules.d
{
    for m in $MODS; do echo "$m"; done
    for f in /lib/modules/$KREL/ip_set_*.ko; do
        [ -f "$f" ] && basename "$f" .ko
    done
} > /etc/modules.d/30-xtables
say "  已写入 /etc/modules.d/30-xtables（开机自动加载）"

# ---------------------------------------------------------------- 验证
say "验证 iptables ……"
if iptables -t mangle -L -n >/dev/null 2>&1; then
    say "  ✓ iptables mangle 表可用"
else
    die "iptables mangle 表不可用，模块可能没加载成功（看 dmesg）"
fi

if ipset -V >/dev/null 2>&1 && ipset create xjtest hash:ip 2>/dev/null; then
    ipset destroy xjtest 2>/dev/null
    say "  ✓ ipset 可用"
else
    warn "  ipset 不可用（内核模块 ip_set 可能没加载）"
fi

if /sbin/ip -V 2>&1 | grep -q iproute2; then
    say "  ✓ ip 命令是完整版（iproute2）"
else
    warn "  ip 命令仍是 busybox 精简版，mwan3 可能报 blackhole 错误"
fi

# ---------------------------------------------------------------- 装 mwan3
say "安装 mwan3 ……"
MWAN3_IPK=$(ls "$PKG_DIR"/mwan3_*.ipk 2>/dev/null | head -1)
if [ -n "$MWAN3_IPK" ]; then
    # 解压安装（绕过 opkg 的架构检查）
    TMP=$(mktemp -d)
    ( cd "$TMP" && tar xzf "$MWAN3_IPK" && tar xzf data.tar.gz -C / )
    rm -rf "$TMP"
    say "  mwan3 已解压到 /"
else
    # 回退：走 opkg
    opkg install --force-depends mwan3 2>&1 | tail -3
fi

# ---------------------------------------------------------------- 补元数据
say "补 opkg 元数据（让 opkg 认得手工部署的包）……"
STATUS=/usr/lib/opkg/status
[ -f "$STATUS.bak-xj" ] || cp -f "$STATUS" "$STATUS.bak-xj"

NOW=$(date +%s)
for entry in \
  "mwan3|2.11.16-r5|all|libc, ip, ipset, iptables, ip6tables, iptables-mod-conntrack-extra, iptables-mod-ipopt, jshn" \
  "ipset|7.21-r1|aarch64_cortex-a53|libc, libipset13" \
  "libipset13|7.21-r1|aarch64_cortex-a53|libc" \
  "iptables-zz-legacy|1.8.10-r1|aarch64_cortex-a53|libc, libip4tc2, libip6tc2, libxtables12, libiptext0" \
  "ip6tables-zz-legacy|1.8.10-r1|aarch64_cortex-a53|libc, libip4tc2, libip6tc2, libxtables12, libiptext6-0" \
  "iptables-mod-conntrack-extra|1.8.10-r1|aarch64_cortex-a53|libc, iptables-zz-legacy" \
  "iptables-mod-ipopt|1.8.10-r1|aarch64_cortex-a53|libc, iptables-zz-legacy" \
  "ip-tiny|6.11.0-r1|aarch64_cortex-a53|libc, libmnl0" ; do
    NAME=$(echo "$entry" | cut -d'|' -f1)
    VER=$(echo "$entry" | cut -d'|' -f2)
    AR=$(echo "$entry" | cut -d'|' -f3)
    DEPS=$(echo "$entry" | cut -d'|' -f4)
    # 已存在就跳过
    grep -q "^Package: $NAME$" "$STATUS" 2>/dev/null && continue
    cat >> "$STATUS" <<EOF
Package: $NAME
Version: $VER
Depends: $DEPS
Status: install user installed
Architecture: $AR
Installed-Time: $NOW

EOF
    mkdir -p /usr/lib/opkg/info
    touch "/usr/lib/opkg/info/$NAME.list"
done
say "  元数据已补"

# ---------------------------------------------------------------- 启用
say "启用 mwan3 ……"
/etc/init.d/mwan3 enable 2>/dev/null
/etc/init.d/mwan3 restart 2>/dev/null
sleep 6

say "安装完成！当前状态："
mwan3 status 2>&1 | head -12

cat <<'TIP'

提示：
  1. mwan3 需要在 /etc/config/network 里有对应的 WAN 接口
     （本脚本不创建接口，请自行配置 wan / wan2）
  2. mwan3 的 interface 名必须与 network 的 section 名一致
  3. 配置完跑：mwan3 restart && mwan3 status
  4. 排查：logread | grep mwan3

重启后验证：
  lsmod | grep -E 'ip_tables|ip_set'   # 模块应自动加载
  mwan3 status                          # 双线应 online

TIP
