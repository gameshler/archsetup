#!/usr/bin/env bash

# menu: Dev Environment
# desc: Node, Bun, CLI tools, Claude Code and CodeRabbit

. "$COMMON_SCRIPT"

export NVM_DIR="$HOME/.nvm"
export BUN_INSTALL="$HOME/.bun"
# Claude Code and CodeRabbit install here, and CodeRabbit appends to ~/.bashrc
# when it is missing from PATH.
export PATH="$HOME/.local/bin:$PATH"

# nvm is a shell function, never a binary, so `command_exists nvm` is always
# false and the old guard reinstalled everything on every run. Test the files
# the installers actually drop instead.
nvm_installed() { [ -s "$NVM_DIR/nvm.sh" ]; }
bun_installed() { [ -x "$BUN_INSTALL/bin/bun" ] || command_exists bun; }

load_nvm() {
    # shellcheck source=/dev/null
    [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
    # shellcheck source=/dev/null
    [ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"
}

install_cli_tools() {
    # git and unzip are here for the bun and CodeRabbit installers, which exit
    # without them. Node's prebuilt binaries will not start without libatomic.
    local packages=(git unzip libatomic python-pipx ripgrep tldr uv)
    install_packages "${packages[@]}" || return 1

    # pacman keeps calling a package a dependency if another app brought it in,
    # and System Cleanup would remove it as an orphan once that app is gone.
    sudo pacman -D --asexplicit "${packages[@]}" >/dev/null
}

install_pkgs() {
    # PROFILE=/dev/null stops each installer editing ~/.bashrc. That file is a
    # symlink bash-setup.sh regenerates, so appended lines are discarded on the
    # next run - which is why nvm kept vanishing. files/.bashrc activates nvm,
    # bun and ~/.local/bin itself, so nothing here needs to touch it.
    if nvm_installed; then
        printf "%b\n" "nvm is already installed."
    else
        printf "%b\n" "Installing nvm..."
        NVM_VERSION="v0.42.0"
        curl -o- "https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh" |
            PROFILE=/dev/null bash
    fi

    load_nvm

    if bun_installed; then
        printf "%b\n" "bun is already installed."
    else
        printf "%b\n" "Installing bun..."
        curl -fsSL https://bun.com/install | bash
    fi
}

install_claude_code() {
    if command_exists claude; then
        printf "%b\n" "Claude Code is already installed."
        return
    fi

    printf "%b\n" "Installing Claude Code..."
    curl -fsSL https://claude.ai/install.sh | bash
    command_exists claude
}

install_coderabbit() {
    if command_exists coderabbit; then
        printf "%b\n" "CodeRabbit is already installed."
        return
    fi

    printf "%b\n" "Installing CodeRabbit..."
    # CI=1 skips the sign-in and skills prompts, which would stall this tab.
    curl -fsSL https://cli.coderabbit.ai/install.sh | CI=1 sh
    command_exists coderabbit
}

install_node() {
    if ! command_exists nvm && ! nvm_installed; then
        printf "%b\n" "nvm is unavailable; skipping the Node.js install."
        return 1
    fi

    load_nvm

    printf "%b\n" "Installing Node.js v26 via nvm"
    nvm install 26 || return 1
    nvm alias default 26
}

install_node_packages() {
    npm install -g lite-server http-server license gitignore
}

main() {
    local failed=()

    install_cli_tools || exit 1
    install_pkgs
    bun_installed || failed+=("Bun")
    install_claude_code || failed+=("Claude Code")
    install_coderabbit || failed+=("CodeRabbit")
    # A subshell, because a failed AUR helper setup exits instead of returning.
    (install_packages --aur postman-bin) || failed+=("Postman")
    { install_node && install_node_packages; } || failed+=("Node.js packages")

    dotfiles=(.gitignore .gitconfig)

    for dotfile in "${dotfiles[@]}"; do
        src="$FILES/$dotfile"
        dest="$HOME/$dotfile"
        if [ -e "$dest" ]; then
            printf "%b\n" "$dest already exists; leaving it untouched."
        elif [ -f "$src" ]; then
            cp "$src" "$dest"
        else
            echo "Warning: $src not found, skipping."
        fi
    done

    printf "%b\n" "Open a new shell (or run 'exec bash') to pick up the new tools."
    printf "%b\n" "They are only on PATH with the .bashrc from the Bash Environment tab."
    printf "%b\n" "Sign in with 'claude' and 'coderabbit auth login'."

    if [ "${#failed[@]}" -gt 0 ]; then
        printf "%b\n" "These did not install, see the errors above:" >&2
        printf "  %s\n" "${failed[@]}" >&2
        exit 1
    fi
}

main
