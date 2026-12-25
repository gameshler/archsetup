#!/bin/sh -e

# menu: T3 Code
# desc: Desktop app for running coding agents

. "$COMMON_SCRIPT"

install_t3code() {
    if ! command_exists t3code; then
        printf "%b\n" "Installing T3 Code..."

        install_packages --aur t3code-bin
    else
        printf "%b\n" "T3 Code is already installed."
    fi
}
install_t3code
