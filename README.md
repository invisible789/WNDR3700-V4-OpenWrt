# WNDR3700-V4-OpenWrt

Experimental OpenWrt image for the **Netgear WNDR3700 v4** (ath79/nand: AR9344 SoC with 2.4 GHz ath9k, AR9580 5 GHz on PCIe,
AR8327 switch, 128 MiB NAND) on **Linux 7.3.8**, built the same way as `Z240_Kernel7`, `Mt6000_Kernel7` and `E8450_Kernel7`:
a pinned OpenWrt commit, vendored patches, `CONFIG_TESTING_KERNEL=y`, GitHub Actions.

It is used as a **dumb access point** wired to the Z240, which does routing, DHCP, DNS and the firewall. Since build 3 the image keeps OpenWrt's full default router package set (UBI has plenty of room); the router services are disabled after first boot. Meant for a dedicated
2.4 GHz, low-txpower SSID for the Solis S3-WIFI-ST logger.

| File | Purpose |
|---|---|
| `pins.env` | OpenWrt `899e928` and the packages/luci feed commits (the same base as the other 7.3 builds) |
| `patches/01-*` | Linux 7.3.8 testing kernel for OpenWrt (generic; identical to E8450_Kernel7 `01`). The tarball sha256 is a placeholder the workflow fills from kernel.org's signed `sha256sums.asc` |
| `patches/02-*` | **ath79 7.3 port**: `KERNEL_TESTING_PATCHVER:=7.3`, `patches-7.3` (all 36 ath79 patches refreshed against 7.3.8), `config-7.3` (config-6.18 minus `GENERIC_TIME_VSYSCALL`, `MIPS_CLOCK_VSYSCALL`, `MDIO_BUS`, which no longer exist in 7.3; **build 2**: `PREEMPT_VOLUNTARY=y`, see below), and the two generic 7.3 build fixes from the MediaTek port: `kernel-build.mk` (new 7.3 symbols take their Kconfig default) and mac80211 `subsys/514` (wireless_nlevent_flush) |
| `patches/03-*` | mac80211 `subsys/515` (accept a repeated ADDBA request) and `subsys/520-525` (key-not-in-hardware drops, upload flag cleared on restart, queues woken on start, AP_VLAN tailroom), from the MT6000/E8450 builds |
| `patches/04-*` | busybox security backports and netifd 2026-11-23 (same as E8450_Kernel7 `06`) |
| `wndr3700v4.diffconfig` | `KERNEL_PREEMPT_VOLUNTARY`, full `luci`, full `wpad-mbedtls`; everything else is OpenWrt's default package set (dnsmasq, firewall4/nftables, odhcpd, ppp kept since build 3) |
| `check.sh` | pre / src / cfg / post checks; `post` fails if the kernel does not fit the fixed **4 MiB kernel partition** |
| `.github/workflows/build-wndr3700v4-kernel7.yml` | `dry_run=true`: patches, feeds, defconfig, all downloads, kernel prepare, config reports, a real kernel compile with a MIPS cross compiler, the device tree, mac80211 prepare. `false`: full build, uploads `sysupgrade.bin` + `factory.img` |

## Porting notes (7.3.8 vs the ath79 6.18 patches)

- `020-pci.patch`: Makefile context only (7.3 added `pcie-aspeed.o` where the ath79 PCI objects are appended).
- `101-reset-ath79-reset-ETH-switch-for-AR9344.patch` (AR9344 rare reboot hang): 7.3 moved `reset-ath79` from a restart
  notifier to `devm_register_restart_handler()` with a `struct sys_off_data` callback. The ETH switch / switch-analog reset
  before the full chip reset is kept, inside the new handler.
- The other 34 patches applied unchanged (offsets/fuzz only) and are refreshed.

## Build 2: preemption model

On 6.18 ath79 runs `PREEMPT_NONE`. Linux 7.3 offers `PREEMPT_NONE` only on `ARCH_NO_PREEMPT` architectures, and OpenWrt's
generic 7.3 config asks for `PREEMPT_LAZY`, which MIPS lacks (no `ARCH_HAS_PREEMPT_LAZY`), so build 1 fell to full `PREEMPT`
(with `PREEMPT_RCU`). Build 2 sets `PREEMPT_VOLUNTARY=y` in ath79 `config-7.3`, the closest 7.3 model to the 6.18 behaviour on
the single-core 24Kc (classic RCU, no forced preemption bookkeeping).

## Build 3: preemption fix, default packages

Build 2's `PREEMPT_VOLUNTARY=y` in ath79 `config-7.3` had no effect: OpenWrt's top-level `KERNEL_PREEMPT_*` choice (default
`KERNEL_PREEMPT_NONE`) is written over the target kernel config, so the kernel got `PREEMPT_NONE=y` (not offered on MIPS in 7.3)
and fell back to full `PREEMPT` again. Build 3 sets `CONFIG_KERNEL_PREEMPT_VOLUNTARY=y` in the diffconfig; `check.sh` verifies it
in `.config` (pre) and in the final kernel config (cfg). Build 3 also restores the default router packages and full LuCI.

## Build 6: 7.3.8 on the pre-rework ath79 tree

Build 5 (lzma-loader) bootlooped too. A boot of stock 25.12.6 showed that
the 40-byte TTL-64 replies come from the Netgear U-Boot on every boot.
In builds 3-5 Linux never got as far as the Ethernet link, so the 7.3 kernel
dies early.

At the 899e928 pin, ath79 is in the middle of a large rework that came after
25.12 and that the earlier builds of this port inherited, all of it from
November 2026:
- 706052b20f "ar934x/qca953x: drop the INTC cascade": compile tested only.
  It changes CPU IRQ 2, which the AR9344 WMAC and the PCIe RC share.
