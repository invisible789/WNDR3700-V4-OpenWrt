#!/usr/bin/env bash
# Checks for the Netgear WNDR3700 v4 (ath79/nand) OpenWrt + Linux 7.3 (experimental) dumb-AP build.
#   check.sh pre  <openwrt-dir>   after patches + feeds + make defconfig
#   check.sh src  <openwrt-dir>   after "make target/linux/prepare": the prepared kernel source
#   check.sh cfg  <openwrt-dir>   after the kernel configure step: the final kernel .config
#   check.sh post <openwrt-dir>   after the build (kernel size, images, manifest, rootfs)
# Exit code 0 only if every hard check passed. "warn" lines never fail the run.
set -u
STAGE="${1:?usage: check.sh pre|src|cfg|post <openwrt-dir>}"
DIR="${2:?usage: check.sh pre|src|cfg|post <openwrt-dir>}"
DEVICE=netgear_wndr3700-v4
cd "$DIR" || { echo "no such dir: $DIR"; exit 2; }

KSERIES=7.3
KVER=7.3.8   # must match target/linux/generic/kernel-7.3 from patches/
# Fixed "kernel" NAND partition on the WNDR3700 v4 (KERNEL_SIZE := 4096k in image/nand.mk). The lzma uImage must fit.
KERNEL_MAX=4194304

REQUESTED="luci luci-light luci-base luci-mod-admin-full luci-app-firewall luci-app-package-manager luci-theme-bootstrap uhttpd uhttpd-mod-ubus wpad-mbedtls"
DEFAULTS="kmod-ath9k kmod-usb2 kmod-usb-ledtrig-usbport swconfig uboot-envtools kmod-gpio-button-hotplug odhcp6c netifd dropbear dnsmasq firewall4 nftables-json kmod-nft-offload odhcpd-ipv6only ppp ppp-mod-pppoe"
ABSENT="wpad-basic-mbedtls"
# Hardware/boot kernel options the WNDR3700 v4 (AR9344 + AR8327 switch + AR9580 on PCIe + NAND) needs; all must be =y in the final 7.3 .config.
KCRIT="ATH79 CPU_BIG_ENDIAN CPU_MIPS32_R2 RESET_ATH79 GPIO_ATH79 ATH79_WDT PINCTRL AG71XX_LEGACY AR8216_PHY SWCONFIG
 PCI_AR724X MTD_NAND_AR934X MTD_RAW_NAND MTD_NAND_ECC_SW_BCH MTD_UBI MTD_UBI_BLOCK MTD_SPLIT_UIMAGE_FW MIPS_RAW_APPENDED_DTB MIPS_CMDLINE_FROM_DTB
 SERIAL_8250 POWER_RESET_GPIO_RESTART SQUASHFS NETCONSOLE NETPOLL"

fail=0
ok()   { echo "  ok    $*"; }
bad()  { echo "  FAIL  $*"; fail=1; }
warn() { echo "  warn  $*"; }
chk()  { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
soft() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else warn "$d"; fi; }
has_glob() { compgen -G "$1" >/dev/null; }

kdir() { ls -d build_dir/target-*/linux-ath79_nand/linux-$KSERIES.* 2>/dev/null | head -1; }

