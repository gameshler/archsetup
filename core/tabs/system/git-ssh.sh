#!/usr/bin/env bash

# menu: Git SSH Key
# desc: Create a GitHub SSH key and upload it

. "$COMMON_SCRIPT"

# `UseKeychain yes` in ~/.ssh/config and `ssh-add --apple-use-keychain` are
# deliberately absent: OpenSSH on Linux rejects both outright.

SSH_DIR="$HOME/.ssh"
KEY="$SSH_DIR/id_ed25519"
PUB="$KEY.pub"
CONFIG="$SSH_DIR/config"
BACKUP="$CONFIG.archsetup.bak"

# A plain `gh auth login` does not grant this, and adding a key needs it.
KEY_SCOPE="admin:public_key"

key_comment() {
    local email
    email="$(git config --get user.email 2>/dev/null)"

    if [ -n "$email" ]; then
        printf '%s' "$email"
        return 0
    fi

    printf '%s@%s' "$(whoami)" "$(hostnamectl --static 2>/dev/null || hostname -s)"
}

ensure_key() {
    local comment

    if [ -e "$KEY" ] || [ -e "$PUB" ]; then
        printf "%b\n" "An ed25519 key already exists at $KEY; leaving it untouched."
        return 0
    fi

    mkdir -p "$SSH_DIR"
    chmod 700 "$SSH_DIR"

    comment="$(key_comment)"
    printf "%b\n" "Generating an ed25519 key labelled $comment..."

    ssh-keygen -t ed25519 -C "$comment" -f "$KEY" || {
        printf "%b\n" "ssh-keygen failed; no key was written."
        return 1
    }
}

# Some networks drop outbound 22, and a laptop moves between networks, so probing
# once at setup is not enough. GitHub serves SSH on ssh.github.com:443 as well.
# HostKeyAlias keeps checking the host key already trusted for github.com.
GITHUB_ROUTE="  Hostname ssh.github.com
  Port 443
  HostKeyAlias github.com"

GITHUB_SETTINGS="  User git
  AddKeysToAgent yes
  IdentityFile $KEY"

# Earlier versions of this script wrote this block, which connects on port 22.
PORT_22_BLOCK="Host github.com
$GITHUB_SETTINGS"
PORT_443_BLOCK="Host github.com
$GITHUB_ROUTE
$GITHUB_SETTINGS"

has_port_22_block() {
    [[ "$(cat "$CONFIG")" == *"$PORT_22_BLOCK"* ]]
}

switch_to_port_443() {
    local content
    content="$(cat "$CONFIG")"

    cp -p "$CONFIG" "$BACKUP" || {
        printf "%b\n" "Could not back up $CONFIG; it still uses port 22."
        return 1
    }

    printf "%b\n" "Switching the github.com entry in $CONFIG to ssh.github.com:443..."
    printf '%s\n' "${content/"$PORT_22_BLOCK"/"$PORT_443_BLOCK"}" >"$CONFIG" || {
        printf "%b\n" "Could not write $CONFIG. The original is saved at $BACKUP."
        return 1
    }
}

configure_ssh_client() {
    if [ -f "$CONFIG" ] && grep -qE '^[[:space:]]*Host[[:space:]]+.*\bgithub\.com\b' "$CONFIG"; then
        if has_port_22_block; then
            switch_to_port_443
            return
        fi

        printf "%b\n" "$CONFIG already has a github.com entry; leaving it untouched."
        if ! grep -qF "ssh.github.com" "$CONFIG"; then
            printf "%b\n" "If port 22 is blocked, add these lines to that entry:"
            printf '%s\n' "$GITHUB_ROUTE"
        fi
        return 0
    fi

    mkdir -p "$SSH_DIR"
    chmod 700 "$SSH_DIR"

    printf "%b\n" "Adding a github.com block to $CONFIG, using ssh.github.com:443..."

    cat >>"$CONFIG" <<EOF

$PORT_443_BLOCK
EOF

    chmod 600 "$CONFIG"
}

# An agent started with `eval "$(ssh-agent -s)"` dies when this script exits,
# so the key would have to be re-added in every new terminal. openssh ships an
# ssh-agent.service user unit for exactly this; files/.bashrc points
# SSH_AUTH_SOCK at its socket, so enabling it here makes the key persist.
enable_agent() {
    local sock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/ssh-agent.socket"

    if systemctl --user enable --now ssh-agent.service 2>/dev/null; then
        export SSH_AUTH_SOCK="$sock"
        printf "%b\n" "ssh-agent.service enabled; the key stays loaded across terminals."
        return 0
    fi

    printf "%b\n" "No ssh-agent.service user unit available; starting a temporary agent."
    return 1
}

load_key() {
    local agent_status

    [ -f "$KEY" ] || return 1

    enable_agent || true

    ssh-add -l >/dev/null 2>&1
    agent_status=$?

    # 2 means "could not connect to the agent" — fall back to one for this run.
    if [ "$agent_status" -eq 2 ]; then
        printf "%b\n" "Starting ssh-agent..."
        eval "$(ssh-agent -s)" >/dev/null
    fi

    printf "%b\n" "Adding the key to the agent..."
    ssh-add "$KEY" || printf "%b\n" "ssh-add did not load the key."
}

