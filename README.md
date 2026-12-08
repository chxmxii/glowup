# ✦ glowup

One script to rebuild and theme a terminal: toolchain, shells, tmux, prompt and Claude Code — all switched together with one command.

```bash
./glowup.sh                     # pick a theme and install (first run)
glowup theme [name|random]      # switch theme everywhere
glowup tools [--check|--list]   # install / audit the toolchain
glowup doctor                   # check setup
glowup uninstall                # remove glowup's changes (backups kept)
```

**Themes:** catppuccin-mocha · catppuccin-latte · tokyo-night · dracula · gruvbox · nord · rose-pine · kanagawa · synthwave

**What it themes:** Claude Code (custom theme, 2-row status line, tips, spinner verbs) · tmux · bash · fish · starship · git/delta · lazygit · btop · fzf · eza · bat · Windows Terminal (on WSL)

**Toolchain groups** (Fedora-first, other distros get the core set):

| group | what |
|---|---|
| core  | git gh delta jq fzf ripgrep fd bat eza zoxide starship tmux fish neovim, Claude Code |
| cli   | lazygit btop duf ncdu tldr fastfetch age ImageMagick |
| dev   | gcc/clang/lld, Go, Node, podman, postgresql, pipx, rustup (+ Windows targets, cargo-xwin), kickstart.nvim |
| cloud | terraform, aws-cli v2, kubectl, kind, hugo extended |
| net   | ncat, dig, whois, traceroute, tcpdump, strace, lsof, openvpn, ffuf, exegol |
| gui   | webkit2gtk / Tauri build deps, xdotool, Xvfb, NSIS |

Install options: `--theme NAME`, `--tools=core,dev`, `--minimal`, `--plain` (no Nerd Font icons), `-y`, and `--no-{tools,tmux,bash,fish,claude,git,apps,wt}`.

Safe to re-run: every file it touches is backed up to `~/.config/glowup/backups/`, and it only edits its own `# >>> glowup >>>` blocks. Icons need a Nerd Font (`glowup font`).