kernel_src_checks() {
  local k
  k=$(kdir)
  if [ -z "$k" ]; then bad "prepared kernel source not found (run target/linux/prepare first)"; return; fi
  echo "[src] prepared kernel source ($k)"
  chk "kernel source is $KVER" bash -c '[ "$(sed -n "s/^VERSION = //p;s/^PATCHLEVEL = //p;s/^SUBLEVEL = //p" "$1/Makefile" | head -3 | paste -sd.)" = "$2" ]' _ "$k" "$KVER"
  chk "downstream ag71xx driver (ag71xx-legacy, files/)" test -f "$k/drivers/net/ethernet/atheros/ag71xx/ag71xx_main.c"
  chk "ar8216/ar8327 swconfig switch driver" bash -c 'test -f "$1/drivers/net/phy/ar8216.c" && test -f "$1/drivers/net/phy/ar8327.c"' _ "$k"
  chk "swconfig core" test -f "$k/drivers/net/phy/swconfig.c"
  chk "ar934x NAND driver (patch 430)" test -f "$k/drivers/mtd/nand/raw/ar934x_nand.c"
  chk "build 6: pre-rework ath79 PCI host (pci-ar724x on OF, patch 313) and INTC cascade (patch 300)" bash -c 'grep -q "of_match_table\|of_device_id" "$1/arch/mips/pci/pci-ar724x.c" && test -f "$1/drivers/irqchip/irq-ath79-intc.c"' _ "$k"
  chk "build 6: no reworked ath79 clk driver (old arch clock code)" bash -c '! test -f "$1/drivers/clk/clk-ath79.c" && grep -q "ath79_clocks_init\|ar934x_clocks_init" "$1/arch/mips/ath79/clock.c"' _ "$k"
  chk "AR9344 reboot-hang fix on the 7.3 sys-off restart handler (patch 101)" bash -c 'grep -q "ETH_SWITCH_ARESET" "$1/drivers/reset/reset-ath79.c" && grep -q "struct sys_off_data" "$1/drivers/reset/reset-ath79.c"' _ "$k"
  chk "uImage firmware splitter (mtdsplit)" test -f "$k/drivers/mtd/mtdsplit/mtdsplit_uimage.c"
}

kernel_cfg_checks() {
  local k cfg s
  k=$(kdir); cfg="$k/.config"
  if [ -z "$k" ] || [ ! -f "$cfg" ]; then bad "kernel .config not found (run the kernel configure step first)"; return; fi
  echo "[cfg] final kernel .config ($cfg)"
  chk "kernel .config is for $KVER" grep -q "^# Linux/mips $KVER Kernel Configuration" "$cfg"
  for s in $KCRIT; do chk "CONFIG_$s=y" grep -q "^CONFIG_$s=y" "$cfg"; done
  chk "voluntary preemption (PREEMPT_VOLUNTARY=y; not PREEMPT / PREEMPT_LAZY), closest to 6.18's PREEMPT_NONE" bash -c 'grep -q "^CONFIG_PREEMPT_VOLUNTARY=y" "$1" && ! grep -qE "^CONFIG_PREEMPT(_LAZY)?=y" "$1"' _ "$cfg"
  chk "classic RCU (no PREEMPT_RCU)" bash -c '! grep -q "^CONFIG_PREEMPT_RCU=y" "$1"' _ "$cfg"
  chk "build 4 debug: an oops does not panic/reboot (PANIC_ON_OOPS unset)" bash -c '! grep -q "^CONFIG_PANIC_ON_OOPS=y" "$1"' _ "$cfg"
  chk "ar71xx PCI host off on the nand subtarget (CONFIG_PCI_AR71XX unset), AR724x/AR934x PCIe on" bash -c '! grep -q "^CONFIG_PCI_AR71XX=y" "$1" && grep -q "^CONFIG_PCI_AR724X=y" "$1"' _ "$cfg"
}

