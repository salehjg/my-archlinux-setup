# How to use the local LLM setup

This is the quick tour. Full details (hardware, env vars, internals, troubleshooting) are in [setup.md](setup.md).

---

## Fresh install of the server (Arch Linux)

```bash
git clone <this repo> ~/01_llm/my-archlinux-setup && cd ~/01_llm/my-archlinux-setup/llm-util && ./install.sh
```
- **Installs:** llama.cpp (AUR) and opencode.
- **Asks for:** the model directory, the port (bound to 127.0.0.1 only) and a Hugging Face token. The token prompt is skipped if `HF_TOKEN` is already set.
- **Sets up:** `~/.config/llama/*`, the systemd user service and the `~/.bashrc` exports. It also links `llm` into `~/.local/bin` and runs `llm sync`.

It is safe to re-run: current values are offered as defaults, and files are backed up as `*.bak` before changes. The tracked model list is `config/models.ini`. Remote machines don't need it; see [Setting up a remote machine](#setting-up-a-remote-machine).

---

## Is `llm` in my PATH?

On **darkserv**, yes. `~/.local/bin` is on PATH (via `~/.bashrc`), and `~/.local/bin/llm` is a symlink to `~/01_llm/my-archlinux-setup/llm-util/bin/llm`. Edits to the script take effect immediately.

Models are stored in `/workspace/03_models` (`LLAMA_CACHE` and `HF_HUB_CACHE`).

---

## On darkserv (the GPU machine)

The server runs on its own as the systemd user service `llama-server` (listens on `127.0.0.1:8080` only, API key required; no port is exposed), so there's nothing to start by hand.

```bash
llm ls                                   # models the server knows + which is loaded
llm pull unsloth/Qwen3-14B-GGUF:Q6_K     # add a model (download + test-load + update opencode)
llm pull <repo:quant> --name foo --ctx 65536   # fixed context; default is auto (max that fits)
llm pull bluevoid-pl/zeta-2.1-GGUF       # no quant given: lists the repo's quants with sizes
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
scp <alias>:.local/bin/llm ~/.local/bin/llm    # darkserv's symlink; scp copies the script it points to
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

`pull` needs a Hugging Face **GGUF** repo with a quant: `OWNER/REPO-GGUF:QUANT`. Ollama tags such as `qwen3:14b` and MLX models (Apple Silicon only) don't work with llama.cpp and are refused before anything changes. `pull` also checks the repo on Hugging Face first:
- A repo without GGUF files is refused, and `pull` lists GGUF builds of the same model. Such repos hold safetensors, FP8, AWQ or GPTQ weights meant for vLLM, e.g. `peaster1/zeta-2.1-FP8-W8A16`.
- A missing or wrong quant gets the list of quants the repo has, with their sizes.

A model whose GGUF has no chat template is tagged `no-chat` in `models.ini`. Examples are Zed's zeta edit-prediction models and FIM-only base models. opencode doesn't list it; editor extensions still reach it by its name. `llm ls` and `llm sync` mark it. A remote applies this only with the current `llm` script: copy it again with the `scp` line from [Setting up a remote machine](#setting-up-a-remote-machine), then run `llm sync`.

When you switch models in opencode, darkserv swaps that model onto the GPU. The first reply after a switch takes about 20–30 s.

---

## VS Code: next edit with zeta-2.1 (AI Autocomplete extension)

zeta-2.1 is Zed's edit-prediction ("next edit") model. Instead of filling in text at the cursor, it rewrites the code around it, for example carrying a rename you just made to the lines below. Plain autocomplete extensions such as Continue can't use it: they paste the answer at the cursor, so you'd get duplicated code. The **AI Autocomplete** extension speaks zeta's format.

darkserv already serves it as `zeta-2.1-q8_0`, pulled with `llm pull bluevoid-pl/zeta-2.1-GGUF:Q8_0`. In tests on small files, a suggestion took about 1–1.7 s once zeta was loaded.

1. Install **AI Autocomplete Prediction** (`raboo.ai-autocomplete-prediction`) from the VS Code Marketplace. That build shows suggestions as decorations. For VS Code's native inline-edit view, install the `.vsix` from <https://github.com/Raboo/vscode-ai-autocomplete/releases> instead (`code --install-extension ai-autocomplete-X.Y.Z.vsix`). Install only one of the two, and uninstall other autocomplete extensions such as Continue: they compete for the same ghost text.
2. On a remote, keep `llm tunnel` running. On darkserv itself you don't need it.
3. In your user settings (**Preferences: Open User Settings (JSON)**), add:
   ```jsonc
   "aiAutocomplete.backends": [
     { "id": "darkserv", "kind": "llamacpp", "baseUrl": "http://127.0.0.1:8080",
       "nextEditModel": "zeta-2.1-q8_0", "use": ["nextEdit"] }
   ],
   "aiAutocomplete.nextEdit.backend": "darkserv",
   "aiAutocomplete.completions.enabled": false    // zeta can't do plain completions
   ```
   If you set `LLM_TUNNEL_PORT`, use that port in `baseUrl`.
4. Run **AI Autocomplete: Set API Key** from the Command Palette, pick `darkserv` and paste the key: `cat ~/.config/llama/darkserv.key` on a remote, `cat ~/.config/llama/api-key` on darkserv.
5. On **AI Autocomplete: Manage Backends**, press **Test connection** on `darkserv`.

A suggestion at the cursor shows as ghost text, and an edit further away is marked in the file. `Tab` applies it and `Esc` dismisses it.

Sharing the GPU: the server holds one model at a time. Typing in VS Code loads zeta, and so does opening a file, because the extension pre-fills llama.cpp's prompt cache. Using opencode loads a Qwen model again. Measured switches took about 5.5 s to zeta and 8 s to Qwen3.8-27B; Qwen3.6-35B takes longer. An answer that is still being generated finishes before the switch.

---

## If the remote can't connect

| Problem | Fix |
|---|---|
| `ssh tunnel … failed (is local port 8080 free?)` | the remote already uses 8080: `export LLM_TUNNEL_PORT=18080` in its `~/.bashrc`, then `llm sync` |
| opencode: connection refused | the tunnel isn't up. Start with `llm opencode`, or run `llm tunnel` alongside |
| `HTTP 401` | the key changed: `llm sync` |
| `Model unavailable` in opencode | `llm sync` |
| server gone after a darkserv reboot | `sudo loginctl enable-linger saleh` on darkserv |
