# style-web

Cross-machine dotfiles (`chezmoi` + `age` encryption) and static visual style showcase (GitHub Pages) in a single repository.

Syncs configurations cleanly across **macOS**, **Ubuntu VPSs**, and **Windows (WSL)**:
- **Antigravity CLI (`agy`)**: `statusline.sh`, `keybindings.json`, and `settings.json` (merges theme/model/statusLine while preserving local `trustedWorkspaces`)
- **Claude Code (`claude`)**: `statusline-command.sh`, `CLAUDE.md`, and `settings.json` (merges portable settings + **`age`-encrypted** 3rd-party API `env`)
- **Codex CLI (`codex`)**: `config.toml` (surgical merge of model, reasoning effort, personality, `[tui].status_line`, and sandbox settings while preserving local `[projects.*]`, `[desktop]`, and `[mcp_servers.*]`)
- **tmux**: `~/.tmux.conf`
- **Vim**: `~/.vimrc`
- **Git**: `~/.gitconfig` (with per-machine optional proxy prompt)

## Repository Structure

```text
style-web/
├── .chezmoiroot               # Points chezmoi at ./home
├── home/                      # Dotfiles managed by chezmoi
│   ├── .chezmoi.toml.tmpl     # Auto-detects age key & prompts optional git proxy
│   ├── .secrets/
│   │   └── claude.json.age    # age-encrypted Claude 3rd-party API env
│   ├── dot_vimrc
│   ├── dot_tmux.conf
│   ├── dot_gitconfig.tmpl
│   ├── dot_claude/
│   ├── dot_codex/
│   └── dot_gemini/antigravity-cli/
├── scripts/
│   └── edit-secrets.sh        # Decrypt -> edit -> validate JSON -> re-encrypt helper
├── web/                       # Zero-dependency static visual preview site
│   ├── build.mjs              # Reads live non-secret configs from ../home
│   └── src/
└── .github/workflows/pages.yml
```

## Setup on a New Machine (Ubuntu VPS / Windows WSL / macOS)

### 1. (Optional) Copy your `age` key to unlock Claude API secrets
From your MacBook Pro:
```bash
ssh user@your-vps 'mkdir -p ~/.config/chezmoi && chmod 700 ~/.config/chezmoi'
scp ~/.config/chezmoi/key.txt user@your-vps:~/.config/chezmoi/key.txt
ssh user@your-vps 'chmod 600 ~/.config/chezmoi/key.txt'
```
> **Important:** Back up `~/.config/chezmoi/key.txt` safely (e.g., in a password manager or offline backup). It is never committed to Git.

### 2. Install `chezmoi` and apply everything in one command
```bash
sh -c "$(curl -fsLS get.chezmoi.io)" -- init --apply MayHappybb/style-web
```
*(No need to install `age` separately on VPSs—`chezmoi` includes a built-in pure-Go `age` engine.)*

If `~/.config/chezmoi/key.txt` is not present on a machine, `chezmoi` still applies all public styles cleanly and simply skips injecting the encrypted Claude API `env`.

## Daily Workflow

- **Pull latest configs & rotated API keys on any machine:**
  ```bash
  chezmoi update
  ```
- **Edit your encrypted Claude 3rd-party API provider credentials:**
  ```bash
  ./scripts/edit-secrets.sh
  chezmoi apply
  git add home/.secrets/claude.json.age && git commit -m "Update Claude API config" && git push
  ```
- **Sync edits you made directly to `~/.vimrc`, `~/.tmux.conf`, or statusline scripts:**
  ```bash
  chezmoi re-add
  git add -A && git commit -m "Update styles" && git push
  ```
- **Preview the static web showcase locally:**
  ```bash
  node web/build.mjs
  python3 -m http.server 8080 -d web/dist
  ```