ensure_gh() {
    if command_exists gh; then
        return 0
    fi

    printf "%b\n" "GitHub CLI is not installed; installing it..."
    install_packages github-cli || return 1
    command_exists gh
}

has_key_scope() {
    gh api -i user 2>/dev/null | grep -i '^x-oauth-scopes:' | grep -qF "$KEY_SCOPE"
}

ensure_gh_access() {
    if ! gh auth status --active --hostname github.com >/dev/null 2>&1; then
        printf "%b\n" "Signing in to GitHub. Enter the code shown below in the browser."
        gh auth login --hostname github.com --git-protocol ssh --skip-ssh-key --web --scopes "$KEY_SCOPE"
        return
    fi

    has_key_scope && return 0

    printf "%b\n" "GitHub CLI needs permission to add SSH keys. Enter the code shown below in the browser."
    gh auth refresh --hostname github.com --scopes "$KEY_SCOPE"
}

key_already_uploaded() {
    local material
    material="$(awk '{ print $2 }' "$PUB" 2>/dev/null)"
    [ -n "$material" ] || return 1

    gh api user/keys --jq '.[].key' 2>/dev/null |
        awk '{ print $2 }' |
        grep -qxF -- "$material"
}

# X11 (dwm) and Wayland need different clipboard tools; fall back to printing.
copy_to_clipboard() {
    if [ -n "${WAYLAND_DISPLAY:-}" ] && command_exists wl-copy; then
        wl-copy <"$PUB" && return 0
    fi
    if [ -n "${DISPLAY:-}" ]; then
        command_exists xclip && xclip -selection clipboard <"$PUB" && return 0
        command_exists xsel && xsel --clipboard --input <"$PUB" && return 0
    fi
    return 1
}

manual_upload() {
    printf "%b\n" "Paste this key into https://github.com/settings/ssh/new:"
    cat "$PUB"

    if copy_to_clipboard; then
        printf "%b\n" "It is also on the clipboard."
    fi

    if command_exists xdg-open; then
        xdg-open "https://github.com/settings/ssh/new" >/dev/null 2>&1 || true
    fi

    printf "%b\n" "GitHub accepts the key the moment you save it there."
    read -rp "  Press Enter once the key is saved on GitHub " || true
}

upload_with_gh() {
    local title

    ensure_gh || return 1
    ensure_gh_access || return 1

    if key_already_uploaded; then
        printf "%b\n" "This key is already on the GitHub account; not adding a duplicate."
        return 0
    fi

    title="$(hostnamectl --static 2>/dev/null || hostname -s) (archsetup)"
    printf "%b\n" "Uploading the public key as \"$title\"..."
    gh ssh-key add "$PUB" --type authentication --title "$title"
}

upload_key() {
    [ -f "$PUB" ] || {
        printf "%b\n" "No public key at $PUB; nothing to upload."
        return 1
    }

    upload_with_gh && return 0

    printf "%b\n" "The key could not be uploaded automatically, so add it by hand."
    manual_upload
}

# IdentitiesOnly ignores other keys in the agent, such as one whose file is gone.
greet_github() {
    ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new \
        -o IdentitiesOnly=yes -T git@github.com </dev/null 2>&1
}

github_accepts_key() {
    [[ "$(greet_github)" == *"successfully authenticated"* ]]
}

verify_github() {
    local out

    printf "%b\n" "Verifying authentication against GitHub..."

    out="$(greet_github)"

    case "$out" in
    *"successfully authenticated"*)
        printf "%b\n" "$out"
        printf "%b\n" "GitHub SSH authentication works."
        return 0
        ;;
    esac

    printf "%b\n" "Could not authenticate to GitHub:"
    printf "%b\n" "$out"
    return 1
}

# Repositories cloned from an https:// URL ask for a token on push. This is not
# in ~/.gitconfig because dev-setup.sh skips its own copy when that file exists.
push_https_clones_over_ssh() {
    local git_config="${XDG_CONFIG_HOME:-$HOME/.config}/git/config"
    local rule='url.git@github.com:.pushInsteadOf'

    command_exists git || install_packages git || return 1

    if git config --file "$git_config" --get-all "$rule" 2>/dev/null | grep -qxF "https://github.com/"; then
        return 0
    fi

    mkdir -p "$(dirname "$git_config")"
    git config --file "$git_config" --add "$rule" "https://github.com/" || {
        printf "%b\n" "Could not update $git_config; https:// clones will still ask for a token."
        return 1
    }
    printf "%b\n" "Pushes from https://github.com clones now use SSH too."
}

git_ssh() {
    printf "%b\n" "Setting up the GitHub SSH key..."

    ensure_key || return 1
    configure_ssh_client
    load_key
    github_accepts_key || upload_key
    verify_github || return 1
    push_https_clones_over_ssh
}

git_ssh
