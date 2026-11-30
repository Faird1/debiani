# debiani

Автоматическая сборка (через GitHub Actions) и установка **Debian Bookworm (`arm64`)** на **Redmi 9C / 9C NFC (`xiaomi-blossom`)** без Android.

Основано на ядре [Faird1/kernel_xiaomi_blossom_linux](https://github.com/Faird1/kernel_xiaomi_blossom_linux) (с поддержкой `systemd` и Docker) и базе [99-blossom/alpican](https://github.com/99-blossom/alpican) (`vbmeta`, `lk`, прошивки `/lib/firmware`, `wmt-pyloader` для Wi-Fi и USB-консоль `ttyGS0`).

> [!WARNING]
> Прошивка стирает раздел `userdata`. Перед началом убедись, что на телефоне стоит база **MIUI 12.5**, разблокирован загрузчик, а под рукой есть `mtkclient` или `SP Flash Tool` со стоковой прошивкой на случай хардбрика.

---

## Как собрать и установить (без нагрузки на твой ПК)

### Шаг 1. Собери ядро в GitHub Actions
1. Открой свой форк **[Faird1/kernel_xiaomi_blossom_linux](https://github.com/Faird1/kernel_xiaomi_blossom_linux)** → вкладка **Actions**.
2. Если Actions отключены (так бывает у форков) — нажми **I understand my workflows, go ahead and enable them**.
3. Запусти workflow **Build kernel** (`Run workflow`) и дождись, пока в **Releases** появится релиз с `Image.gz-dtb` и `mt6765.dtb`.

### Шаг 2. Собери образ Debian в GitHub Actions
1. Открой вкладку **Actions** в этом репозитории (**`Faird1/debiani`**).
2. Запусти **Build Debian Image for Redmi 9C NFC** (`Run workflow`).
3. Когда сборка закончится, скачай готовый архив `debiani-bookworm-arm64-*.tar.gz` из **Releases**.

### Шаг 3. Установи с Linux ПК на телефон
1. Установи `fastboot` на Linux ПК:
   ```bash
   sudo apt install -y android-sdk-platform-tools
   ```
2. Распакуй скачанный архив:
   ```bash
   tar -xzf debiani-bookworm-arm64-*.tar.gz
   cd debiani
   ```
3. Переведи телефон в режим **Fastboot** (удерживай **Громкость Вниз + Питание** при включении) и подключи по USB.
4. Запусти установщик:
   ```bash
   chmod +x install.sh
   ./install.sh --i-understand-risk-of-brick
   ```

---

## Первый вход и настройка Wi-Fi

После перезагрузки у тебя будет два способа зайти в систему:

1. **По USB-кабелю (работает сразу, даже без Wi-Fi):**
   На Linux ПК подключись к USB ACM-консоли:
   ```bash
   sudo screen /dev/ttyACM0 115200
   ```
   * Логин: `root`
   * Пароль: `debian` (сразу смени командой `passwd`)

2. **Подключи Wi-Fi через `NetworkManager`:**
   ```bash
   nmcli dev wifi list
   nmcli dev wifi connect "ИМЯ_СЕТИ" password "ПАРОЛЬ"
   ```
   После этого можно подключаться по **SSH** (`ssh root@<IP_телефона>`).
