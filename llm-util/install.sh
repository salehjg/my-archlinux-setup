#!/usr/bin/env bash
# install.sh — set up the GPU server (Arch Linux): installs llama.cpp (AUR) + opencode, writes
# ~/.config/llama/*, the systemd user service, ~/.bashrc exports, and links `llm` into ~/.local/bin.
# Remote machines don't run this; they only need opencode, the `llm` script and `llm sync <ssh-host>`.
#
# Safe to re-run: existing values are offered as defaults, files are backed up before edits.
# Nothing ever listens on anything but 127.0.0.1; clients come in over ssh (`ssh -L`).
set -euo pipefail

REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
CONF="$HOME/.config/llama"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT="$UNIT_DIR/llama-server.service"
BASHRC="$HOME/.bashrc"
BIN="$HOME/.local/bin"

# ---------- helpers ----------

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# ask VAR "question" [default]
ask() {
    local __var=$1 __q=$2 __def=${3-} __ans
    if [[ -n $__def ]]; then read -rp "$__q [$__def]: " __ans
    else read -rp "$__q: " __ans; fi
    printf -v "$__var" '%s' "${__ans:-$__def}"
}

# ask_secret VAR "question" — empty answer keeps whatever VAR already holds
ask_secret() {
    local __var=$1 __q=$2 __ans hint=""
    [[ -n ${!__var-} ]] && hint=" (Enter keeps the current one)"
    read -rsp "$__q$hint: " __ans; echo
    [[ -n $__ans ]] && printf -v "$__var" '%s' "$__ans"
    return 0
}

# confirm "question" [y|n]
confirm() {
    local def=${2:-y} ans
    read -rp "$1 [$([[ $def == y ]] && echo Y/n || echo y/N)]: " ans
    [[ ${ans:-$def} =~ ^[Yy] ]]
}

backup() { [[ -e $1 ]] && cp -a "$1" "$1.bak" || true; }

# set_export VAR VALUE: replace an existing `export VAR=` line in ~/.bashrc, or append one
set_export() {
    local line="export $1=$(printf '%q' "$2")"
    if grep -q "^export $1=" "$BASHRC" 2>/dev/null; then
        local tmp; tmp=$(mktemp)
        awk -v k="export $1=" -v l="$line" 'index($0, k) == 1 { print l; next } { print }' "$BASHRC" >"$tmp"
        cat "$tmp" >"$BASHRC"; rm -f "$tmp"
    else
        printf '%s\n' "$line" >>"$BASHRC"
    fi
}

ensure_path() {
    if ! grep -qE '^[^#]*PATH=.*\.local/bin' "$BASHRC" 2>/dev/null; then
        printf '%s\n' 'export PATH="$HOME/.local/bin:$PATH"' >>"$BASHRC"
        say "added ~/.local/bin to PATH in ~/.bashrc"
    fi
}

aur_helper() {
    local h
    for h in yay paru; do command -v "$h" >/dev/null && { echo "$h"; return; }; done
    confirm "No AUR helper found. Bootstrap yay (needs sudo, git, base-devel)?" || die "an AUR helper is required"
    sudo pacman -S --needed --noconfirm git base-devel >&2
    local d; d=$(mktemp -d)
    git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$d/yay-bin" >&2
    (cd "$d/yay-bin" && makepkg -si --noconfirm) >&2
    rm -rf "$d"
    echo yay
}

link_llm() {
    mkdir -p "$BIN"
    chmod +x "$REPO/bin/llm"
    ln -sfn "$REPO/bin/llm" "$BIN/llm"
    say "linked $BIN/llm -> $REPO/bin/llm"
}

install_opencode() {
    if command -v opencode >/dev/null; then
        say "opencode already installed ($(opencode --version 2>/dev/null || echo '?'))"
    else
        say "installing opencode"
        sudo pacman -S --needed --noconfirm opencode
    fi
}

