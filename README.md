# debiani

Облегчённая сборка **Debian Bookworm (`arm64`)** с предустановленными **Tailscale, SSH и Podman (rootful + rootless)** для **Redmi 9C / 9C NFC (`xiaomi-blossom`)** без Android.

Основано на ядре [Faird1/kernel_xiaomi_blossom_linux](https://github.com/Faird1/kernel_xiaomi_blossom_linux) (`systemd`, `TUN`, `cgroups v2`, `zram`, `BINFMT_MISC`, `PSI`, `iptables` + `nf_tables`) и базе [99-blossom/alpican](https://github.com/99-blossom/alpican) (`vbmeta`, `lk`, `/lib/firmware`, `wmt-pyloader` для Wi-Fi и USB-консоль `ttyGS0`).

> [!WARNING]
> Прошивка стирает раздел `userdata`. Перед началом убедись, что на телефоне стоит база **MIUI 12.5**, разблокирован загрузчик, а под рукой есть `mtkclient` или `SP Flash Tool` со стоковой прошивкой на случай хардбрика.

---

## Что внутри образа
* **Минимальный Debian Bookworm `arm64`** (`minbase`, без `doc`/`man` и всех локалей кроме `en` и `ru`), `debian-blossom.img` в формате **Android sparse** для быстрой прошивки
* **Сеть:** лёгкий `systemd-networkd` + `wpa_supplicant` + скрипт `wifi-connect`
* **Память и ресурс eMMC:** `zram` (`zstd`, 50% от ОЗУ), тюнинг `sysctl` под 4 ГБ RAM, логи `journald` и `/var/log` в `tmpfs` (RAM), корень с `noatime,commit=60`
* **24/7 сервер:** запрет сна (`sleep`/`suspend` замаскированы), аппаратный Watchdog (30 сек), авто-гашение экрана, лимит зарядки **50–60%** (`charge-limit.timer`), авто-старт от розетки
* **microSD:** авто-монтирование `/dev/mmcblk1p1` в `/mnt/sdcard` (`nofail`, с поддержкой `exfatprogs`) + скрипт `sdcard-setup` (форматирует SD в `ext4` и переносит `/var/lib/containers` на microSD)
* **Сервисы:** `ssh`, `tailscaled`, `podman` (`crun`, `uidmap`, `fuse-overlayfs`, `slirp4netns`, `iptables`), `cockpit` + `cockpit-podman` (веб-панель на порту `9090`)

---

## Установка с Linux ПК (без нагрузки на твой ПК)

1. Скачай готовый архив `debiani-bookworm-arm64-*.tar.gz` из **[Releases](https://github.com/Faird1/debiani/releases)**.
2. Установи `fastboot`:
   ```bash
   sudo apt install -y android-sdk-platform-tools
   ```
3. Распакуй архив:
   ```bash
   tar -xzf debiani-bookworm-arm64-*.tar.gz
   cd debiani
   ```
4. Переведи телефон в **Fastboot** (**Громкость Вниз + Питание**), подключи по USB и запусти:
   ```bash
   chmod +x install.sh
   ./install.sh --i-understand-risk-of-brick
   ```

---

## Первый вход, Wi-Fi и Tailscale

1. Подключись с Linux ПК по USB-кабелю:
   ```bash
   sudo screen /dev/ttyACM0 115200
   ```
   * Логин: `root`
   * Пароль: `debian` (смени командой `passwd`)

2. Подключи Wi-Fi:
   ```bash
   wifi-connect "ИМЯ_СЕТИ" "ПАРОЛЬ"
   ```

3. Подними Tailscale:
   ```bash
   tailscale up
   ```
   После этого можно заходить по **SSH** через Tailscale IP или локальный IP телефона.
