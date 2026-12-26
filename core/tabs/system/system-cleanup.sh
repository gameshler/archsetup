#!/usr/bin/env bash

# menu: System Cleanup
# desc: Remove orphans and clear package caches

. "$COMMON_SCRIPT"

set -euo pipefail

remove_orphans() {
    local orphans
    mapfile -t orphans < <(pacman -Qtdq)
    [ "${#orphans[@]}" -gt 0 ] || return 0

    sudo "$PACKAGER" -Rns --noconfirm "${orphans[@]}" ||
        printf "%b\n" "Orphaned packages could not be removed."
}

cleanup_system() {

    printf "%b\n" "Performing system cleanup..."

    case "$PACKAGER" in
    pacman)
        sudo "$PACKAGER" -Sc --noconfirm
        remove_orphans
        ;;
    *)
        printf "%b\n" "Unsupported package manager: ${PACKAGER}. Skipping."
        ;;
    esac
}

# Even root cannot read some paths, such as the /tmp/.mount_* directory of a
# running AppImage, and under set -e find's error would end the whole script.
delete_stale_files() {
    [ -d "$1" ] || return 0

    sudo find "$1" -xdev -type f -atime +5 -delete ||
        printf "%b\n" "Some files in $1 could not be accessed and were skipped."
}

common_cleanup() {
    delete_stale_files /var/tmp
    delete_stale_files /tmp

    [ -d /var/log ] &&
        sudo find /var/log -type f -name "*.log" ! -name "archsetup-install*.log" ! -name "pacman.log" -exec truncate -s 0 {} \;

    if [ "$INIT_MANAGER" = "systemctl" ]; then
        sudo journalctl --vacuum-time=3d
    fi
}

clean_data() {
    printf "%b" "Clean up old cache files and empty the trash? (y/N): "
    read -r clean_response
    case $clean_response in
    y | Y)
        printf "%b\n" "Cleaning up old cache files and emptying trash..."
        if [ -d "$HOME/.cache" ]; then
            find "$HOME/.cache/" -type f -atime +5 -delete ||
                printf "%b\n" "Some cache files could not be accessed and were skipped."
        fi
        if [ -d "$HOME/.local/share/Trash" ]; then
            find "$HOME/.local/share/Trash" -mindepth 1 -delete
        fi
        printf "%b\n" "Cache and trash cleanup completed."
        ;;
    *)
        printf "%b\n" "Skipping cache and trash cleanup."
        ;;
    esac
}

main() {
    cleanup_system
    common_cleanup
    clean_data
}

main
