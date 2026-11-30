#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
WHITE='\033[1;37m'
NC='\033[0m'

command -v fastboot >/dev/null 2>&1 || {
    echo -e "${RED}>> Error: fastboot not found. Install android-sdk-platform-tools / android-tools.${NC}"
    exit 1
}

TARGET="angelican"
CONFIRM_FLAG="--i-understand-risk-of-brick"

confirmed=0
skip_verification=0
for arg in "$@"; do
    if [[ "$arg" == "$CONFIRM_FLAG" ]]; then
        confirmed=1
    elif [[ "$arg" == "--skip-device-verification" ]]; then
        skip_verification=1
    fi
done

if [[ $confirmed -ne 1 ]]; then
    echo -e "${RED}>> WARNING: This operation may permanently damage your device.${NC}"
    printf "${RED}
    You are solely responsible for any damage, bricking, or data loss.
    Make sure you have MIUI 12.5 base installed and mtkclient / SP Flash Tool ready.
    ${NC}\n"
    echo -e "${YELLOW}>> If you understand the risks, run:${NC}"
    echo -e "${YELLOW}     $0 $CONFIRM_FLAG${NC}"
    exit 1
fi

for req in boot.img debian-blossom.img vbmeta.img; do
    if [[ ! -f "$req" ]]; then
        echo -e "${RED}>> Error: required file '$req' not found in current directory.${NC}"
        exit 1
    fi
done

if [[ $skip_verification -eq 1 ]]; then
    echo -e "${YELLOW}>> Skipping device verification as requested.${NC}"
else
    echo -e "${YELLOW}>> Waiting for device in fastboot mode...${NC}"
    FASTBOOT_OUTPUT=$(fastboot getvar product 2>&1)
    DEVICE_PRODUCT=$(echo "$FASTBOOT_OUTPUT" | grep -i "product:" | head -n1 | sed 's/.*product: //i' | tr -d '\r' | tr '[:upper:]' '[:lower:]' | xargs || true)

    if [[ -z "$DEVICE_PRODUCT" ]]; then
        echo -e "${RED}>> FATAL ERROR: Could not detect device in fastboot mode.${NC}"
        echo "$FASTBOOT_OUTPUT"
        exit 1
    fi

    if [[ "$DEVICE_PRODUCT" != "$TARGET" ]]; then
        echo -e "${RED}>> Device mismatch: expected '$TARGET', detected '$DEVICE_PRODUCT'.${NC}"
        echo -e "${YELLOW}>> Re-run with --skip-device-verification if you have another blossom variant.${NC}"
        exit 1
    fi

    echo -e "${GREEN}>> Device verified: $DEVICE_PRODUCT${NC}"
fi

echo -ne "${YELLOW}>> Flash Debian to Redmi 9C NFC (userdata WILL BE ERASED)? [y/N] ${NC}"
read -r ans
if [[ "$ans" != "y" && "$ans" != "Y" ]]; then
    echo -e "${RED}>> Aborted.${NC}"
    exit 1
fi

echo
echo -e "${WHITE}>> Which LK bootloader?${NC}"
echo -e "${WHITE}>> 1) lk_blossom_R.img (standard Alpican LK)${NC}"
echo -e "${WHITE}>> 2) oem-cdms-logo-lk.img (use if dm-verity corruption appears; runs fastboot oem cdms)${NC}"
echo -e "${WHITE}>> 3) Skip LK flash (if already flashed from Alpican)${NC}"
echo -ne "${WHITE}>> Choice [1-3]: ${NC}"
read -r lk_choice

DO_LK=1
DO_CDMS=0
case $lk_choice in
    1) LK_FILE="lk_blossom_R.img" ;;
    2) LK_FILE="oem-cdms-logo-lk.img"; DO_CDMS=1 ;;
    3) DO_LK=0 ;;
    *) echo -e "${RED}>> Aborted.${NC}"; exit 1 ;;
esac

echo
echo -e "${WHITE}>> Flash Alpican boot logo?${NC}"
echo -e "${WHITE}>> 1) logo_redmi_alpine.bin${NC}"
echo -e "${WHITE}>> 2) Skip logo partition${NC}"
echo -ne "${WHITE}>> Choice [1-2]: ${NC}"
read -r logo_choice

DO_LOGO=0
case $logo_choice in
    1) LOGO_FILE="logo_redmi_alpine.bin"; DO_LOGO=1 ;;
    2) DO_LOGO=0 ;;
    *) echo -e "${RED}>> Aborted.${NC}"; exit 1 ;;
esac

echo
echo -e "${YELLOW}>> Flashing empty vbmeta...${NC}"
fastboot flash vbmeta vbmeta.img

echo -e "${YELLOW}>> Flashing Debian rootfs to userdata...${NC}"
fastboot flash userdata debian-blossom.img

if [[ $DO_LK -eq 1 && -f "$LK_FILE" ]]; then
    echo -e "${YELLOW}>> Flashing LK ($LK_FILE)...${NC}"
    fastboot flash lk "$LK_FILE"
fi

if [[ $DO_LOGO -eq 1 && -f "$LOGO_FILE" ]]; then
    echo -e "${YELLOW}>> Flashing logo ($LOGO_FILE)...${NC}"
    fastboot flash logo "$LOGO_FILE"
fi

echo -e "${YELLOW}>> Flashing Debian boot.img...${NC}"
fastboot flash boot boot.img

if [[ $DO_CDMS -eq 1 ]]; then
    echo -e "${YELLOW}>> Rebooting into bootloader to run fastboot oem cdms...${NC}"
    fastboot reboot bootloader
    fastboot oem cdms
fi

# Отключаем off-mode-charge (если поддерживается LK), чтобы телефон сам стартовал от розетки
fastboot oem off-mode-charge 0 2>/dev/null || true

echo
echo -e "${GREEN}>> Done! Rebooting into Debian...${NC}"
fastboot reboot
