#!/usr/bin/env bash
set -euo pipefail

# Сборка облегчённого образа Debian Bookworm (arm64) для Redmi 9C NFC (xiaomi-blossom)
# Включено: SSH, Tailscale, Podman (rootful + rootless), Cockpit + cockpit-podman, zram, exfatprogs,
#           лимит зарядки 50-60%, запрет сна + watchdog, гашение экрана, логи в RAM, авто-SD.

if [[ $EUID -ne 0 ]]; then
  echo "Ошибка: запусти скрипт через sudo (нужно для debootstrap и mount)."
  exit 1
fi

ARCH="arm64"
SUITE="bookworm"
MIRROR="http://deb.debian.org/debian"
IMG_NAME="debian-blossom.img"
IMG_SIZE_MB="${IMG_SIZE_MB:-3072}"
MOUNT_DIR="/mnt/debian-blossom"
HOSTNAME="redmi9c-debian"
ROOT_PASS="debian"

for cmd in debootstrap qemu-aarch64-static mkfs.ext4; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Ошибка: не найдена утилита '$cmd'. Установи debootstrap, qemu-user-static, e2fsprogs."
    exit 1
  fi
done

echo "[1/7] Создаю пустой образ ${IMG_NAME} (${IMG_SIZE_MB} МБ)..."
truncate -s "${IMG_SIZE_MB}M" "$IMG_NAME"
mkfs.ext4 -F -L rootfs "$IMG_NAME"

mkdir -p "$MOUNT_DIR"
mount -o loop "$IMG_NAME" "$MOUNT_DIR"

cleanup() {
  echo "Размонтирую ${MOUNT_DIR}..."
  umount -lf "$MOUNT_DIR/dev/pts" 2>/dev/null || true
  umount -lf "$MOUNT_DIR/dev" 2>/dev/null || true
  umount -lf "$MOUNT_DIR/proc" 2>/dev/null || true
  umount -lf "$MOUNT_DIR/sys" 2>/dev/null || true
  umount -lf "$MOUNT_DIR" 2>/dev/null || true
}
trap cleanup EXIT

echo "[2/7] Запускаю debootstrap --variant=minbase (${SUITE} / ${ARCH})..."
debootstrap --arch="$ARCH" --variant=minbase --foreign "$SUITE" "$MOUNT_DIR" "$MIRROR"

cp /usr/bin/qemu-aarch64-static "$MOUNT_DIR/usr/bin/"

echo "[3/7] Завершаю второй этап debootstrap..."
chroot "$MOUNT_DIR" /debootstrap/debootstrap --second-stage

echo "[4/7] Настраиваю систему и устанавливаю пакеты..."
mount --bind /dev "$MOUNT_DIR/dev"
mount --bind /dev/pts "$MOUNT_DIR/dev/pts"
mount -t proc /proc "$MOUNT_DIR/proc"
mount -t sysfs /sys "$MOUNT_DIR/sys"

