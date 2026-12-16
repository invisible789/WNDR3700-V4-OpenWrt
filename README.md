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

## Stable build (branch stable2512)

The OpenWrt main snapshot (6.18.67) lost its 2.4 GHz radio: first dropouts, then
no AP at all. On main, commit 706052b20f (2026-11-07, "drop the INTC cascade",
compile tested only) moved the AR9344 WMAC directly onto CPU IRQ 2 and
changed the DDR write-buffer flush for it; the 6.18.67 log shows the WMAC on
irq=2 instead of irq=13. The openwrt-25.12 branch does not have this rework.

`.github/workflows/build-wndr3700v4-stable.yml` builds the openwrt-25.12 branch
(pinned in `stable/pins.env`, kernel 6.12.121) without patches: OpenWrt's
default package set for the WNDR3700 v4, plus LuCI and chrony (and
luci-app-chrony if the luci feed has it). Logs go to the `ci-logs-stable` branch.

### Buttons ignored by default (stable build 2)

All of the trouble with this unit (dropouts, "bootloops", U-Boot stuck in recovery,
failsafe) came from a reset button stuck pressed: in failsafe, gpio-533 `reset`
read `in lo` (pressed) with nobody touching it. The stable build now:
- disables the preinit failsafe trigger (`CONFIG_TARGET_PREINIT_DISABLE_FAILSAFE=y`),
  so a button pressed during boot no longer sends the box to failsafe;
- ships `/etc/rc.button/reset` and `/etc/rc.button/rfkill` (from 25.12 base-files)
  with a guard at the top: the press is only logged ("button ... ignored") unless
  `/etc/buttons.enabled` exists. `touch /etc/buttons.enabled` turns the buttons
  back on, and `rm /etc/buttons.enabled` turns them off again.

Not affected: the Netgear U-Boot. nmrpflash recovery works as before, without the
button. A button held at power-on still puts U-Boot in TFTP recovery.

## Main build (branch main618)

`.github/workflows/build-wndr3700v4-main.yml` builds OpenWrt main (pinned in
`main/pins.env`, kernel 6.18.67, bumped by the workflow to the sublevel in `KERNEL_618_SUBLEVEL`, now 6.18.68, with the hash from kernel.org sha256sums.asc) for the WNDR3700 v4 with the same setup as the
stable build: default packages, LuCI and chrony, failsafe trigger disabled, and
the reset and rfkill buttons ignored unless `/etc/buttons.enabled` exists
(`main/files/`, the same scripts as stable, since main's `rc.button/reset` and `rfkill`
are identical to 25.12's). Logs go to `ci-logs-main`.

Main 6.18.67 had already run on this unit for days in December. The failure that
followed matches the stuck reset button (a factory reset, then U-Boot recovery),
not the kernel. Going back from main to 25.12 needs `sysupgrade -n`: main
migrates the wireless paths of the PCIe radio.

### 6.18.68 and the refreshed backport 786-01

6.18.68 includes a stable fix in `phy_detach()` (`rtnl_dereference(dev->hwprov)`
became `rcu_dereference_protected(dev->hwprov, lockdep_rtnl_is_held() ||
dev->reg_state != NETREG_REGISTERED)`). OpenWrt main's backport
`786-01-v7.4-net-phy-add-phy_detach_internal-helper.patch` moves that function body into
`phy_detach_internal()`, so on 6.18.68 its hunk 2 failed.
`main/patches/01-backport-786-01-refresh-for-6.18.68.patch` updates the backport to
carry the 6.18.68 lines, in the code it removes and in the new helper. With it, all
641 kernel patches of OpenWrt main (backport, pending, hack, ath79) apply to
6.18.68 with `patch -f -p1`, with no fuzz or offsets (checked locally).

The main workflow has a `dry_run` input: kernel bump, bundle patches, feeds,
configure checks and `make target/linux/prepare` (every kernel patch applied), then it stops.
