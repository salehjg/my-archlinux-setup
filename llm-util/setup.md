# Local LLM setup — `darkserv`

Snapshot taken 2026-10-27. Covers the hardware, installed tools, environment variables, where models live, how to pull new ones, how to run llama.cpp with opencode, and how to serve this machine as a backend for opencode on another Linux box.

---

## 1. Hardware

| Item | Value |
|---|---|
| Hostname | `darkserv` (`MACHINE=darkserv`) |
| GPU | NVIDIA GeForce RTX 5060 Ti, **16 GB VRAM** (Blackwell, sm_120) |
| Driver | 615.78.08 |
| CUDA toolkit | 13.4 (`/opt/cuda/bin` on `PATH`) |
| CPU threads | 18 |
| System RAM | ~15 GB |

System RAM is small. A model that doesn't fit in VRAM won't run well with CPU offload, so pick quants that fit in about 15 GB of VRAM including the KV cache.

---

## 2. Installed software

| Tool | Version | Source | Notes |
|---|---|---|---|
| llama.cpp | 0.7.0-dev (commit `620d222`) | AUR `llama.cpp-cuda-aidock-bin` (prebuilt, CUDA 12.8) | Binaries in `/usr/bin/llama-*` (`llama-server`, `llama-cli`, `llama-bench`, `llama-quantize`, …) |
| opencode | v2.1.3 | `/usr/bin/opencode` | Config in `~/.config/opencode/` |
| hf CLI | — | `/usr/bin/hf` | Hugging Face CLI (the new name for `huggingface-cli`) |
| ollama / ollama-cuda | 0.40.11 | pacman | Installed, but the service is **disabled and inactive**. Not used by this setup. |
| mamba (miniforge) | — | `/workspace/01_software/miniforge3` | Python environments |
| Tailscale | — | running | Used for remote access (section 7) |

Update llama.cpp with `yay -Syu llama.cpp-cuda-aidock-bin`.

---

## 3. Environment variables (`~/.bashrc`)

| Variable | Value | Purpose |
|---|---|---|
| `PATH` | `$HOME/.local/bin:$PATH` | user binaries |
| `MAMBA_EXE` | `/workspace/01_software/miniforge3/bin/mamba` | mamba |
| `MAMBA_ROOT_PREFIX` | `/workspace/01_software/miniforge3` | mamba envs root |
| `MACHINE` | `darkserv` | SyTuner machine selector for `setvars.sh` |
| `HF_TOKEN` | *(secret, set in `~/.bashrc`)* | Hugging Face auth. Used by both `llama-server -hf` and `hf` |
| `LLAMA_CACHE` | `/workspace/03_models` | **Where llama.cpp stores downloaded models** |
| `HF_HUB_CACHE` | `/workspace/03_models` | the `hf` CLI downloads to the same place |

> ⚠️ `HF_TOKEN` is stored in plain text in `~/.bashrc`. Keep that file private, and rotate the token at https://huggingface.co/settings/tokens if it ever leaks.

> Note: `~/.bashrc` returns early for non-interactive shells (`[[ $- != *i* ]] && return`), and all of these exports come after that line. A **systemd service or a script run over plain `ssh host cmd` will not see `LLAMA_CACHE` or `HF_TOKEN`**, so set them explicitly in those places (as section 7 does).


---

## 4. Where models are stored

```
/workspace/
├── 01_software/   miniforge3, etc.
├── 02_ws/         workspaces
└── 03_models/     ← LLAMA_CACHE (Hugging Face cache layout)
    └── models--unsloth--Qwen3.8-27B-GGUF/
        ├── blobs/<sha256>                   actual 13 GB file
        ├── refs/main
        └── snapshots/<commit>/Qwen3.8-27B-UD-Q3_K_XL.gguf  → symlink to blob
```

### Models currently downloaded

