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

A model whose GGUF has no chat template is tagged `no-chat` in `models.ini`. Examples are Zed's zeta edit-prediction models and FIM-only base models. opencode doesn't list it; editor extensions still reach it by its name. `llm ls` and `llm sync` mark it. Some base models (Qwen2.5-Coder base, for example) ship a chat template anyway: tag those yourself with `llm pull <repo:quant> --set tags=no-chat`. Detection only ever adds the tag, so later pulls keep it. A remote applies this only with the current `llm` script: copy it again with the `scp` line from [Setting up a remote machine](#setting-up-a-remote-machine), then run `llm sync`.

When you switch models in opencode, darkserv swaps that model onto the GPU. The first reply after a switch takes about 20–30 s.

---

## VS Code: autocomplete (AI Autocomplete extension)

Autocomplete suggests code at the cursor while you type, as grey ghost text; `Tab` accepts it. It comes from a fill-in-the-middle (FIM) model on darkserv, through the **AI Autocomplete** extension. Next Edit (suggestions for follow-up changes) is left off.

darkserv has three FIM models registered, all tagged `no-chat`. Tested on 2026-12-19 with the extension's own request format:

| Model id | Pulled with | Result |
|---|---|---|
| `qwen2.5-coder-14b-q6_k` (**use this**) | `llm pull bartowski/Qwen2.5-Coder-14B-GGUF:Q6_K --set tags=no-chat` | best: correct on the harder tests, stops cleanly. ~32 tok/s, 0.1–1.2 s per suggestion |
| `qwen2.5-coder-7b-q8_0` | `llm pull ggml-org/Qwen2.5-Coder-7B-Q8_0-GGUF:Q8_0 --name qwen2.5-coder-7b-q8_0 --set tags=no-chat` | faster (~53 tok/s), but wrong on harder cases |
| `codestral-22b-v0.1-q4_k_m` | `llm pull bartowski/Codestral-22B-v0.1-GGUF:Q4_K_M --set tags=no-chat` | not usable here: through llama.cpp its answers start with an extra space and run past the cursor's gap |

1. Install **AI Autocomplete Prediction** (`raboo.ai-autocomplete-prediction`) from the VS Code Marketplace: `code --install-extension raboo.ai-autocomplete-prediction`. Uninstall other autocomplete extensions such as Continue, or turn off their inline suggestions: they compete for the same ghost text.
2. On a remote, keep `llm tunnel` running. On darkserv itself you don't need it.
3. In your user settings (**Preferences: Open User Settings (JSON)**), add:
   ```jsonc
   "aiAutocomplete.backends": [
     { "id": "darkserv", "kind": "llamacpp", "baseUrl": "http://127.0.0.1:8080",
       "model": "qwen2.5-coder-14b-q6_k", "use": ["completions"],
       "completions": { "timeoutMs": 15000 } }
   ],
   "aiAutocomplete.completions.backend": "darkserv",
   "aiAutocomplete.nextEdit.backend": ""
   ```
   - `model` is required: the server holds several models, so a request without a model name gets `400`.
   - `timeoutMs` (default 5000) covers a model swap: the first suggestion after the 14B was swapped out took 8.7 s.
   - If you set `LLM_TUNNEL_PORT`, use that port in `baseUrl`.
   - Remove `"aiAutocomplete.completions.enabled": false` if an earlier setup left it there.
4. Run **AI Autocomplete: Set API Key** from the Command Palette, pick `darkserv` and paste the key: `cat ~/.config/llama/darkserv.key` on a remote, `cat ~/.config/llama/api-key` on darkserv.
5. On **AI Autocomplete: Manage Backends**, press **Test connection** on `darkserv`.

> **Careful with Save on the Backends page.** Saving rewrites the whole backend entry from the form. Before saving, check that **Model** is still `qwen2.5-coder-14b-q6_k` and that only **Completions** is ticked under **Use for**. Afterwards, check that `settings.json` still matches step 3. Use **AI Autocomplete: Set API Key** for the key, not the page.

Using it: type, pause briefly, and ghost text appears at the cursor; `Tab` accepts and `Esc` dismisses. `Alt+\` asks for a suggestion right away. The status bar menu has **Turn On/Off**, **Snooze** and **Why No Suggestion?**.

Sharing the GPU: the server holds one model at a time. Typing in VS Code loads the 14B, and so does opening a file, because the extension pre-fills llama.cpp's prompt cache. Using opencode loads a Qwen chat model again. Each switch takes a few seconds; the first suggestion after a switch took 8.7 s, and later ones 0.1–1.2 s. An answer that is still being generated finishes before the switch.

---

## If the remote can't connect

| Problem | Fix |
|---|---|
| `ssh tunnel … failed (is local port 8080 free?)` | the remote already uses 8080: `export LLM_TUNNEL_PORT=18080` in its `~/.bashrc`, then `llm sync` |
| opencode: connection refused | the tunnel isn't up. Start with `llm opencode`, or run `llm tunnel` alongside |
| `HTTP 401` | the key changed: `llm sync` |
| `Model unavailable` in opencode | `llm sync` |
| VS Code: `400 model name is missing from the request` | the `darkserv` backend lost its `"model"` (usually by saving on its Backends page). Restore the settings from [VS Code: autocomplete](#vs-code-autocomplete-ai-autocomplete-extension), step 3 |
| VS Code: `501 Infill is not supported by this model` | the backend's `model` isn't a FIM model (e.g. `zeta-2.1-q8_0`). Set it to `qwen2.5-coder-14b-q6_k` |
| VS Code: first suggestion after using opencode fails with a timeout | the model swap took longer than the request deadline: set `"completions": { "timeoutMs": 15000 }` on the backend |
| server gone after a darkserv reboot | `sudo loginctl enable-linger saleh` on darkserv |
