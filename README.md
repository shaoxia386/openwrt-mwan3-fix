# openwrt-mwan3-fix

> Fix `mwan3` installation failure on **OpenWrt 24.10.x** — the iptables user-space packages were removed from official feeds, but `mwan3` still depends on them.

[![License: GPL-2.0](https://img.shields.io/badge/License-GPL--2.0-blue.svg)](https://www.gnu.org/licenses/old-licenses/gpl-2.0.html)

---

## 问题 / The Problem

OpenWrt **24.10** 官方源**移除了 iptables 用户态包**（只保留 `iptables-mod-*` 扩展和 `kmod-*` 内核模块），但 **`mwan3` 仍然硬依赖**它们：

```
# mwan3 2.11.16-r5 的元数据
Depends: libc, ip, ipset, iptables, ip6tables,
         iptables-mod-conntrack-extra, iptables-mod-ipopt, jshn
```

### 实测证据 / Measured evidence（2026-12-01，OpenWrt 24.10.0 r28427，MT7986A）

```
$ opkg install mwan3
Unknown package 'mwan3'.
Collected errors:
 * pkg_hash_check_unresolved: cannot find dependency iptables for mwan3
 * pkg_hash_check_unresolved: cannot find dependency ip6tables for mwan3
 * pkg_hash_check_unresolved: cannot find dependency iptables-mod-conntrack-extra for mwan3
 * pkg_hash_check_unresolved: cannot find dependency iptables-mod-ipopt for mwan3
 * pkg_hash_fetch_best_installation_candidate: Packages for mwan3 found,
   but incompatible with the architectures configured
 * opkg_install_cmd: Cannot install package mwan3.
```

检查官方源（base / packages / archive 全查过）：

| 包 | 24.10.0 base | 24.10.0 packages | archive.openwrt.org |
|---|---|---|---|
| `iptables-zz-legacy` | ❌ 无 | ❌ 无 | ❌ 404 |
| `iptables-nft` | ❌ 无 | ❌ 无 | ❌ 404 |
| `iptables-mod-conntrack-extra` | ❌ 无 | ❌ 无 | ❌ 404 |
| `iptables-mod-ipopt` | ❌ 无 | ❌ 无 | ❌ 404 |
| `ip-tiny` | ✅ 有 | — | ✅ 200 |

**结论**：OpenWrt 24.10 **从未发布过** iptables 用户态包，但 `mwan3` 仍在官方源里 —— 这是一个真实的打包缺口。

---

## 三种解法 / Three Solutions

### 方案 A：使用本仓库预编译包（最快）

适用于 **aarch64_cortex-a53** + **kernel 6.6.73**（如 Redmi AX6000、小米 AX6000 等 MT7986 机型）。

```sh
# 1. 下载本仓库（二选一，<owner> 换成实际仓库归属）
git clone https://github.com/<owner>/openwrt-mwan3-fix.git
# 或（国内更快）
git clone https://gitee.com/<owner>/openwrt-mwan3-fix.git
cd openwrt-mwan3-fix

# 2. 传到路由器
scp pkgs/*.ipk root@192.168.1.1:/tmp/

# 3. 在路由器上执行
sh scripts/install-from-pkgs.sh
```

### 方案 B：一键脚本（自动处理依赖）

```sh
sh scripts/install.sh
```

脚本会：
1. 检测 OpenWrt 版本与架构
2. 部署 iptables/ipset/ip-tiny（从本仓库 `pkgs/`）
3. 安装 `mwan3`（`--force-depends` 绕过架构检查）
4. 补 opkg 元数据（让 `opkg list-installed` 认得）
5. 加载内核模块并写入 `/etc/modules.d/`（重启自动加载）

### 方案 C：从源码编译（GPL 合规的根方案）

```sh
sh scripts/build.sh
```

需要 Linux + OpenWrt SDK。详见 `scripts/build.sh` 内注释。

---

## 为什么不能用官方源装 / Why official feeds fail

| 尝试 | 结果 |
|---|---|
| `opkg install mwan3` | `cannot find dependency iptables` |
| `opkg install --force-depends mwan3` | `incompatible with the architectures configured` |
| `opkg install iptables-zz-legacy` | `Unknown package` |
| 从 23.05 源找 | 只有 `iptables_6.3.0-1`（版本不兼容） |

**`--force-depends` 也不管用**，因为 opkg 在解析依赖阶段就判定架构不兼容了。

---

## 已验证的环境 / Tested on

| 项 | 值 |
|---|---|
| 设备 | Redmi AX6000 (RB06), MediaTek MT7986A |
| OpenWrt | 24.10.0 r28427-6df0e3d02a |
| Kernel | 6.6.73 |
| 架构 | aarch64_cortex-a53 |
| mwan3 | 2.11.16-r5 |
| iptables | 1.8.10-r1 (legacy) |
| ipset | 7.21-r1 |

**实测结果**：双线负载均衡正常工作，`mwan3 status` 显示 `balanced: wan2 (50%) / wan (50%)`，iptables 规则计数 97:80 分流。

---

## 目录结构 / Layout

```
openwrt-mwan3-fix/
├── README.md              # 本文件
├── LICENSE                # GPL-2.0
├── pkgs/                  # 预编译 ipk（aarch64_cortex-a53 / kernel 6.6.73）
│   ├── iptables-zz-legacy_1.8.10-r1_aarch64_cortex-a53.ipk
│   ├── ip6tables-zz-legacy_1.8.10-r1_aarch64_cortex-a53.ipk
│   ├── iptables-mod-conntrack-extra_1.8.10-r1_aarch64_cortex-a53.ipk
│   ├── iptables-mod-ipopt_1.8.10-r1_aarch64_cortex-a53.ipk
│   ├── ipset_7.21-r1_aarch64_cortex-a53.ipk
│   ├── libipset13_7.21-r1_aarch64_cortex-a53.ipk
│   ├── ip-tiny_6.11.0-r1_aarch64_cortex-a53.ipk
│   ├── mwan3_2.11.16-r5_all.ipk
│   └── kmods/             # 内核模块（需匹配 kernel 6.6.73）
├── scripts/
│   ├── install.sh         # 一键安装（推荐）
│   ├── install-from-pkgs.sh
│   └── build.sh           # 从源码编译
└── NOTES.md               # 踩坑记录（含详细排查过程）
```

---

## 重要注意事项 / Important Notes

### 1. 内核模块必须匹配 kernel 版本

`kmod-*` 包**强绑定 kernel 版本**（`vermagic`）。kernel 不同则**不能混用**。

检查：
```sh
uname -r        # 必须与 pkgs/kmods/ 目录名一致
```

### 2. 模块加载顺序很重要

```
x_tables → ip_tables → iptable_filter / iptable_mangle
         → ip6_tables → ip6table_filter / ip6table_mangle
         → ip_set → xt_set
```

顺序错了会报 `Unknown symbol xt_counters_alloc (err -2)`。

本仓库的 `scripts/install.sh` 已处理顺序，并写入 `/etc/modules.d/30-xtables`。

### 3. `ipset` 需要内核模块

只装 `ipset` 二进制不够，还需要：
```sh
insmod /lib/modules/$(uname -r)/ip_set.ko
insmod /lib/modules/$(uname -r)/ip_set_hash_ip.ko
# ... 其他子模块
```

否则 `ipset create` 报 `Kernel error received: Invalid argument`。

### 4. busybox 的 `ip` 不支持 `blackhole`

`mwan3` 需要 `ip rule add ... blackhole`，busybox 的 `ip` 会报：
```
ip: invalid argument 'blackhole' to 'ip'
```

**必须装 `ip-tiny`**（提供完整 iproute2）。

### 5. opkg 元数据要补

手工部署的文件 opkg 不认，`opkg list-installed` 看不到。需要往 `/usr/lib/opkg/status` 追加条目（`scripts/install.sh` 已处理）。

---

## 许可证 / License

- 本仓库的**脚本与文档**：GPL-2.0
- `pkgs/` 里的 ipk **来自 OpenWrt 24.10 官方构建**（GPL-2.0），源码见：
  - iptables: https://git.netfilter.org/iptables/
  - ipset: https://git.netfilter.org/ipset/
  - mwan3: https://github.com/openwrt/packages/tree/master/net/mwan3
  - OpenWrt 构建系统: https://github.com/openwrt/openwrt

**GPL-2.0 允许再分发，但必须提供源码或明确指向源码。** 本仓库选择后者。

---

## 相关讨论 / Related

- OpenWrt Forum: [Confusion about mwan3 dependencies for v24.10](https://forum.openwrt.org/t/confusion-about-mwan3-dependencies-for-v24-10/235103)
- OpenWrt Forum: [MWAN3 Compatibility in Openwrt 24.10?](https://forum.openwrt.org/t/mwan3-compatibility-in-openwrt-24-10/219952)
- OpenWrt GitHub: [opkg: iptables-zz-legacy installed instead of iptables-nft #22452](https://github.com/openwrt/openwrt/issues/22452)

---

## 致谢 / Credits

- OpenWrt 项目与 iptables/ipset 上游
- mwan3 作者与维护者
- 排查过程记录于 `NOTES.md`