| Model | Repo | Quant | Size | Full path |
|---|---|---|---|---|
| Qwen3.8 27B | `unsloth/Qwen3.8-27B-GGUF` | `UD-Q3_K_XL` | 13.1 GB | `/workspace/03_models/models--unsloth--Qwen3.8-27B-GGUF/snapshots/4ca720788d1e01f1bff70c033e0d0028fd02e502/Qwen3.8-27B-UD-Q3_K_XL.gguf` |
| Qwen3.6 35B-A3B (MoE) | `unsloth/Qwen3.6-35B-A3B-GGUF` | `UD-IQ4_XS` | 17.7 GB | `/workspace/03_models/models--unsloth--Qwen3.6-35B-A3B-GGUF/snapshots/a483e9e6cbd595906af30beda3187c2663a1118c/Qwen3.6-35B-A3B-UD-IQ4_XS.gguf` |
| zeta-2.1 8B (Zed's next-edit model; no chat) | `bluevoid-pl/zeta-2.1-GGUF` | `Q8_0` | 8.8 GB | `/workspace/03_models/models--bluevoid-pl--zeta-2.1-GGUF/snapshots/02b7158b9102ee781ed7dbb03f217b1d87c5350e/zeta-2.1-Q8_0.gguf` |
| Qwen2.5-Coder 14B base (VS Code autocomplete) | `bartowski/Qwen2.5-Coder-14B-GGUF` | `Q6_K` | 12.1 GB | `/workspace/03_models/models--bartowski--Qwen2.5-Coder-14B-GGUF/snapshots/0e179a81290a5e9b04bb1b4f1badf79bc880b261/Qwen2.5-Coder-14B-Q6_K.gguf` |
| Qwen2.5-Coder 7B base (faster autocomplete) | `ggml-org/Qwen2.5-Coder-7B-Q8_0-GGUF` | `Q8_0` | 8.1 GB | `/workspace/03_models/models--ggml-org--Qwen2.5-Coder-7B-Q8_0-GGUF/snapshots/bca77e0a8c88fc224882bcc404170c3ef17efacc/qwen2.5-coder-7b-q8_0.gguf` |
| Codestral 22B v0.1 (FIM; Mistral Non-Production License) | `bartowski/Codestral-22B-v0.1-GGUF` | `Q4_K_M` | 13.3 GB | `/workspace/03_models/models--bartowski--Codestral-22B-v0.1-GGUF/snapshots/0e6abe14d6aeaf2c99d5dc9973205e8e38692d90/Codestral-22B-v0.1-Q4_K_M.gguf` |

Ways to list or check them:
```bash
du -sh /workspace/03_models/*
find /workspace/03_models -name '*.gguf'
```

---

## 5. Pulling new models

**Preferred: `llm pull <repo:quant>`** (see section 6). It downloads the model, registers it with the server, and updates opencode in one step. The manual options below are still useful for one-off experiments.

**Option A: let llama.cpp download it.** It saves to `$LLAMA_CACHE` and reuses the file next time:
```bash
# format: <user>/<repo>[:<quant>]
llama-server -hf unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_XL     # download + serve
llama-cli    -hf unsloth/gemma-3-12b-it-GGUF:Q4_K_M      # download + chat in terminal
```
Running the same `-hf` again doesn't download anything. It loads from `/workspace/03_models`.

**Option B: the `hf` CLI** (useful when you want just the file without starting a server):
```bash
hf download unsloth/Qwen3.8-27B-GGUF --include "*UD-Q4_K_XL*"
# then either `-hf unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_XL` or `-m /full/path/to/file.gguf`
```

**Picking a size for 16 GB VRAM** (GGUF size + KV cache + ~0.5 GB overhead must be under ~15.5 GB):

| Model size | Quant that fits well |
|---|---|
| ≤ 14B | Q6_K / Q8_0 with plenty of context |
| 20–27B dense | Q3_K_XL – Q4_K_M; all on GPU, context auto-fitted (Qwen3.8-27B: ~68k) |
| 30–35B MoE (e.g. A3B) | IQ4_XS / Q4; full native context, experts that don't fit go to system RAM automatically (RAM is only 15 GB, so keep the model under ~22 GB) |

**Deleting a model:** `rm -rf /workspace/03_models/models--<user>--<repo>`

---

## 6. How it runs now: router server + `llm` tool

`llama-server` runs in **router mode** as a systemd user service. One server knows several models (listed in a preset file), loads one into VRAM when a request names it, and swaps it out when a request names a different one (`--models-max 1`). The `llm` script (`~/01_llm/my-archlinux-setup/llm-util/bin/llm`, symlinked to `~/.local/bin/llm`) manages that list and writes opencode configs from it.

### Files

| Path | What |
|---|---|
| `~/01_llm/my-archlinux-setup/llm-util/bin/llm` | the tool (Python 3.9+, stdlib only). `llm -h` for help |
| `~/.config/llama/models.ini` | router presets: `[*]` = defaults for all models, one `[name]` per model (`tags = no-chat`: not offered to opencode) |
| `~/.config/llama/api-key` | API key (`chmod 600`). Clients fetch it over ssh |
| `~/.config/llama/env` | `HF_TOKEN=…` for the service (`chmod 600`) |
| `~/.config/systemd/user/llama-server.service` | runs `llm serve` |
| `~/.config/opencode/opencode.json` | written by `llm sync` (backup: `opencode.json.bak`; original pre-router config: `opencode.json.orig`) |

The server listens on **`127.0.0.1:8080` only**. No port is exposed to any network. Remote machines reach it exclusively through an ssh port forward (section 7). It also requires the API key (requests without it get `401`). The defaults in `[*]` are: all layers on GPU, flash attention, q8_0 KV cache, 1 slot, and **no vision projector** (`no-mmproj`), which saves ~1.5 GB VRAM. Remove `no-mmproj` if you want image input.

Measured on this machine (2026-10-28):

| Model | Context | VRAM | Generation | Prompt processing |
|---|---|---|---|---|
| `qwen3.8-27b` (UD-Q3_K_XL, dense, all on GPU) | 67,840 (auto-fit) | ~15 GB | ~28.5 tok/s | ~150 tok/s on short prompts |
| `qwen3.6-35b-a3b` (UD-IQ4_XS, MoE, ~16 layers' experts in RAM) | **262,144** | 14.8 GB (+ ~5 GB RAM) | ~38 tok/s | ~1,000 tok/s at 81k, ~780 tok/s at 249k |
| `zeta-2.1-q8_0` (Q8_0, dense, all on GPU; measured 2026-12-19) | 32,768 (native max) | ~10 GB | ~46 tok/s | ~3,600 tok/s at 3.5k |
| `qwen2.5-coder-14b-q6_k` (Q6_K, dense, all on GPU; 2026-12-19) | 32,768 (native max) | ~14.6 GB | ~32 tok/s | — (first suggestion after a swap: 8.7 s) |
| `qwen2.5-coder-7b-q8_0` (Q8_0, dense, all on GPU; 2026-12-19) | 32,768 (native max) | — | ~53 tok/s | — |
| `codestral-22b-v0.1-q4_k_m` (Q4_K_M, dense, all on GPU; 2026-12-19) | 16,640 (auto-fit) | ~14.9 GB | ~29 tok/s | — |

Long-context check: a hidden fact was retrieved correctly from both an 81k-token and a 249k-token prompt. opencode re-sends the conversation each turn, but llama.cpp reuses the cached prefix, so only new tokens get processed. The first request after a model loads is slow (warm-up).

### Daily use (on darkserv)

```bash
llm ls                                              # registered models + loaded/unloaded
llm pull unsloth/Qwen3-14B-GGUF:Q6_K                # register + download + test-load + update opencode
llm pull unsloth/Qwen3-14B-GGUF:Q6_K --name qwen3-14b --ctx 65536   # fixed context instead of auto
llm pull <repo:quant> --set cache-type-k=q4_0       # extra per-model llama-server option
llm rm qwen3-14b --delete-files                     # unregister and delete the GGUF from /workspace/03_models
llm sync --default qwen3.8-27b                      # rewrite opencode provider, set default model
```

What `llm pull` does:
1. It asks the Hugging Face API about the repo, using `HF_TOKEN` from the environment or `~/.config/llama/env`. A repo without GGUF files is refused, with a list of GGUF builds of the same model. A missing or unknown quant is refused, with the repo's quants and sizes. If Hugging Face can't be reached, this check is skipped.
2. It adds a `[name]` section to `models.ini`. The default name is derived from the repo and quant, e.g. `qwen3-14b-q6_k`.
3. It restarts the service, because the router only reads presets at startup.
4. It asks the router to load the model. The router downloads it into `$LLAMA_CACHE` and loads it on the GPU, while `llm` prints download progress.
5. If loading fails (bad quant name, out of memory), it removes the preset again and points you to the logs.
6. If the GGUF has no chat template (`tokenizer.chat_template`), it adds `tags = no-chat` to the section. `tags` is llama-server's informational `--tags` option. `llm` then keeps the model out of opencode, and editor extensions reach it by name. This applies to Zed's zeta edit-prediction models and to FIM-only base models. A base model whose GGUF ships a chat template anyway gets the tag only by hand (`--set tags=no-chat`); detection never removes it.
7. It runs `llm sync`.

Service management:
```bash
systemctl --user status llama-server
systemctl --user restart llama-server
journalctl --user -u llama-server -f
sudo loginctl enable-linger saleh     # ← run once, so the service runs at boot without you logging in
```

Raw API, if you need it: `GET /v1/models`, `POST /models/load {"model": "<name>"}`, `POST /models/unload {"model": "<name>"}`, all with `Authorization: Bearer $(cat ~/.config/llama/api-key)`, against `http://127.0.0.1:8080`.

### How context size is chosen (automatic)
Nothing about GPU layers or context is hard-coded. llama.cpp's `--fit` (on by default) sizes everything left unset to the free VRAM, leaving a 1 GB margin. `llm pull` without `--ctx` works like this:
- **Dense models:** context is left unset. `--fit` keeps all layers on the GPU and gives the KV cache whatever VRAM remains (Qwen3.8-27B → 67,840). Dense layers on the CPU would be far slower than a smaller window.
- **MoE models** (detected from `expert_count` in the GGUF): `--fit` alone would cut context to 4,096 to keep the experts on the GPU. So `llm` sets `ctx-size` to the model's native maximum, and `--fit` moves just enough expert tensors to system RAM (Qwen3.6-35B-A3B → 262,144). That's cheap, because only ~3B parameters are active per token.
- The context the server actually picked is stored in `~/.config/llama/fitted.json`. That's what opencode's limit is set to on this machine and on clients (`llm sync`).
- `--ctx N` always overrides this. If a load fails, try a smaller quant, or add `--set cache-type-k=q4_0 --set cache-type-v=q4_0`.
- To re-fit after changing something (driver, other GPU users), re-run the same `llm pull …`. Nothing is downloaded again.
- opencode needs at least ~16k context. Qwen recommends at least 128k for Qwen3.6 to keep its thinking quality.
- Qwen3.x models think before answering. To cap that, add `--set reasoning-budget=2048`.

---

## 7. Using darkserv from another Linux machine (everything over ssh)

**No port is exposed.** llama-server listens only on darkserv's `127.0.0.1:8080`, and every remote access goes through your existing ssh setup:

```
remote opencode ──> 127.0.0.1:8080 (remote) ══ ssh -L ══> darkserv 127.0.0.1:8080 ──> llama-server
```

| Remote action | How it reaches darkserv |
|---|---|
| `llm sync <ssh-host>` | `ssh <ssh-host> ~/.local/bin/llm export`: gets port, API key, model list |
| `llm opencode` | opens `ssh -N -L 127.0.0.1:8080:127.0.0.1:8080 <ssh-host>`, runs opencode, closes the tunnel on exit |
| `llm tunnel` | holds that same forward open in the foreground and reconnects if it drops |
| `llm remote …` | `ssh <ssh-host> ~/.local/bin/llm …` |

`<ssh-host>` is whatever you type after `ssh` (alias from `~/.ssh/config`, hostname, `user@host`). It's remembered in `~/.config/llama/client.json` after the first `llm sync`.

### One-time client setup
Requirements: Python 3.9+, opencode, and `ssh <your-alias>` working to darkserv.

```bash
mkdir -p ~/.local/bin
scp <your-alias>:.local/bin/llm ~/.local/bin/llm && chmod +x ~/.local/bin/llm   # scp copies the symlink's target
llm sync <your-alias>     # writes ~/.config/opencode/opencode.json, baseURL = http://127.0.0.1:8080/v1
llm opencode              # tunnel + opencode
```

On the client:
- `llm sync` only replaces the `provider.darkserv` block. The provider id is the server's hostname, other providers stay, and the previous file is saved as `opencode.json.bak`.
- The key is stored in `~/.config/llama/darkserv.key` (`chmod 600`). opencode reads it from there through `{file:…}`.

If you run plain `opencode` instead of `llm opencode`, start `llm tunnel` in another terminal first.

### From the client: refresh, or pull new models
```bash
llm sync                                       # server got new models? refresh the opencode list
llm remote ls                                  # runs `llm ls` on darkserv
llm remote pull unsloth/Qwen3-14B-GGUF:Q6_K    # pulls on darkserv over ssh, then syncs locally
llm remote rm qwen3-14b-q6_k --delete-files
```

opencode can switch between all synced models with `/models`. Picking a different model makes darkserv swap it into VRAM, which takes ~20–30 s for the first request.

### VS Code autocomplete
The AI Autocomplete extension uses the same tunnel and key (`~/.config/llama/darkserv.key`) to ask `qwen2.5-coder-14b-q6_k` for completions. Setup steps are in [how.to.use.md](how.to.use.md#vs-code-autocomplete-ai-autocomplete-extension). Its requests swap that model onto the GPU like any other model.

### Optional env vars
| Var | Where | Default | Purpose |
|---|---|---|---|
| `LLM_PORT` | server | `8080` | port on darkserv's `127.0.0.1` |
| `LLM_TUNNEL_PORT` | client | `8080` | local end of the tunnel, if 8080 is taken on the client. Set it before `llm sync` and keep it set |
| `LLM_OPENCODE` | both | `~/.config/opencode/opencode.json` | opencode config to write |

### Notes and troubleshooting
| Symptom | Fix |
|---|---|
| `ssh tunnel … failed (is local port 8080 free?)` | something on the client uses 8080: `export LLM_TUNNEL_PORT=18080` (e.g. in `~/.bashrc`), then `llm sync` |
| opencode: connection refused | the tunnel isn't up. Use `llm opencode`, or run `llm tunnel` alongside |
| `HTTP 401` | key rotated. `llm sync` re-fetches it |
| server down after reboot | `sudo loginctl enable-linger saleh` (see above) |
| `Model unavailable` in opencode | run `llm sync`; the model id must match a `[name]` in `models.ini` |
| both machines use the GPU at once | requests queue on the single slot. Raise `parallel` in `[*]` only if VRAM allows (each slot gets its own context) |
| rotate the API key | `openssl rand -hex 32 > ~/.config/llama/api-key; systemctl --user restart llama-server`, then `llm sync` on each client |