# Исключаем doc/man/info и все локали кроме en и ru
mkdir -p "$MOUNT_DIR/etc/dpkg/dpkg.cfg.d"
cat << 'EOF' > "$MOUNT_DIR/etc/dpkg/dpkg.cfg.d/01_nodoc"
path-exclude=/usr/share/doc/*
path-exclude=/usr/share/man/*
path-exclude=/usr/share/info/*
path-exclude=/usr/share/locale/*
path-include=/usr/share/locale/en*
path-include=/usr/share/locale/ru*
EOF

cat << EOF > "$MOUNT_DIR/etc/apt/sources.list"
deb ${MIRROR} ${SUITE} main contrib non-free non-free-firmware
deb ${MIRROR} ${SUITE}-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security ${SUITE}-security main contrib non-free non-free-firmware
EOF

echo "$HOSTNAME" > "$MOUNT_DIR/etc/hostname"
cat << EOF > "$MOUNT_DIR/etc/hosts"
127.0.0.1 localhost
127.0.1.1 ${HOSTNAME}
EOF

cat << 'EOF' > "$MOUNT_DIR/etc/fstab"
/dev/mmcblk0p41  /            ext4   defaults,noatime,commit=60                          0  1
/dev/mmcblk1p1   /mnt/sdcard  auto   defaults,nofail,noatime,x-systemd.device-timeout=5  0  2
tmpfs            /tmp         tmpfs  nodev,nosuid,size=512M                              0  0
tmpfs            /var/log     tmpfs  nodev,nosuid,mode=0755,size=128M                    0  0
EOF
mkdir -p "$MOUNT_DIR/mnt/sdcard"

cp -L /etc/resolv.conf "$MOUNT_DIR/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' > "$MOUNT_DIR/usr/sbin/policy-rc.d"
chmod +x "$MOUNT_DIR/usr/sbin/policy-rc.d"

mkdir -p "$MOUNT_DIR/usr/share/keyrings" "$MOUNT_DIR/etc/apt/sources.list.d"
curl -fsSL https://pkgs.tailscale.com/stable/debian/bookworm.noarmor.gpg \
  -o "$MOUNT_DIR/usr/share/keyrings/tailscale-archive-keyring.gpg"

chroot "$MOUNT_DIR" /bin/bash -c "
  set -e
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends \
    systemd systemd-sysv systemd-resolved dbus udev \
    openssh-server sudo curl ca-certificates python3 e2fsprogs exfatprogs fdisk \
    wpasupplicant iw iproute2 iputils-ping \
    iptables \
    podman crun uidmap fuse-overlayfs slirp4netns \
    cockpit cockpit-podman
"

# Восстанавливаем resolv.conf после установки systemd-resolved и ставим tailscale
rm -f "$MOUNT_DIR/etc/resolv.conf"
cp -L /etc/resolv.conf "$MOUNT_DIR/etc/resolv.conf"
curl -fsSL https://pkgs.tailscale.com/stable/debian/bookworm.tailscale-keyring.list \
  -o "$MOUNT_DIR/etc/apt/sources.list.d/tailscale.list"

chroot "$MOUNT_DIR" /bin/bash -c "
  set -e
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends tailscale

  apt-get clean
  rm -rf /var/lib/apt/lists/* /var/cache/apt/* \
         /usr/share/doc/* /usr/share/man/* /usr/share/info/*
  find /usr/share/locale -mindepth 1 -maxdepth 1 ! -name 'en*' ! -name 'ru*' -exec rm -rf {} + 2>/dev/null || true

  echo 'root:${ROOT_PASS}' | chpasswd
  sed -i 's/^#*PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config

  # Ядро 4.19 стабильно работает с iptables-legacy (iptables-nft ломает CNI/Podman)
  update-alternatives --set iptables /usr/sbin/iptables-legacy
  update-alternatives --set ip6tables /usr/sbin/ip6tables-legacy

  # Разрешаем вход root в Cockpit (порт 9090)
  if [ -f /etc/cockpit/disallowed-users ]; then
    sed -i '/^root$/d' /etc/cockpit/disallowed-users
  fi

  systemctl enable ssh
  systemctl enable tailscaled
  systemctl enable cockpit.socket
  systemctl enable systemd-networkd
  systemctl enable systemd-resolved
  systemctl enable serial-getty@ttyGS0.service
  systemctl disable systemd-networkd-wait-online.service || true
  systemctl mask systemd-networkd-wait-online.service

  # Запрет сна для сервера 24/7
  systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
"

rm -f "$MOUNT_DIR/usr/sbin/policy-rc.d"
ln -sf /run/systemd/resolve/stub-resolv.conf "$MOUNT_DIR/etc/resolv.conf"

# Аппаратный Watchdog MediaTek (30 сек)
mkdir -p "$MOUNT_DIR/etc/systemd/system.conf.d"
cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system.conf.d/99-watchdog.conf"
[Manager]
RuntimeWatchdogSec=30s
EOF

# Авто-гашение подсветки экрана на старте (mtk leds требует 1 -> 0 для сброса состояния LK)
cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system/screen-blank.service"
[Unit]
Description=Turn off LCD backlight for headless server
After=local-fs.target

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'for f in /sys/class/leds/lcd-backlight/brightness /sys/class/backlight/*/brightness; do if [ -w "$f" ]; then echo 1 > "$f" 2>/dev/null || true; sleep 0.2; echo 0 > "$f" 2>/dev/null || true; fi; done; [ -w /sys/class/graphics/fb0/blank ] && echo 4 > /sys/class/graphics/fb0/blank 2>/dev/null || true; exit 0'