case "$STAGE" in
pre)
  echo "[pre] patch set is present in the source tree"
  chk "ath79 has the 7.3 testing kernel" grep -q '^KERNEL_TESTING_PATCHVER:=7.3' target/linux/ath79/Makefile
  chk "kernel-7.3 is $KVER" grep -q "LINUX_VERSION-7.3 = .8" target/linux/generic/kernel-7.3
  chk "linux-$KVER hash resolved (no placeholder left)" bash -c 'grep -qE "^LINUX_KERNEL_HASH-7.3.8 = [0-9a-f]{64}$" target/linux/generic/kernel-7.3'
  chk "ath79 has config-7.3" test -f target/linux/ath79/config-7.3
  chk "ath79 config-7.3 selects PREEMPT_VOLUNTARY" bash -c 'grep -q "^CONFIG_PREEMPT_VOLUNTARY=y" target/linux/ath79/config-7.3 && grep -q "^# CONFIG_PREEMPT is not set" target/linux/ath79/config-7.3'
  chk "ath79 patches-7.3 has all 38 patches (37 pre-rework + 999 irq_domain fix)" bash -c '[ "$(ls target/linux/ath79/patches-7.3/*.patch | wc -l)" = 38 ]'
  chk "build 6: ath79 is the pre-rework tree (2026-11-04, 558a82c913): INTC cascade, old PCI, old clocks" bash -c 'test -f target/linux/ath79/patches-7.3/300-irqchip-irq-ath79-intc-add-irq-cascade-driver-for-QC.patch && test -f target/linux/ath79/patches-7.3/313-MIPS-pci-ar724x-convert-to-OF.patch && ! ls target/linux/ath79/patches-7.3/ | grep -q "clk-add-a-driver"' 
  chk "build 5: WNDR3700 v4 kernel boots through the lzma-loader (uImage none, loader at 0x82800000)" bash -c 'sed -n "/define Device\/netgear_wndr3700-v4/,/endef/p" target/linux/ath79/image/nand.mk | grep -q "loader-kernel" && sed -n "/define Device\/netgear_wndr3700-v4/,/endef/p" target/linux/ath79/image/nand.mk | grep -q "LZMA_TEXT_START := 0x82800000"'
  chk "build 4 debug: netconsole on the WNDR kernel command line" grep -q "netconsole=@192.168.1.1/eth0,6666@192.168.1.2/" target/linux/ath79/dts/ar9344_netgear_wndr.dtsi
  chk "generic has backport/pending/hack for 7.3" bash -c 'test -d target/linux/generic/backport-7.3 && test -d target/linux/generic/pending-7.3 && test -d target/linux/generic/hack-7.3'
  chk "kernel-build.mk: new 7.3 symbols take their Kconfig default (FAIL_ON_UNCONFIGURED not exported)" bash -c '! grep -q "export FAIL_ON_UNCONFIGURED" include/kernel-build.mk'
  chk "mac80211 7.3 build fix (subsys/514 wireless_nlevent_flush)" has_glob 'package/kernel/mac80211/patches/subsys/514-wifi-cfg80211-*'
  chk "mac80211 repeated ADDBA patch (subsys/515)" has_glob 'package/kernel/mac80211/patches/subsys/515-wifi-mac80211-accept-a-repeated-ADDBA-request*'
  for n in 520 521 522 523 524 525; do chk "mac80211 key/restart fix subsys/$n" has_glob "package/kernel/mac80211/patches/subsys/$n-wifi-mac80211-*"; done
  chk "busybox security backports" bash -c 'ls package/utils/busybox/patches/014-tar-protect-against-Symlink-Hardlink-attack.patch package/utils/busybox/patches/010-udhcpc-* >/dev/null'
  chk "netifd 2026-11-23" grep -q "PKG_SOURCE_DATE:=2026-11-23" package/network/config/netifd/Makefile
  echo "[pre] WNDR3700 v4 profile"
  chk "device profile $DEVICE exists" grep -q "^TARGET_DEVICES += $DEVICE\$" target/linux/ath79/image/nand.mk
  chk "device tree ar9344_netgear_wndr3700-v4.dts" test -f target/linux/ath79/dts/ar9344_netgear_wndr3700-v4.dts
  chk "kernel partition is still 4096k" bash -c 'sed -n "/define Device\/netgear_ath79_nand/,/endef/p" target/linux/ath79/image/nand.mk | grep -q "KERNEL_SIZE := 4096k"'
  if [ -f .config ]; then
    echo "[pre] .config after defconfig"
    chk "testing kernel selected" grep -q "^CONFIG_TESTING_KERNEL=y" .config
    chk "Linux 7.3 selected" grep -q "^CONFIG_LINUX_7_3=y" .config
    chk "OpenWrt preemption choice is KERNEL_PREEMPT_VOLUNTARY (it overrides the target kernel config)" bash -c 'grep -q "^CONFIG_KERNEL_PREEMPT_VOLUNTARY=y" .config && ! grep -q "^CONFIG_KERNEL_PREEMPT_NONE=y" .config'
    chk "device $DEVICE selected" grep -q "^CONFIG_TARGET_ath79_nand_DEVICE_${DEVICE}=y" .config
    for p in $REQUESTED $DEFAULTS; do chk "package $p selected" grep -q "^CONFIG_PACKAGE_${p}=y" .config; done
    for p in $ABSENT; do chk "package $p NOT selected" bash -c '! grep -q "^CONFIG_PACKAGE_$1=y" .config' _ "$p"; done
    echo "  info  selected packages: $(grep -c '^CONFIG_PACKAGE_.*=y' .config)"
  else
    bad ".config missing (run make defconfig first)"
  fi
  ;;
