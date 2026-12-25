#!/bin/sh -e

# menu: Blender
# desc: Blender 3D creation suite

. "$COMMON_SCRIPT"

install_blender() {
    if ! command_exists blender; then
        printf "%b\n" "Installing Blender..."

        install_packages blender
    else
        printf "%b\n" "Blender is already installed."
    fi
}
install_blender