[Install]
WantedBy=multi-user.target
EOF
mkdir -p "$MOUNT_DIR/etc/systemd/system/multi-user.target.wants"
ln -sf /etc/systemd/system/screen-blank.service \
  "$MOUNT_DIR/etc/systemd/system/multi-user.target.wants/screen-blank.service"

# Настройка zram (2 ГБ на zstd напрямую через zramctl, т.к. CONFIG_ZRAM=y вшит в ядро без modprobe)
cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system/zram-setup.service"
[Unit]
Description=Configure ZRAM swap (2G zstd)
DefaultDependencies=no
After=local-fs.target
Before=swap.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'zramctl /dev/zram0 --algorithm zstd --size 2G && mkswap /dev/zram0 && swapon -p 100 /dev/zram0'
ExecStop=/bin/sh -c 'swapoff /dev/zram0 || true; zramctl --reset /dev/zram0 || true'

[Install]
WantedBy=swap.target
EOF
mkdir -p "$MOUNT_DIR/etc/systemd/system/swap.target.wants"
ln -sf /etc/systemd/system/zram-setup.service \
  "$MOUNT_DIR/etc/systemd/system/swap.target.wants/zram-setup.service"

# Контроль зарядки: отключаем на >= 60%, включаем на <= 50% (через mtk_battery_cmd/current_cmd)
mkdir -p "$MOUNT_DIR/usr/local/sbin"
cat << 'EOF' > "$MOUNT_DIR/usr/local/sbin/charge-limit.sh"
#!/bin/sh
set -eu

CAP_FILE="/sys/class/power_supply/battery/capacity"
[ -r "$CAP_FILE" ] || exit 0
CAP=$(cat "$CAP_FILE")

set_charging() {
  ENABLE="$1"
  if [ -w /proc/mtk_battery_cmd/current_cmd ]; then
    if [ "$ENABLE" -eq 0 ]; then
      echo "0 1" > /proc/mtk_battery_cmd/current_cmd 2>/dev/null || true
    else
      echo "0 0" > /proc/mtk_battery_cmd/current_cmd 2>/dev/null || true
    fi
  fi
  if [ -w /sys/class/power_supply/battery/charging_enabled ]; then
    echo "$ENABLE" > /sys/class/power_supply/battery/charging_enabled 2>/dev/null || true
  fi
}

if [ "$CAP" -ge 60 ]; then
  set_charging 0
elif [ "$CAP" -le 50 ]; then
  set_charging 1
fi
EOF
chmod +x "$MOUNT_DIR/usr/local/sbin/charge-limit.sh"

cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system/charge-limit.service"
[Unit]
Description=Maintain battery charge between 50% and 60%

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/charge-limit.sh
EOF

cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system/charge-limit.timer"
[Unit]
Description=Check battery charge every 60 seconds

[Timer]
OnBootSec=15s
OnUnitActiveSec=60s

[Install]
WantedBy=timers.target
EOF
mkdir -p "$MOUNT_DIR/etc/systemd/system/timers.target.wants"
ln -sf /etc/systemd/system/charge-limit.timer \
  "$MOUNT_DIR/etc/systemd/system/timers.target.wants/charge-limit.timer"

