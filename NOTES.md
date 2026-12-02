# 排查记录 / Troubleshooting Notes

> 2026-12-01 ~ 12-02，Redmi AX6000 (RB06) + OpenWrt 24.10.0 r28427 + MT7986A 实测。

## 1. 症状

在干净的 OpenWrt 24.10.0 上装 mwan3：

```
$ opkg update
$ opkg install mwan3
Unknown package 'mwan3'.
Collected errors:
 * pkg_hash_check_unresolved: cannot find dependency iptables for mwan3
 * pkg_hash_check_unresolved: cannot find dependency ip6tables for mwan3
 * pkg_hash_check_unresolved: cannot find dependency iptables-mod-conntrack-extra for mwan3
 * pkg_hash_check_unresolved: cannot find dependency iptables-mod-ipopt for mwan3
 * pkg_hash_fetch_best_installation_candidate: Packages for mwan3 found,
   but incompatible with the architectures configured
```

## 2. 为什么 `--force-depends` 没用

```
$ opkg install --force-depends mwan3
# 结果一样
```

因为 opkg 在**依赖解析阶段**（`pkg_hash_fetch_best_installation_candidate`）就判定
"架构不兼容"了，还没走到"强制安装"那一步。

**绕过办法**：直接解压 ipk 的 `data.tar.gz` 到 `/`。

```sh
cd /tmp && mkdir mw && cd mw
tar xzf /tmp/mwan3.ipk          # 得到 control.tar.gz + data.tar.gz + debian-binary
tar xzf data.tar.gz -C /        # 直接铺到根文件系统
```

## 3. 找包的曲折过程（全部实测 404）

| 尝试 | 结果 |
|---|---|
| `downloads.openwrt.org/releases/24.10.0/packages/aarch64_cortex-a53/base/` | 只有 arptables/ebtables-legacy，**无 iptables** |
| `.../packages/aarch64_cortex-a53/packages/` | 只有 `iptables-mod-account/asn/chaos/...` 第三方扩展 |
| `archive.openwrt.org/releases/24.10.0/...` | **同样没有** |
| `.../releases/23.05.5/.../base/` | 有 `iptables_6.3.0-1`（版本太老，不兼容 24.10） |
| `.../releases/24.10.1 ~ 24.10.3/.../packages/` | 全都没有 |

**⇒ 24.10 系列从来没发布过 iptables 用户态包。**

## 4. 内核模块的坑（比二进制更麻烦）

### 4.1 缺 `x_tables.ko` 会报一串 `Unknown symbol`

```
$ insmod ip_tables.ko
ip_tables: Unknown symbol xt_counters_alloc (err -2)
ip_tables: Unknown symbol xt_table_unlock (err -2)
ip_tables: Unknown symbol xt_proto_fini (err -2)
...
```

**原因**：`ip_tables.ko` 依赖 `x_tables.ko`（提供 `xt_*` 符号），必须先加载。

**正确顺序**：

```
x_tables → ip_tables → iptable_filter / iptable_mangle
         → ip6_tables → ip6table_filter / ip6table_mangle
         → ip_set → ip_set_hash_* / ip_set_bitmap_* → xt_set
```

### 4.2 OpenWrt 没有 `depmod`

```
$ depmod -a
ash: depmod: not found
```

OpenWrt 用 `kmodloader` + `/etc/modules.d/`，**不生成 `modules.dep`**。
所以 `modprobe xxx` 会失败，必须用 `insmod` 指定完整路径。

**持久化**：把模块名按顺序写进 `/etc/modules.d/30-xtables`。

### 4.3 `ipset` 需要内核模块

```
$ ipset -V
ipset v7.21, protocol version: 7
$ ipset create test hash:ip
ipset v7.21: Kernel error received: Invalid argument
```

**原因**：`ipset` 二进制装了，但 `ip_set.ko` 没加载。

**需要**：
```sh
insmod ip_set.ko
insmod ip_set_hash_ip.ko
insmod ip_set_hash_ipport.ko
# ... 按需
```

