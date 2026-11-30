#!/bin/sh
echo "=== FAILED UNITS ==="
systemctl --failed --no-pager

echo "=== SERVICES ==="
for s in ssh tailscaled cockpit.socket systemd-networkd wmt-pyloader charge-limit.timer; do
  printf "%-20s %s\n" "$s:" "$(systemctl is-active "$s" 2>/dev/null || true)"
done

echo "=== NETWORK ==="
ip -br addr

echo "=== BACKLIGHT TEST ==="
echo "before brightness: $(cat /sys/class/leds/lcd-backlight/brightness 2>/dev/null || echo N/A)"
echo 0 > /sys/class/leds/lcd-backlight/brightness 2>/dev/null || true
echo "after  brightness: $(cat /sys/class/leds/lcd-backlight/brightness 2>/dev/null || echo N/A)"
echo "before fb0/blank:  $(cat /sys/class/graphics/fb0/blank 2>/dev/null || echo N/A)"
echo 1 > /sys/class/graphics/fb0/blank 2>/dev/null || true
echo "after  fb0/blank:  $(cat /sys/class/graphics/fb0/blank 2>/dev/null || echo N/A)"

echo "=== BATTERY & CHARGE LIMIT ==="
echo "capacity:      $(cat /sys/class/power_supply/battery/capacity 2>/dev/null || echo N/A)"
echo "en_power_path: $(cat /proc/mtk_battery_cmd/en_power_path 2>/dev/null || echo N/A)"

echo "=== ZRAM ==="
echo "comp_algorithm: $(cat /sys/block/zram0/comp_algorithm 2>/dev/null || echo N/A)"
which zramctl kmod modprobe 2>/dev/null || true

echo "=== PODMAN ==="
podman info --format 'graph={{.Store.GraphDriverName}} cgroups={{.Host.CgroupVersion}} rootless={{.Host.Security.Rootless}}' 2>&1 || true