# Настройка DHCP для wlan0 через systemd-networkd
mkdir -p "$MOUNT_DIR/etc/systemd/network"
cat << 'EOF' > "$MOUNT_DIR/etc/systemd/network/20-wlan.network"
[Match]
Name=wlan0

[Network]
DHCP=yes
EOF

# Скрипт подключения к Wi-Fi: wifi-connect "SSID" "PASSWORD"
cat << 'EOF' > "$MOUNT_DIR/usr/local/sbin/wifi-connect"
#!/bin/sh
set -eu
if [ "$#" -lt 2 ]; then
  echo "Usage: wifi-connect <SSID> <PASSWORD>"
  exit 1
fi
mkdir -p /etc/wpa_supplicant
wpa_passphrase "$1" "$2" > /etc/wpa_supplicant/wpa_supplicant-wlan0.conf
chmod 600 /etc/wpa_supplicant/wpa_supplicant-wlan0.conf
systemctl enable --now wpa_supplicant@wlan0.service
systemctl restart systemd-networkd
echo "Wi-Fi configured for '$1'. Check IP with: ip -4 addr show wlan0"
EOF
chmod +x "$MOUNT_DIR/usr/local/sbin/wifi-connect"

# Настройка zram (50% RAM на zstd)
mkdir -p "$MOUNT_DIR/etc/default" "$MOUNT_DIR/etc/sysctl.d"
cat << 'EOF' > "$MOUNT_DIR/etc/default/zramswap"
ALGO=zstd
PERCENT=50
PRIORITY=100
EOF

# IP forwarding для проброса портов контейнеров и Tailscale
cat << 'EOF' > "$MOUNT_DIR/etc/sysctl.d/99-containers.conf"
net.ipv4.ip_forward=1
net.ipv6.conf.all.forwarding=1
EOF

# Оптимизация памяти и I/O для 4 ГБ ОЗУ + zram + eMMC
cat << 'EOF' > "$MOUNT_DIR/etc/sysctl.d/99-performance.conf"
vm.swappiness=100
vm.vfs_cache_pressure=50
vm.dirty_background_ratio=5
vm.dirty_ratio=15
EOF

# Логи journald в RAM
mkdir -p "$MOUNT_DIR/etc/systemd/journald.conf.d"
cat << 'EOF' > "$MOUNT_DIR/etc/systemd/journald.conf.d/99-volatile.conf"
[Journal]
Storage=volatile
RuntimeMaxUse=64M
EOF

# Скрипт подготовки microSD под ext4 и переноса хранилища Podman на microSD
cat << 'EOF' > "$MOUNT_DIR/usr/local/sbin/sdcard-setup"
#!/bin/sh
set -eu
DEV="/dev/mmcblk1p1"
MNT="/mnt/sdcard"

if [ ! -b "$DEV" ]; then
  echo "Error: $DEV not found. Insert microSD card and check lsblk."
  exit 1
fi

echo "WARNING: This will format $DEV as ext4 and move /var/lib/containers to $MNT/containers."
printf "Continue? [y/N]: "
read -r ans
case "$ans" in
  y|Y) ;;
  *) echo "Aborted."; exit 0 ;;
esac

umount "$MNT" 2>/dev/null || true
mkfs.ext4 -F -L sdcard "$DEV"
mkdir -p "$MNT"
mount "$MNT"

mkdir -p "$MNT/containers" "$MNT/data"
if [ -d /var/lib/containers ] && [ ! -L /var/lib/containers ]; then
  cp -a /var/lib/containers/. "$MNT/containers/" 2>/dev/null || true
  rm -rf /var/lib/containers
fi
ln -sT "$MNT/containers" /var/lib/containers

echo "Done! $DEV mounted at $MNT and /var/lib/containers -> $MNT/containers"
EOF
chmod +x "$MOUNT_DIR/usr/local/sbin/sdcard-setup"

