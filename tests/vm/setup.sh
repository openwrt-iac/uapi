#!/bin/sh
set -eu
cd "$(dirname "$0")"

# The daily snapshot of OpenWrt main, whose filename is fixed while its content is not.
IMAGE_URL=https://downloads.openwrt.org/snapshots/targets/x86/64/openwrt-x86-64-generic-ext4-combined.img.gz
IMAGE_GZ=openwrt-main.img.gz
IMAGE=openwrt-main.img
MARKER=.injected-main
KEY=id_ed25519

# -z asks again for the snapshot and leaves the archive alone when the server holds no newer
# one. curl writes no file on that 304.
echo "Downloading $IMAGE_URL"
set --
[ ! -f "$IMAGE_GZ" ] || set -- -z "$IMAGE_GZ"
tries=0
until
	../../tools/fetch-resume.sh "$IMAGE_URL" "$IMAGE_GZ.tmp" "$@" || exit 1
	# A rebuild between two attempts mixes two images. Kept as the archive, it would fail each later
	# run, because -z then finds nothing newer.
	[ ! -f "$IMAGE_GZ.tmp" ] || gunzip -t "$IMAGE_GZ.tmp"
do
	rm -f "$IMAGE_GZ.tmp"
	tries=$((tries + 1))
	[ $tries -lt 3 ] || { echo "The image is damaged after $tries downloads" >&2; exit 1; }
	echo "The image changed during the download, downloading it again"
done
if [ -f "$IMAGE_GZ.tmp" ]; then
	mv "$IMAGE_GZ.tmp" "$IMAGE_GZ"
fi

# A re-download replaces the archive, so decompress and inject again: the
# markers below compare against the archive, not only against each other.
if [ ! -f "$IMAGE" ] || [ "$IMAGE" -ot "$IMAGE_GZ" ]; then
	echo "Decompressing"
	gunzip -k -c "$IMAGE_GZ" > "$IMAGE.tmp"
	mv "$IMAGE.tmp" "$IMAGE"
fi

if [ ! -f "$KEY" ]; then
	echo "Generating SSH keypair"
	ssh-keygen -t ed25519 -N '' -f "$KEY" -C uapi-ci -q
fi

if [ -f "$MARKER" ] && [ "$MARKER" -nt "$KEY.pub" ] && [ "$MARKER" -nt "$IMAGE_GZ" ]; then
	echo "SSH key already injected"
	exit 0
fi

echo "Injecting SSH key into image (requires sudo for loop mount)"
LOOPDEV=$(sudo losetup --find --show --partscan "$PWD/$IMAGE")
cleanup() { sudo umount "$MNT" 2>/dev/null || true; sudo losetup -d "$LOOPDEV" 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true; }
trap cleanup EXIT

MNT=$(mktemp -d)
# OpenWrt combined-ext4 puts the rootfs on partition 2.
sudo mount "${LOOPDEV}p2" "$MNT"

sudo mkdir -p "$MNT/etc/dropbear"
sudo cp "$KEY.pub" "$MNT/etc/dropbear/authorized_keys"
sudo chmod 600 "$MNT/etc/dropbear/authorized_keys"
sudo chown 0:0 "$MNT/etc/dropbear/authorized_keys"

# OpenWrt's default LAN is static 192.168.1.1; QEMU user-mode networking
# hands out 10.0.2.x via DHCP, so we switch LAN to DHCP on first boot.
sudo mkdir -p "$MNT/etc/uci-defaults"
sudo tee "$MNT/etc/uci-defaults/99-uapi-vm-network" >/dev/null <<'UCID'
#!/bin/sh
uci set network.lan.proto='dhcp'
uci delete network.lan.ipaddr 2>/dev/null || true
uci delete network.lan.netmask 2>/dev/null || true
uci commit network
exit 0
UCID
sudo chmod 755 "$MNT/etc/uci-defaults/99-uapi-vm-network"
sudo chown 0:0 "$MNT/etc/uci-defaults/99-uapi-vm-network"

# Replace /etc/init.d/firewall with a no-op stub so uapi's transaction recipe
# can call `firewall reload` end-to-end without fw4 reapplying the stock
# ruleset (which would block QEMU's port-forwarded SSH/HTTP). The reload-
# failure rollback test (12_*) uses /tmp/fw-fail-once to inject a one-shot
# failure into reload_service, and /tmp/fw-run-once to run a command in it
# once, such as a sleep past the time bound of a reload or a commit by another
# writer. nftables is never touched in CI; that's fine
# because the tests are exercising uapi's transaction handling, not fw4 itself.
sudo tee "$MNT/etc/init.d/firewall" >/dev/null <<'FWINIT'
#!/bin/sh /etc/rc.common
START=19
STOP=89
USE_PROCD=1
start_service() { :; }
stop_service()  { :; }
reload_service() {
	if [ -f /tmp/fw-run-once ]; then
		cmd=$(cat /tmp/fw-run-once)
		rm /tmp/fw-run-once
		eval "$cmd"
	fi
	if [ -f /tmp/fw-fail-once ]; then
		rm /tmp/fw-fail-once
		echo "firewall: simulated reload failure" >&2
		return 1
	fi
	return 0
}
FWINIT
sudo chmod 755 "$MNT/etc/init.d/firewall"
sudo chown 0:0 "$MNT/etc/init.d/firewall"

touch "$MARKER"
echo "Image ready"