### 4.4 busybox 的 `ip` 不支持 `blackhole`

```
$ ip rule add fwmark 0x3d00/0x3f00 blackhole
ip: invalid argument 'blackhole' to 'ip'
```

**原因**：OpenWrt 默认的 `ip` 是 busybox 精简版。

**解决**：装 `ip-tiny`（提供完整 iproute2 6.11.0）。

```sh
$ /sbin/ip -V
ip utility, iproute2-6.11.0      # 装好后
```

## 5. opkg 元数据的坑

手工部署的文件 opkg 不认：

```
$ opkg list-installed | grep iptables
（空）
```

**原因**：`/usr/lib/opkg/status` 里没有条目。

**解决**：往 status 追加：

```
Package: iptables-zz-legacy
Version: 1.8.10-r1
Depends: libc, libip4tc2, libip6tc2, libxtables12, libiptext0
Status: install user installed
Architecture: aarch64_cortex-a53
Installed-Time: <epoch>

```

⚠️ **还要建对应的 `.list` 文件**（`/usr/lib/opkg/info/<pkg>.list`），
否则后续 `opkg install` 别的包时会报：

```
* pkg_get_installed_files: Failed to open //usr/lib/opkg/info/mwan3.list: No such file or directory
```

## 6. 验证成功的标志

```sh
# 1. iptables 能用
$ iptables -t mangle -L -n
Chain PREROUTING (policy ACCEPT)
target     prot opt source               destination

# 2. 模块都加载了
$ lsmod | grep -E 'ip_tables|ip_set|x_tables'
ip_tables              24576  2 iptable_mangle,iptable_filter
iptable_filter         12288  0
iptable_mangle         12288  1
x_tables               24576  16 ...
ip_set                 32768  3 ...

# 3. mwan3 跑起来
$ mwan3 status
Interface status:
 interface wan is online and tracking is active
 interface wan2 is online and tracking is active
Current ipv4 policies:
balanced:
 wan2 (50%)
 wan (50%)

# 4. 分流真的生效（关键！）
$ iptables -t mangle -L mwan3_policy_balanced -v -n
 97 11009 MARK ... statistic mode random probability 0.50000000000 /* wan2 1 2 */ MARK xset 0x200/0x3f00
 80  9936 MARK ... /* wan 1 1 */ MARK xset 0x100/0x3f00
```

## 7. 重启验证（必做）

只写 `/etc/modules.d/` 不够，要确认重启后模块自动加载：

```sh
$ reboot
# 等待 90 秒后
$ lsmod | grep -E 'ip_tables|ip_set'   # 应能看到
$ mwan3 status                          # 应显示 online
```

本仓库的 `install.sh` 已把模块列表写入 `/etc/modules.d/30-xtables`，实测重启后生效。

## 8. 其他相关坑（同一次排查中遇到）

| 坑 | 现象 | 解决 |
|---|---|---|
| `opkg update` 静默漏源 | `/var/opkg-lists/openwrt_packages` 不存在，`curl` 等包报 `Unknown package` | 重跑 `opkg update` |
| `curl` 装不上 | 同上，packages 索引没下载 | 重跑 update 后正常 |
| `wget` 报 `Operation not permitted` | 路由器上 `wget` 从局域网拉文件一律失败 | 用 SSH 管道或反向 POST |
| `scp` 返回 0 但文件没落地 | dropbear 的 scp 实现有问题 | 用 `ssh "cat > file"` 管道 |

## 9. 致谢

- OpenWrt 论坛 [Confusion about mwan3 dependencies for v24.10](https://forum.openwrt.org/t/confusion-about-mwan3-dependencies-for-v24-10/235103)
- OpenWrt 论坛 [MWAN3 Compatibility in Openwrt 24.10?](https://forum.openwrt.org/t/mwan3-compatibility-in-openwrt-24-10/219952)
- Reddit r/openwrt [iptables not working in 24.10.2](https://www.reddit.com/r/openwrt/comments/1lvilg6/iptables_not_working_in_24102/)