# Относительный симлинк для init, чтобы проверка [ -x "$newroot/sbin/init" ] в initramfs проходила до switch_root
ln -sf ../lib/systemd/systemd "$MOUNT_DIR/usr/sbin/init"
ln -sf init "$MOUNT_DIR/usr/sbin/openrc-init"

echo "[5/7] Копирую firmware, wmt-pyloader и модули ядра (если есть)..."
if [[ -d "./firmware" ]]; then
  mkdir -p "$MOUNT_DIR/lib/firmware"
  cp -a ./firmware/. "$MOUNT_DIR/lib/firmware/"
  echo "Прошивки (/lib/firmware) скопированы."
else
  echo "Внимание: папка ./firmware не найдена, пропускаю."
fi

if [[ -d "./wmt-pyloader" ]]; then
  mkdir -p "$MOUNT_DIR/opt/wmt-pyloader"
  cp -a ./wmt-pyloader/. "$MOUNT_DIR/opt/wmt-pyloader/"

  cat << 'EOF' > "$MOUNT_DIR/usr/local/sbin/wmt-pyloader-start.sh"
#!/bin/sh
set -eu

rm -rf /vendor/firmware /system/etc/firmware
mkdir -p /vendor /system/etc
ln -sT /lib/firmware /vendor/firmware
ln -sT /lib/firmware /system/etc/firmware

cd /opt/wmt-pyloader
/usr/bin/python3 src/wmt-pyloader.py &

i=0
while [ "$i" -lt 30 ]; do
  if ip link show wlan0 >/dev/null 2>&1; then
    exit 0
  fi
  sleep 0.5
  i=$((i + 1))
done

echo "Warning: wlan0 did not appear within timeout" >&2
exit 0
EOF
  chmod +x "$MOUNT_DIR/usr/local/sbin/wmt-pyloader-start.sh"

  cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system/wmt-pyloader.service"
[Unit]
Description=MediaTek WMT Pyloader (WiFi firmware loader)
DefaultDependencies=no
After=local-fs.target systemd-udevd.service
Before=network-pre.target wpa_supplicant@wlan0.service systemd-networkd.service
Wants=network-pre.target

[Service]
Type=forking
RemainAfterExit=yes
ExecStart=/usr/local/sbin/wmt-pyloader-start.sh

[Install]
WantedBy=multi-user.target
EOF

  mkdir -p "$MOUNT_DIR/etc/systemd/system/multi-user.target.wants"
  ln -sf /etc/systemd/system/wmt-pyloader.service \
    "$MOUNT_DIR/etc/systemd/system/multi-user.target.wants/wmt-pyloader.service"
  echo "wmt-pyloader установлен и добавлен в автозапуск systemd."
else
  echo "Внимание: папка ./wmt-pyloader не найдена, пропускаю."
fi

if [[ -d "./modules" ]]; then
  mkdir -p "$MOUNT_DIR/lib/modules"
  cp -a ./modules/. "$MOUNT_DIR/lib/modules/"
  echo "Модули ядра скопированы."
fi

echo "[6/7] Добавляю сервис однократного расширения раздела при первом запуске..."
cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system/resize-rootfs.service"
[Unit]
Description=Resize rootfs partition on first boot
After=local-fs.target
ConditionPathExists=!/etc/.rootfs-resized

[Service]
Type=oneshot
ExecStart=/bin/sh -c '/sbin/resize2fs /dev/mmcblk0p41 && touch /etc/.rootfs-resized'

[Install]
WantedBy=multi-user.target
EOF
mkdir -p "$MOUNT_DIR/etc/systemd/system/multi-user.target.wants"
ln -sf /etc/systemd/system/resize-rootfs.service \
  "$MOUNT_DIR/etc/systemd/system/multi-user.target.wants/resize-rootfs.service"

echo "[7/7] Завершаю очистку..."
rm -f "$MOUNT_DIR/usr/bin/qemu-aarch64-static"

echo "Готово! Образ сохранён в ${IMG_NAME}."