src) kernel_src_checks ;;
cfg) kernel_cfg_checks ;;
post)
  echo "[post] build output"
  t=bin/targets/ath79/nand
  # the kernel image that goes into the 4 MiB "kernel" partition (lzma uImage + fake rootfs header)
  kimg=$(ls build_dir/target-*/linux-ath79_nand/"${DEVICE}"-kernel.bin 2>/dev/null | head -1)
  if [ -n "$kimg" ]; then
    ks=$(stat -c %s "$kimg")
    echo "  info  kernel image $(basename "$kimg"): $ks bytes ($((ks * 100 / KERNEL_MAX))% of the 4 MiB kernel partition)"
    chk "kernel image fits the 4 MiB kernel partition ($ks <= $KERNEL_MAX)" test "$ks" -le "$KERNEL_MAX"
    chk "kernel uImage is uncompressed (comp none, Netgear magic 0x33373033: U-Boot only copies the lzma-loader)" bash -c '[ "$(od -An -tu1 -j31 -N1 "$1" | tr -d " ")" = 0 ] && [ "$(od -An -tx1 -N4 "$1" | tr -d " ")" = 33373033 ]' _ "$kimg"
    echo "  info  uImage load/entry: $(od -An -tx1 -j16 -N8 "$kimg" | tr -d ' ')"
  else
    bad "kernel image *${DEVICE}*-kernel.bin not found"
  fi
  for kind in sysupgrade.bin factory.img; do
    img=$(ls $t/*"${DEVICE}"*"$kind" 2>/dev/null | head -1)
    if [ -n "$img" ]; then ok "$kind: $(basename "$img") ($(stat -c %s "$img") bytes)"; else bad "no *${DEVICE}*$kind in $t"; fi
  done
  (cd "$t" && sha256sum *"${DEVICE}"*{sysupgrade.bin,factory.img} 2>/dev/null > SHA256SUMS.wndr3700v4 && cat SHA256SUMS.wndr3700v4 | sed 's/^/  info  /')
  man=$(ls $t/*"${DEVICE}"*.manifest 2>/dev/null | head -1)
  if [ -n "$man" ]; then
    echo "[post] package manifest ($man)"
    for p in $REQUESTED $DEFAULTS kmod-ath9k-common kmod-ath hostapd-common; do chk "manifest has $p" grep -q "^${p} - " "$man"; done
    for p in $ABSENT; do chk "manifest has NO $p" bash -c '! grep -q "^$1 - " "$2"' _ "$p" "$man"; done
    chk "kernel in manifest is 7.3" grep -q '^kernel - 7\.3' "$man"
    echo "  info  $(grep '^kernel - ' "$man")"
    echo "  info  $(grep -c ' - ' "$man") packages in image"
  else
    bad "no manifest file found"
  fi
  kernel_src_checks
  kernel_cfg_checks
  root=$(ls -d build_dir/target-*/root-ath79 2>/dev/null | head -1)
  if [ -n "$root" ]; then
    echo "[post] rootfs contents ($root) - warnings only"
    soft "kernel modules are $KVER" has_glob "$root/lib/modules/$KVER"
    soft "ath9k module"             has_glob "$root/lib/modules/*/ath9k.ko"
    soft "hostapd (wpad)"           bash -c 'test -e "$1/usr/sbin/hostapd" || test -e "$1/usr/sbin/wpad"' _ "$root"
    soft "swconfig"                 test -x "$root/sbin/swconfig"
    soft "uhttpd"                   test -x "$root/usr/sbin/uhttpd"
    soft "dnsmasq binary"           test -x "$root/usr/sbin/dnsmasq"
    soft "fw4"                      test -x "$root/sbin/fw4"
  else
    warn "rootfs dir not found"
  fi
  ;;
*) echo "usage: check.sh pre|src|cfg|post <openwrt-dir>"; exit 2 ;;
esac

echo
if [ "$fail" -eq 0 ]; then echo "ALL CHECKS PASSED ($STAGE)"; else echo "CHECKS FAILED ($STAGE) - do not flash"; fi
exit "$fail"