setup_server() {
    command -v nvidia-smi >/dev/null || warn "nvidia-smi not found: install the NVIDIA driver (nvidia / nvidia-open + nvidia-utils) first"

    # llama.cpp
    if command -v llama-server >/dev/null; then
        say "llama-server already installed: $(pacman -Qoq "$(command -v llama-server)" 2>/dev/null || command -v llama-server)"
    else
        local helper pkg
        helper=$(aur_helper)
        echo "llama.cpp packages (CUDA):"
        echo "  1) llama.cpp-cuda-aidock-bin  prebuilt, CUDA 12.8 (the one darkserv uses; fast install)"
        echo "  2) llama.cpp-cuda-git         built from source (needs the cuda package; takes a long time)"
        ask pkg "Which one" 1
        case $pkg in
            1) pkg=llama.cpp-cuda-aidock-bin ;;
            2) pkg=llama.cpp-cuda-git ;;
        esac
        "$helper" -S --needed "$pkg"
        command -v llama-server >/dev/null || die "llama-server still not on PATH after installing $pkg"
    fi
    install_opencode

    # questions
    local models port hf_token="" api_key=""
    ask models "Where should model files be stored" "${LLAMA_CACHE:-$HOME/models}"
    models=${models/#\~/$HOME}
    ask port "Port for llama-server (bound to 127.0.0.1 only)" "${LLM_PORT:-8080}"
    [[ $port =~ ^[0-9]+$ ]] || die "port must be a number"

    # a token already defined in the shell (or ~/.bashrc) is used as-is: no prompt, ~/.bashrc untouched.
    # It is still copied into $CONF/env because the systemd service doesn't see shell variables.
    local var
    for var in HF_TOKEN HUGGING_FACE_HUB_TOKEN; do
        if [[ -n ${!var-} ]]; then
            hf_token=${!var}
        elif grep -q "^export $var=" "$BASHRC" 2>/dev/null; then
            hf_token=$(bash -c "source \"$BASHRC\" >/dev/null 2>&1; printf %s \"\${$var-}\"" </dev/null)
        fi
        if [[ -n $hf_token ]]; then
            say "$var detected in your environment; skipping the token prompt"
            break
        fi
    done
    if [[ -z $hf_token ]]; then
        [[ -f $CONF/env ]] && hf_token=$(sed -n 's/^HF_TOKEN=//p' "$CONF/env")
        echo "A Hugging Face token is optional: only needed for gated/private repos and higher rate limits."
        echo "Create one at https://huggingface.co/settings/tokens (read access is enough)."
        ask_secret hf_token "Hugging Face token"
    fi

    mkdir -p "$CONF" "$models"
    chmod 700 "$CONF"

    # api key: the server requires it even on 127.0.0.1, so other local users can't use the GPU
    if [[ -s $CONF/api-key ]] && ! confirm "Generate a new API key? (remote clients must re-run \`llm sync\`)" n; then
        say "keeping existing API key"
    else
        api_key=$(openssl rand -hex 32 2>/dev/null || head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')
        (umask 077; printf '%s\n' "$api_key" >"$CONF/api-key")
        say "wrote $CONF/api-key"
    fi

    # env file read by the systemd unit (secrets stay out of the unit file)
    (umask 077; {
        [[ -n $hf_token ]] && printf 'HF_TOKEN=%s\n' "$hf_token"
        [[ $port != 8080 ]] && printf 'LLM_PORT=%s\n' "$port"
        true
    } >"$CONF/env")
    say "wrote $CONF/env"

    # model list
    if [[ ! -f $CONF/models.ini ]]; then
        if [[ -f $REPO/config/models.ini ]] && confirm "Use the model list from the repo ($(grep -c '^\[[^*]' "$REPO/config/models.ini") models, downloaded on first use)?"; then
            cp "$REPO/config/models.ini" "$CONF/models.ini"
        fi
    elif [[ -f $REPO/config/models.ini ]] && ! cmp -s "$REPO/config/models.ini" "$CONF/models.ini"; then
        if confirm "Replace $CONF/models.ini with the repo copy? (current one is backed up)" n; then
            backup "$CONF/models.ini"
            cp "$REPO/config/models.ini" "$CONF/models.ini"
            rm -f "$CONF/fitted.json"  # measured context sizes belong to the old list
        fi
    fi

    link_llm

    # ~/.bashrc
    if confirm "Add LLAMA_CACHE / HF_HUB_CACHE exports to ~/.bashrc?"; then
        backup "$BASHRC"
        touch "$BASHRC"
        ensure_path
        set_export LLAMA_CACHE "$models"
        set_export HF_HUB_CACHE "$models"
        if [[ $port != 8080 ]]; then set_export LLM_PORT "$port"
        else sed -i '/^export LLM_PORT=/d' "$BASHRC"; fi
        say "updated ~/.bashrc (backup: ~/.bashrc.bak)"
    fi

    # systemd user service
    mkdir -p "$UNIT_DIR"
    backup "$UNIT"
    cat >"$UNIT" <<EOF
[Unit]
Description=llama.cpp router server (models from ~/.config/llama/models.ini)
After=network-online.target

[Service]
EnvironmentFile=-%h/.config/llama/env
Environment="LLAMA_CACHE=$models"
ExecStart=%h/.local/bin/llm serve
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF
    say "wrote $UNIT"
    systemctl --user daemon-reload
    systemctl --user enable llama-server >/dev/null
    systemctl --user restart llama-server
    say "llama-server enabled and (re)started"

    if [[ $(loginctl show-user "$USER" -P Linger 2>/dev/null) != yes ]]; then
        if confirm "Enable lingering so the server runs without you being logged in (needs sudo)?"; then
            sudo loginctl enable-linger "$USER"
        fi
    fi

    # point the local opencode at the server
    if command -v opencode >/dev/null && grep -q '^\[[^*]' "$CONF/models.ini" 2>/dev/null; then
        say "configuring opencode"
        for _ in $(seq 30); do
            curl -sf "http://127.0.0.1:$port/health" >/dev/null 2>&1 && break
            sleep 1
        done
        LLM_PORT=$port LLAMA_CACHE=$models "$BIN/llm" sync || warn "\`llm sync\` failed; run it once the server is up"
    fi

    cat <<EOF

Done. Open a new shell (or \`source ~/.bashrc\`), then:
  llm ls                                  models and status
  llm pull unsloth/Qwen3-14B-GGUF:Q6_K    add a model (context is sized automatically)
  journalctl --user -u llama-server -f    server logs
On a remote machine: install opencode, copy bin/llm to ~/.local/bin/llm, run \`llm sync <ssh-host>\`.

Models used on darkserv (RTX 5060 Ti 16 GB); pull them with:
  llm pull unsloth/Qwen3.8-27B-GGUF:UD-Q3_K_XL --name qwen3.8-27b          # dense, ~68k ctx, 12.3 GB
  llm pull unsloth/Qwen3.6-35B-A3B-GGUF:UD-IQ4_XS --name qwen3.6-35b-a3b   # MoE, 262k ctx, 17.7 GB
EOF
}

# ---------- main ----------

[[ -f /etc/arch-release ]] || warn "this doesn't look like Arch Linux; package steps may fail"
[[ $EUID -ne 0 ]] || die "run as your normal user, not root (sudo is used where needed)"
[[ -f $REPO/bin/llm ]] || die "can't find $REPO/bin/llm; run this from the repo"

setup_server