- 13e5b0b98b/2fc5621de3: new PCI drivers, old ones dropped ("testing is
  needed, especially on sub QCA95xx platforms").
- 1b83fdb563/ee0c03564e/435f148408/7efbba7631: clock driver moved to
  drivers/clk, reworked clk series, PCIe PLL clock. Tested only on an
  Archer C7 v2 (QCA9558).

Patch 05 replaces target/linux/ath79 with the tree from just before the
rework (558a82c913, 2026-11-04): INTC cascade, pci-ar724x on OF, old arch
clock code. Its 37 patches-6.18 are carried to patches-7.3 (101 with the 7.3
sys-off restart hunk) and apply to 7.3.8 with GNU patch with no fuzz.
config-7.3 is that tree's config-6.18 with the same 7.3 changes as before.
Patch 999 moves pci-ar724x from irq_domain_add_linear(), which 7.x removed, to
irq_domain_create_linear(of_fwnode_handle(np), ...).
Also in patch 05: the lzma-loader kernel and the netconsole/no-panic debug
settings from builds 4/5.

## Build 5: boot through the lzma-loader

Build 4 bootlooped like build 3, and netconsole sent nothing at all. So the
kernel most likely never starts, and the TTL-64 replies with the stale 40-byte
payload come from the Netgear U-Boot 1.1.4, not from Linux. That U-Boot
unpacks the "uImage lzma" kernel itself, and old U-Boot decompressors fail on
large kernels ("LZMA ERROR 1 - must RESET board"); the 7.3 kernel is about
3.3 MB compressed.

Patch 07 makes the WNDR3700 v4 kernel an uncompressed uImage ("uImage none")
holding OpenWrt's lzma-loader, as the NEC Aterm devices in this target do. U-Boot only
copies it to 0x80060000. The loader moves itself to 0x82800000 and unpacks the
kernel to 0x80060000 with no size limit.
Patches 05/06 (upstream wdt/clk, netconsole debug) stay in.

## Build 4: bootloop fix candidates + boot log over Ethernet

Build 3 bootlooped on hardware: one cycle about every 22 s. Each cycle answered
ping at 192.168.1.1 with TTL 64 (Linux, not the bootloader) for 3-6 s, so the
kernel reached preinit before the board reset. The ICMP replies carried a stale
payload: 32 bytes of `abcdefghijklmnop...` instead of the echoed request.

Fix candidates (patch 05 plus the regenerated patches-7.3 in patch 02):
upstream OpenWrt main commits from 2026-12-10, after the 899e928 pin, ported to 7.3.8:
- 1e91e27387 "ath79: convert ath79_wdt to the watchdog core" (patches 356, 357);
- 645a53a879 "ath79: update the clk patches to v7 of the upstream series"
  (patches 362-367: clock rates read from the PLL registers, platform
  driver at arch_initcall with no half-filled clock array, reference
  clock registered only for a fixed-clock without a rate);
- 00d7024a54 (qca953x PLL range, DTS only; not used by the AR9344).
All 40 patches-7.3 apply to 7.3.8 with no fuzz.

Patch 06 is for debugging only, to be dropped once the board boots:
- netconsole is built in, and the WNDR kernel command line sends every kernel
  message, from the first line to any oops, as UDP from 192.168.1.1:6665
  on eth0 to 192.168.1.2:6666 (broadcast MAC);
- PANIC_ON_OOPS is off, so an oops in a driver or in module loading kills only
  the affected task and does not reboot the board. If it boots, `dmesg` has the trace.

To capture the log on the PC (cable to a LAN port, static 192.168.1.2/24):

    sudo ip addr add 192.168.1.2/24 dev enp1s0
    nc -lu 6666 | tee wndr-boot.log

## Flashing

- From OpenWrt: `sysupgrade -n <...>-sysupgrade.bin` (`-n`: start clean; the package set differs from a stock router image).
- From Netgear stock firmware: upload `<...>-factory.img` in the Netgear web UI.
- Recovery: TFTP the factory image while holding reset (see the OpenWrt wiki page for the WNDR3700 v4).

First boot is stock OpenWrt router networking: LAN 192.168.1.1/24 **with a DHCP server**. Set it up **before** plugging it into the
Z240's LAN (address clash and a second DHCP server otherwise); a PC on its LAN port gets an address from it.

## Dumb-AP setup after first boot (example)

```sh
# router services off (they stay installed, so the unit can be a router again)
for s in dnsmasq odhcpd firewall; do /etc/init.d/$s disable; /etc/init.d/$s stop; done

# LAN gets its address from the Z240; WAN port joins the bridge as a 5th LAN port
uci set network.lan.proto='dhcp'
uci -q delete network.lan.ipaddr; uci -q delete network.lan.netmask
uci -q delete network.wan; uci -q delete network.wan6
uci add_list network.@device[0].ports='wan'      # check: uci show network.@device[0]
uci commit network

# 2.4 GHz SSID for the inverter logger: HT20, low power, WPA2-PSK (the S3-WIFI-ST is 2.4 GHz, 802.11b/g/n only)
R=$(uci show wireless | sed -n "s/^wireless\.\([^.]*\)\.band='2g'$/\1/p" | head -1)
uci set wireless.$R.disabled='0'
uci set wireless.$R.htmode='HT20'
uci set wireless.$R.channel='1'
uci set wireless.$R.txpower='10'
uci set wireless.$R.country='PK'
uci set wireless.default_$R.ssid='Solar-IoT'
uci set wireless.default_$R.encryption='psk2+ccmp'
uci set wireless.default_$R.key='CHANGE-ME'
uci commit wireless
reboot
```

Logs of each run are pushed to the branches `ci-logs-dry` / `ci-logs-build`.
