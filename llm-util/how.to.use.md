# How to use the local LLM setup

This is the quick tour. Full details (hardware, env vars, internals, troubleshooting) are in [setup.md](setup.md).

---

## Fresh install of the server (Arch Linux)

```bash
git clone <this repo> ~/01_llm && cd ~/01_llm && ./install.sh
```
- **Installs:** llama.cpp (AUR) and opencode.
- **Asks for:** the model directory, the port (bound to 127.0.0.1 only) and a Hugging Face token. The token prompt is skipped if `HF_TOKEN` is already set.
- **Sets up:** `~/.config/llama/*`, the systemd user service and the `~/.bashrc` exports. It also links `llm` into `~/.local/bin` and runs `llm sync`.

It is safe to re-run: current values are offered as defaults, and files are backed up as `*.bak` before changes. The tracked model list is `config/models.ini`. Remote machines don't need it; see [Setting up a remote machine](#setting-up-a-remote-machine).

---

## Is `llm` in my PATH?

On **darkserv**, yes. `~/.local/bin` is on PATH (via `~/.bashrc`), and `~/.local/bin/llm` is a symlink to `~/01_llm/bin/llm`. Edits to the script take effect immediately.

Models are stored in `/workspace/03_models` (`LLAMA_CACHE` and `HF_HUB_CACHE`).

---

## On darkserv (the GPU machine)

The server runs on its own as the systemd user service `llama-server` (listens on `127.0.0.1:8080` only, API key required; no port is exposed), so there's nothing to start by hand.

```bash
llm ls                                   # models the server knows + which is loaded
llm pull unsloth/Qwen3-14B-GGUF:Q6_K     # add a model (download + test-load + update opencode)
llm pull <repo:quant> --name foo --ctx 65536   # fixed context; default is auto (max that fits)
llm rm qwen3-14b-q6_k --delete-files     # remove a model and its files
llm sync --default qwen3.6-35b-a3b       # rewrite opencode config / change default model
opencode                                 # already configured; /models to switch
```

If something looks wrong:
```bash
systemctl --user status llama-server
systemctl --user restart llama-server
journalctl --user -u llama-server -f
```

One-time, needs sudo, so the server runs even when you're not logged in:
```bash
sudo loginctl enable-linger saleh
```

---

## Setting up a remote machine

**Everything goes through ssh. No port on darkserv is exposed.** The remote uses only your existing ssh setup:
- `llm sync` fetches config over ssh.
- `llm opencode` opens an ssh port forward (`ssh -L`) and runs opencode through it.

You only need to copy **one file**, the `llm` script. Below, `<alias>` is whatever you type after `ssh` to reach darkserv.

```bash
mkdir -p ~/.local/bin
scp <alias>:01_llm/bin/llm ~/.local/bin/llm
chmod +x ~/.local/bin/llm
llm sync <alias>
llm opencode
```

What `llm sync <alias>` does:
1. It runs `ssh <alias> ~/.local/bin/llm export`, which returns darkserv's port, API key and model list.
2. It saves the key to `~/.config/llama/darkserv.key` (`chmod 600`).
3. It writes a `darkserv` provider into `~/.config/opencode/opencode.json`, pointing at `http://127.0.0.1:8080/v1`, the local end of the tunnel. Other providers are left alone, and the previous file is saved as `opencode.json.bak`.
4. It remembers `<alias>` in `~/.config/llama/client.json`.

What `llm opencode` does: it opens `ssh -N -L 127.0.0.1:8080:127.0.0.1:8080 <alias>`, runs opencode (any arguments are passed through), and closes the tunnel when opencode exits.

If you prefer plain `opencode`, keep `llm tunnel` running in another terminal. It holds the forward open and reconnects if it drops.

Remote requirements: Python 3.9+, opencode, and `ssh <alias>` working. Make sure `~/.local/bin` is on the remote's PATH.

---

## Everyday use from the remote

```bash
llm opencode                                # tunnel + opencode
llm sync                                    # refresh opencode + list models (* = default)
llm sync --default <name>                   # make <name> opencode's default model
llm remote ls                               # list darkserv's models
llm remote pull unsloth/Qwen3-14B-GGUF:Q6_K # add a model on darkserv, then sync locally
llm remote rm <name> --delete-files
```

On the remote, `llm pull`, `llm rm` and `llm ls` are forwarded to darkserv automatically, so `llm ls` works the same as `llm remote ls`.

`pull` needs a Hugging Face **GGUF** repo with a quant: `OWNER/REPO-GGUF:QUANT`. Ollama tags such as `qwen3:14b` and MLX models (Apple Silicon only) don't work with llama.cpp and are refused before anything changes.

When you switch models in opencode, darkserv swaps that model onto the GPU. The first reply after a switch takes about 20–30 s.

---

## VS Code: Continue extension (`Continue.continue`)

1. Install **Continue** from the VS Code extensions marketplace.
2. Run `llm sync`, then `llm tunnel` (keep it running).
3. In Continue, pick a `… @ darkserv` model.

---

## If the remote can't connect

| Problem | Fix |
|---|---|
| `ssh tunnel … failed (is local port 8080 free?)` | the remote already uses 8080: `export LLM_TUNNEL_PORT=18080` in its `~/.bashrc`, then `llm sync` |
| opencode: connection refused | the tunnel isn't up. Start with `llm opencode`, or run `llm tunnel` alongside |
| `HTTP 401` | the key changed: `llm sync` |
| `Model unavailable` in opencode | `llm sync` |
| server gone after a darkserv reboot | `sudo loginctl enable-linger saleh` on darkserv |
