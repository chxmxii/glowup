#!/usr/bin/env bash
# ╭──────────────────────────────────────────────────────────────────────────╮
# │  glowup — rebuild & theme the whole terminal in one go                   │
# │                                                                          │
# │  ./glowup.sh                   interactive: pick a theme and install     │
# │  glowup install [options]      tools + config + theme                    │
# │  glowup tools [group…|--check] install the toolchain (Fedora-first)      │
# │  glowup theme [name|random]    switch theme everywhere (picker if none)  │
# │  glowup list | preview <n>     list / preview themes                     │
# │  glowup font                   install JetBrainsMono Nerd Font           │
# │  glowup doctor                 check what's installed                    │
# │  glowup uninstall              remove everything glowup added            │
# │                                                                          │
# │  Themes: Claude Code · tmux · bash · fish · starship · git/delta ·       │
# │          lazygit · btop · fzf · eza · bat · Windows Terminal (WSL)       │
# ╰──────────────────────────────────────────────────────────────────────────╯
# Linux and macOS (bash 3.2+). Safe to re-run: every file it touches is backed
# up to ~/.config/glowup/backups/ and it only edits its own marked blocks.

set -u

VERSION="2.11.1"
THEMES="catppuccin-mocha catppuccin-latte tokyo-night dracula gruvbox nord rose-pine rose-pine-dawn kanagawa synthwave everforest one-dark solarized-dark ayu-mirage github-dark monokai-pro"
DEFAULT_THEME="catppuccin-mocha"
TOOL_GROUPS_ALL="core cli dev cloud net gui"

CFG="${XDG_CONFIG_HOME:-$HOME/.config}"
GDIR="$CFG/glowup"
STATE="$GDIR/state"
BK="$GDIR/backups"
TS="$(date +%Y%m%d-%H%M%S)"
BIN="$HOME/.local/bin"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CLAUDE_SETTINGS="$CLAUDE_DIR/settings.json"
STATUSLINE="$CLAUDE_DIR/statusline-glowup.sh"
CLAUDE_HOOK="$CLAUDE_DIR/glowup-hook.sh"
FISH_DIR="$CFG/fish"
STARSHIP_TOML="$CFG/starship.toml"
BASHRC="$HOME/.bashrc"
GLOWUP_GITCONFIG="$GDIR/gitconfig"
LAZYGIT_CFG="$CFG/lazygit/config.yml"
BTOP_DIR="$CFG/btop"

SELF="$0"
case "$SELF" in /*) ;; *) SELF="$PWD/$SELF" ;; esac

# ── defaults (overridden by state file / flags) ──────────────────────────
THEME="" ICONS="nerd" TMUX_CONF="" ASSUME_YES=0
DO_TMUX=1 DO_FISH=1 DO_BASH=1 DO_CLAUDE=1 DO_DEPS=1 DO_GIT=1 DO_APPS=1 DO_WT=1
DO_PLUGINS=1 TOOL_GROUPS="$TOOL_GROUPS_ALL" WT_PREV_SCHEME=""
# shellcheck disable=SC1090
[ -f "$STATE" ] && . "$STATE"

# ── output helpers ───────────────────────────────────────────────────────
if [ -t 1 ]; then
  C0=$'\033[0m'; CB=$'\033[1m'; CD=$'\033[2m'
  CP=$'\033[38;5;177m'; CG=$'\033[38;5;114m'; CY=$'\033[38;5;221m'; CR=$'\033[38;5;204m'
else C0="" CB="" CD="" CP="" CG="" CY="" CR=""; fi
say()  { printf '%s\n' "${CP}✦${C0} $*"; }
ok()   { printf '%s\n' "  ${CG}✓${C0} $*"; }
warn() { printf '%s\n' "  ${CY}!${C0} $*"; }
err()  { printf '%s\n' "  ${CR}✗${C0} $*" >&2; }
has()  { command -v "$1" >/dev/null 2>&1; }
tty_ok() { ( : < /dev/tty ) 2>/dev/null; }
is_wsl() { [ -n "${WSL_DISTRO_NAME:-}" ] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; }

confirm() { # confirm "question" -> 0 yes   (default yes)
  [ "$ASSUME_YES" = 1 ] && return 0
  tty_ok || return 1
  local ans=""
  printf '%s' "  ${CB}?${C0} $1 [Y/n] " > /dev/tty
  read -r ans < /dev/tty
  case "$ans" in n|N|no|NO) return 1 ;; *) return 0 ;; esac
}
confirm_no() { # confirm_no "question" -> 0 yes   (default no, never auto-yes)
  tty_ok || return 1
  local ans=""
  printf '%s' "  ${CB}?${C0} $1 [y/N] " > /dev/tty
  read -r ans < /dev/tty
  case "$ans" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

hexrgb() { local h=${1#\#}; printf '%d;%d;%d' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"; }
fgc() { printf '\033[38;2;%sm' "$(hexrgb "$1")"; }
bgc() { printf '\033[48;2;%sm' "$(hexrgb "$1")"; }
mix() { # mix #aaaaaa #bbbbbb P  -> P% of the first colour, rest of the second
  local a=${1#\#} b=${2#\#} p=$3 i x y out=""
  for i in 0 2 4; do
    x=$((16#${a:$i:2})); y=$((16#${b:$i:2}))
    out="$out$(printf '%02x' $(( (x * p + y * (100 - p)) / 100 )))"
  done
  printf '#%s' "$out"
}

banner() {
  printf '\n%s\n' "${CP}${CB}   ▄▀  █   ▄▀▄ █   █ █ █ █▀▄${C0}"
  printf '%s\n'   "${CP}${CB}   ▀▄█ █▄▄ ▀▄▀ ▀▄▀▄▀ ▀▄█ █▀ ${C0}  ${CD}v$VERSION · claude code · tmux · bash · fish · tools${C0}"
  printf '\n'
}

# ── glyphs (octal UTF-8 so this works on macOS bash 3.2) ─────────────────
set_glyphs() {
  if [ "$ICONS" = "nerd" ]; then
    RR=$(printf '\356\202\264'); RL=$(printf '\356\202\266')       #
    I_GIT=$(printf '\356\202\240'); I_DIR=$(printf '\357\204\225')  #
    I_CLOCK=$(printf '\357\200\227'); I_CAL=$(printf '\357\201\263') #
    I_HOST=$(printf '\357\204\210'); I_ZOOM=$(printf '\357\201\245') #
    I_TERM=$(printf '\357\222\211'); I_NODE=$(printf '\356\234\230') #
    I_PY=$(printf '\356\234\274'); I_RUST=$(printf '\356\236\250')   #
    I_GO=$(printf '\356\230\247'); I_LINUX=$(printf '\357\205\274')  #
    I_APPLE=$(printf '\357\205\271'); I_FEDORA=$(printf '\357\214\212') #
    I_K8S=$(printf '\363\261\203\276'); I_AWS=$(printf '\356\236\255') # 󱃾
    I_TF=$(printf '\363\261\201\242'); OS_DISABLED=false             # 󱁢
  else
    RR="" RL="" I_GIT="git:" I_DIR="" I_CLOCK="" I_CAL="" I_HOST="@" I_ZOOM="[Z]"
    I_TERM="" I_NODE="node" I_PY="py" I_RUST="rs" I_GO="go" I_LINUX="" I_APPLE="" I_FEDORA=""
    I_K8S="k8s" I_AWS="aws" I_TF="tf" OS_DISABLED=true
  fi
}

# ── themes ───────────────────────────────────────────────────────────────
# Keep hex lowercase: tmux treats "#F" etc. as format aliases.
load_theme() {
  case "$1" in
  catppuccin-mocha) LABEL="Catppuccin Mocha"; MODE=dark
    BG='#1e1e2e' SURFACE='#313244' SURFACE2='#45475a' FG='#cdd6f4' MUTED='#7f849c'
    ACCENT='#cba6f7' ACCENT2='#f5c2e7' RED='#f38ba8' GREEN='#a6e3a1' YELLOW='#f9e2af'
    BLUE='#89b4fa' MAGENTA='#f5c2e7' CYAN='#94e2d5' ORANGE='#fab387'
    DIFF_ADD='#26382b' DIFF_DEL='#45252e' BAT='Catppuccin Mocha' ;;
  catppuccin-latte) LABEL="Catppuccin Latte"; MODE=light
    BG='#eff1f5' SURFACE='#e6e9ef' SURFACE2='#ccd0da' FG='#4c4f69' MUTED='#8c8fa1'
    ACCENT='#8839ef' ACCENT2='#ea76cb' RED='#d20f39' GREEN='#40a02b' YELLOW='#df8e1d'
    BLUE='#1e66f5' MAGENTA='#ea76cb' CYAN='#179299' ORANGE='#fe640b'
    DIFF_ADD='#d5f0d0' DIFF_DEL='#f7d3da' BAT='Catppuccin Latte' ;;
  tokyo-night) LABEL="Tokyo Night"; MODE=dark
    BG='#1a1b26' SURFACE='#24283b' SURFACE2='#414868' FG='#c0caf5' MUTED='#565f89'
    ACCENT='#7aa2f7' ACCENT2='#bb9af7' RED='#f7768e' GREEN='#9ece6a' YELLOW='#e0af68'
    BLUE='#7aa2f7' MAGENTA='#bb9af7' CYAN='#7dcfff' ORANGE='#ff9e64'
    DIFF_ADD='#20303b' DIFF_DEL='#37222c' BAT='TwoDark' ;;
  dracula) LABEL="Dracula"; MODE=dark
    BG='#282a36' SURFACE='#343746' SURFACE2='#44475a' FG='#f8f8f2' MUTED='#6272a4'
    ACCENT='#bd93f9' ACCENT2='#ff79c6' RED='#ff5555' GREEN='#50fa7b' YELLOW='#f1fa8c'
    BLUE='#8be9fd' MAGENTA='#ff79c6' CYAN='#8be9fd' ORANGE='#ffb86c'
    DIFF_ADD='#2a4a35' DIFF_DEL='#4a2a33' BAT='Dracula' ;;
  gruvbox) LABEL="Gruvbox Dark"; MODE=dark
    BG='#282828' SURFACE='#3c3836' SURFACE2='#504945' FG='#ebdbb2' MUTED='#928374'
    ACCENT='#fe8019' ACCENT2='#fabd2f' RED='#fb4934' GREEN='#b8bb26' YELLOW='#fabd2f'
    BLUE='#83a598' MAGENTA='#d3869b' CYAN='#8ec07c' ORANGE='#fe8019'
    DIFF_ADD='#32361a' DIFF_DEL='#3c1f1e' BAT='gruvbox-dark' ;;
  nord) LABEL="Nord"; MODE=dark
    BG='#2e3440' SURFACE='#3b4252' SURFACE2='#434c5e' FG='#eceff4' MUTED='#616e88'
    ACCENT='#88c0d0' ACCENT2='#81a1c1' RED='#bf616a' GREEN='#a3be8c' YELLOW='#ebcb8b'
    BLUE='#81a1c1' MAGENTA='#b48ead' CYAN='#8fbcbb' ORANGE='#d08770'
    DIFF_ADD='#374a3c' DIFF_DEL='#4a3438' BAT='Nord' ;;
  rose-pine) LABEL="Rosé Pine"; MODE=dark
    BG='#191724' SURFACE='#1f1d2e' SURFACE2='#26233a' FG='#e0def4' MUTED='#6e6a86'
    ACCENT='#ebbcba' ACCENT2='#c4a7e7' RED='#eb6f92' GREEN='#9ccfd8' YELLOW='#f6c177'
    BLUE='#31748f' MAGENTA='#c4a7e7' CYAN='#9ccfd8' ORANGE='#f6c177'
    DIFF_ADD='#1f3a3f' DIFF_DEL='#3a1f2e' BAT='TwoDark' ;;
  kanagawa) LABEL="Kanagawa"; MODE=dark
    BG='#1f1f28' SURFACE='#2a2a37' SURFACE2='#363646' FG='#dcd7ba' MUTED='#727169'
    ACCENT='#7e9cd8' ACCENT2='#957fb8' RED='#e46876' GREEN='#98bb6c' YELLOW='#e6c384'
    BLUE='#7e9cd8' MAGENTA='#957fb8' CYAN='#7fb4ca' ORANGE='#ffa066'
    DIFF_ADD='#2b3328' DIFF_DEL='#43242b' BAT='TwoDark' ;;
  synthwave) LABEL="Synthwave '84"; MODE=dark
    BG='#241b2f' SURFACE='#2a2139' SURFACE2='#34294f' FG='#f4eeff' MUTED='#848bbd'
    ACCENT='#ff7edb' ACCENT2='#36f9f6' RED='#fe4450' GREEN='#72f1b8' YELLOW='#fede5d'
    BLUE='#03edf9' MAGENTA='#ff7edb' CYAN='#36f9f6' ORANGE='#f97e72'
    DIFF_ADD='#1f3d33' DIFF_DEL='#4a1f2c' BAT='Monokai Extended' ;;
  rose-pine-dawn) LABEL="Rosé Pine Dawn"; MODE=light
    BG='#faf4ed' SURFACE='#f2e9e1' SURFACE2='#dfdad9' FG='#575279' MUTED='#9893a5'
    ACCENT='#d7827e' ACCENT2='#907aa9' RED='#b4637a' GREEN='#56949f' YELLOW='#ea9d34'
    BLUE='#286983' MAGENTA='#907aa9' CYAN='#56949f' ORANGE='#ea9d34'
    DIFF_ADD='#dcece9' DIFF_DEL='#f3dbe0' BAT='OneHalfLight' ;;
  everforest) LABEL="Everforest"; MODE=dark
    BG='#2d353b' SURFACE='#343f44' SURFACE2='#475258' FG='#d3c6aa' MUTED='#859289'
    ACCENT='#a7c080' ACCENT2='#83c092' RED='#e67e80' GREEN='#a7c080' YELLOW='#dbbc7f'
    BLUE='#7fbbb3' MAGENTA='#d699b6' CYAN='#83c092' ORANGE='#e69875'
    DIFF_ADD='#3c4841' DIFF_DEL='#4c3743' BAT='gruvbox-dark' ;;
  one-dark) LABEL="One Dark"; MODE=dark
    BG='#282c34' SURFACE='#2f343f' SURFACE2='#3e4451' FG='#abb2bf' MUTED='#5c6370'
    ACCENT='#61afef' ACCENT2='#c678dd' RED='#e06c75' GREEN='#98c379' YELLOW='#e5c07b'
    BLUE='#61afef' MAGENTA='#c678dd' CYAN='#56b6c2' ORANGE='#d19a66'
    DIFF_ADD='#2b3a2f' DIFF_DEL='#3f2a2e' BAT='OneHalfDark' ;;
  solarized-dark) LABEL="Solarized Dark"; MODE=dark
    BG='#002b36' SURFACE='#073642' SURFACE2='#0e4a59' FG='#93a1a1' MUTED='#657b83'
    ACCENT='#268bd2' ACCENT2='#2aa198' RED='#dc322f' GREEN='#859900' YELLOW='#b58900'
    BLUE='#268bd2' MAGENTA='#d33682' CYAN='#2aa198' ORANGE='#cb4b16'
    DIFF_ADD='#0b3b2e' DIFF_DEL='#3b1f2a' BAT='Solarized (dark)' ;;
  ayu-mirage) LABEL="Ayu Mirage"; MODE=dark
    BG='#1f2430' SURFACE='#242936' SURFACE2='#343b4c' FG='#cccac2' MUTED='#707a8c'
    ACCENT='#ffcc66' ACCENT2='#f28779' RED='#f28779' GREEN='#d5ff80' YELLOW='#ffcc66'
    BLUE='#73d0ff' MAGENTA='#dfbfff' CYAN='#95e6cb' ORANGE='#ffad66'
    DIFF_ADD='#2c3a2e' DIFF_DEL='#3f2a2e' BAT='TwoDark' ;;
  github-dark) LABEL="GitHub Dark"; MODE=dark
    BG='#0d1117' SURFACE='#161b22' SURFACE2='#30363d' FG='#e6edf3' MUTED='#7d8590'
    ACCENT='#58a6ff' ACCENT2='#bc8cff' RED='#ff7b72' GREEN='#3fb950' YELLOW='#d29922'
    BLUE='#58a6ff' MAGENTA='#bc8cff' CYAN='#39c5cf' ORANGE='#ffa657'
    DIFF_ADD='#12261e' DIFF_DEL='#25171c' BAT='Visual Studio Dark+' ;;
  monokai-pro) LABEL="Monokai Pro"; MODE=dark
    BG='#2d2a2e' SURFACE='#363337' SURFACE2='#4a474b' FG='#fcfcfa' MUTED='#727072'
    ACCENT='#ffd866' ACCENT2='#ff6188' RED='#ff6188' GREEN='#a9dc76' YELLOW='#ffd866'
    BLUE='#78dce8' MAGENTA='#ab9df2' CYAN='#78dce8' ORANGE='#fc9867'
    DIFF_ADD='#3a4232' DIFF_DEL='#4a2d36' BAT='Monokai Extended' ;;
  *) return 1 ;;
  esac
  # derived shades used by Claude Code, delta, btop and Windows Terminal
  DIFF_ADD_W=$(mix "$GREEN" "$BG" 38); DIFF_DEL_W=$(mix "$RED" "$BG" 38)
  DIFF_ADD_DIM=$(mix "$DIFF_ADD" "$BG" 55); DIFF_DEL_DIM=$(mix "$DIFF_DEL" "$BG" 55)
  SURFACE3=$(mix "$SURFACE2" "$FG" 75)
  if [ "$MODE" = dark ]; then LIFT="#ffffff"; else LIFT="#000000"; fi
  SHIM_ACCENT=$(mix "$ACCENT2" "$LIFT" 75); SHIM_YELLOW=$(mix "$YELLOW" "$LIFT" 70)
  SHIM_MAGENTA=$(mix "$MAGENTA" "$LIFT" 70); SHIM_MUTED=$(mix "$MUTED" "$LIFT" 75)
  SHIM_ORANGE=$(mix "$ORANGE" "$LIFT" 70); SHIM_BORDER=$(mix "$ACCENT2" "$LIFT" 85)
}

list_themes() { for t in $THEMES; do load_theme "$t"; printf '%s  %s%s  %s%s\n' "$(bgc "$ACCENT")  $(bgc "$ACCENT2")  $(bgc "$BG")  ${C0}" "${CB}" "$t" "${CD}$LABEL ($MODE)" "${C0}"; done; }

preview() {
  load_theme "$1" || { err "unknown theme: $1"; return 1; }
  set_glyphs
  local R=$'\033[0m' B=$'\033[1m'
  printf '\n  %s%s%s  %s(%s)%s\n\n' "$B" "$LABEL" "$R" "$(fgc "$MUTED")" "$MODE" "$R"
  printf '  '
  for c in "$BG" "$SURFACE" "$SURFACE2" "$FG" "$MUTED" "$ACCENT" "$ACCENT2" "$RED" "$GREEN" "$YELLOW" "$BLUE" "$MAGENTA" "$CYAN" "$ORANGE"; do
    printf '%s   %s' "$(bgc "$c")" "$R"
  done
  printf '\n\n  %stmux%s\n  ' "$(fgc "$MUTED")" "$R"
  printf '%s%s%s %s main %s%s%s' "$(bgc "$BG")" "$(fgc "$ACCENT")" "$RL" "$(bgc "$ACCENT")$(fgc "$BG")$B$I_TERM" "$R$(bgc "$BG")$(fgc "$ACCENT")" "$RR" "$R"
  printf '%s  1 bash  3 api %s◆%s  4 docs %s✓%s %s%s%s 2 claude ✻ %s%s%s     %s%s %s %s 16:55 %s\n' \
    "$(bgc "$BG")$(fgc "$MUTED")" "$(fgc "$YELLOW")$B" "$R$(bgc "$BG")$(fgc "$MUTED")" "$(fgc "$GREEN")" "$R$(bgc "$BG")$(fgc "$MUTED")" \
    "$(bgc "$BG")$(fgc "$ACCENT2")$RL$(bgc "$ACCENT2")$(fgc "$BG")" "" "$B" "$R$(bgc "$BG")$(fgc "$ACCENT2")" "$RR" "$R" \
    "$(bgc "$BG")$(fgc "$SURFACE")$RL$(bgc "$SURFACE")$(fgc "$FG")" "$I_CAL" "Tue 08 Dec" "$I_CLOCK" "$R"
  printf '\n  %sstarship prompt%s\n  ' "$(fgc "$MUTED")" "$R"
  printf '%s%s%s%s %s you %s%s ~/code/app %s%s %s main %s%s\n' \
    "$(fgc "$ACCENT")" "$RL" "$(bgc "$ACCENT")$(fgc "$BG")" "$B" "$I_FEDORA" \
    "$R$(bgc "$ACCENT2")$(fgc "$ACCENT")$RR$(fgc "$BG")$B" "" \
    "$R$(bgc "$SURFACE2")$(fgc "$ACCENT2")$RR$(fgc "$FG")" "" "$I_GIT" "$R$(fgc "$SURFACE2")$RR" "$R"
  printf '  %s❯%s %sgit%s %scommit%s %s"ship it"%s\n' "$(fgc "$GREEN")$B" "$R" "$(fgc "$BLUE")" "$R" "$(fgc "$FG")" "$R" "$(fgc "$GREEN")" "$R"
  printf '\n  %sclaude code status line%s\n  ' "$(fgc "$MUTED")" "$R"
  local O; O=$(fgc '#d77757')
  printf ' %s▐▟▛███▜▙▌%s\n   %s ▐█████▌ %s  %s◆ needs you%s\n   %s  ▘▘ ▝▝  %s\n  ' "$O" "$R" "$O" "$R" "$(fgc "$YELLOW")$B" "$R" "$O" "$R"
  printf '%s%s%s%s ✻ Opus %s%s%s%s %s code/app %s%s %s main %s+2 %s~1 %s↑3 %s%s%s  %s%s #7 approved%s\n  ' \
    "$(fgc "$ACCENT")" "$RL" "$(bgc "$ACCENT")$(fgc "$BG")" "$B" "$R" "$(fgc "$ACCENT")$(bgc "$SURFACE")" "$RR" "$(fgc "$FG")" "$I_DIR" \
    "$R$(fgc "$SURFACE")$(bgc "$SURFACE2")$RR" "$(fgc "$ACCENT2")" "$I_GIT" "$(fgc "$GREEN")" "$(fgc "$YELLOW")" "$(fgc "$CYAN")" "$R$(fgc "$SURFACE2")" "$RR" "$R" "$(fgc "$GREEN")" "" "$R"
  local i h c bar=""
  for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13; do
    if [ $i -lt 9 ]; then h=$(( i * 100 / 13 ))
      if [ $h -le 50 ]; then c=$(mix "$YELLOW" "$GREEN" $((h * 2))); else c=$(mix "$RED" "$YELLOW" $(((h - 50) * 2))); fi
      bar="$bar$(fgc "$c")━"
    else bar="$bar$(fgc "$SURFACE2")━"; fi
  done
  printf '%s%s %s%s64%%%s %s128k/200k%s  %s│%s  %s$1.84%s  %s+342%s %s-27%s  %s%s 52m%s  %s│%s  %s5h%s %s23%%%s %s↻ 2h10m%s  %s◆ high%s\n\n' \
    "$bar" "$R" "$(fgc "$YELLOW")" "$B" "$R" "$(fgc "$MUTED")" "$R" "$(fgc "$SURFACE2")" "$R" "$(fgc "$YELLOW")" "$R" "$(fgc "$GREEN")" "$R" "$(fgc "$RED")" "$R" \
    "$(fgc "$MUTED")" "$I_CLOCK" "$R" "$(fgc "$SURFACE2")" "$R" "$(fgc "$MUTED")" "$R" "$(fgc "$GREEN")" "$R" "$(fgc "$MUTED")" "$R" "$(fgc "$MAGENTA")" "$R"
}

pick_theme() { # prints chosen theme on stdout
  local choice
  if has fzf && tty_ok; then
    choice=$(printf '%s\n' $THEMES | fzf --ansi --height=90% --layout=reverse --border=rounded \
      --prompt='theme ❯ ' --header='pick a glowup theme (esc to cancel)' \
      --preview="bash '$SELF' preview {}" --preview-window='right,72%,border-left')
  else
    local i=1 t
    for t in $THEMES; do load_theme "$t"; printf '  %2d) %s%s   %s %s\n' "$i" "$(bgc "$ACCENT")" "  ${C0}" "$t" "${CD}$LABEL${C0}" > /dev/tty; i=$((i+1)); done
    printf '  %s' "${CB}?${C0} choose 1-$((i-1)) (or name): " > /dev/tty
    read -r choice < /dev/tty
    case "$choice" in ''|*[!0-9]*) ;; *) choice=$(printf '%s\n' $THEMES | sed -n "${choice}p") ;; esac
  fi
  [ -n "$choice" ] && load_theme "$choice" && printf '%s' "$choice"
}

# ── file helpers ─────────────────────────────────────────────────────────
bk_name() { printf '%s' "$1" | sed "s|^$HOME/||; s|^/||; s|/|__|g"; }
backup() { # keep the very first original + a timestamped copy every run
  local f="$1" name; name=$(bk_name "$f")
  mkdir -p "$BK/original" "$BK/$TS"
  if [ ! -e "$BK/original/$name" ] && [ ! -e "$BK/original/$name.absent" ]; then
    if [ -e "$f" ]; then cp -p "$f" "$BK/original/$name"; else : > "$BK/original/$name.absent"; fi
  fi
  [ -e "$f" ] && cp -p "$f" "$BK/$TS/$name"
  return 0
}

strip_block() { # remove "# >>> glowup >>>" … "# <<< glowup <<<" from file
  [ -f "$1" ] || return 0
  awk '/^# >>> glowup >>>/{skip=1;next} /^# <<< glowup <<</{skip=0;next} !skip' "$1" > "$1.glowup.tmp" && mv "$1.glowup.tmp" "$1"
}

append_block() { # append_block FILE "body"  — replaces any previous glowup block
  local f="$1"
  backup "$f"; strip_block "$f"
  [ -f "$f" ] && [ -s "$f" ] && [ -n "$(tail -c1 "$f")" ] && echo >> "$f"
  printf '# >>> glowup >>>\n%s\n# <<< glowup <<<\n' "$2" >> "$f"
}

managed_or_absent() { # ok to (over)write FILE? only if missing or glowup-managed
  [ ! -e "$1" ] || grep -q 'managed by glowup' "$1" 2>/dev/null
}

save_state() {
  mkdir -p "$GDIR"
  cat > "$STATE" <<EOF
THEME="$THEME"
ICONS="$ICONS"
DO_TMUX=$DO_TMUX
DO_FISH=$DO_FISH
DO_BASH=$DO_BASH
DO_CLAUDE=$DO_CLAUDE
DO_GIT=$DO_GIT
DO_APPS=$DO_APPS
DO_WT=$DO_WT
DO_PLUGINS=$DO_PLUGINS
TOOL_GROUPS="$TOOL_GROUPS"
TMUX_CONF="$TMUX_CONF"
WT_PREV_SCHEME="$WT_PREV_SCHEME"
EOF
  cat > "$GDIR/palette.env" <<EOF
GLOWUP_THEME='$THEME'
ICONS='$ICONS'
MODE='$MODE'
BG='$BG'
SURFACE='$SURFACE'
SURFACE2='$SURFACE2'
FG='$FG'
MUTED='$MUTED'
ACCENT='$ACCENT'
ACCENT2='$ACCENT2'
RED='$RED'
GREEN='$GREEN'
YELLOW='$YELLOW'
BLUE='$BLUE'
MAGENTA='$MAGENTA'
CYAN='$CYAN'
ORANGE='$ORANGE'
EOF
}

# ═════════════════════════════════════════════════════════════════════════
# ── toolchain ────────────────────────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
# Package groups mirror the reference Fedora workstation. On other distros
# only the core CLI set is installed from the package manager; the extra
# installers (rustup, aws, kubectl, kind, hugo, …) work everywhere on Linux.
FED_core="git gh git-delta jq fzf ripgrep fd-find bat eza zoxide starship tmux fish neovim vim-enhanced curl wget2-wget unzip zip tar rsync tree less man-db man-pages bash-completion which file procps-ng"
FED_cli="lazygit btop duf ncdu tldr fastfetch age ImageMagick"
FED_dev="gcc-c++ clang lld llvm openssl-devel golang python3-pip pipx podman postgresql postgresql-server postgresql-contrib"
FED_cloud="terraform"
FED_net="nmap-ncat bind-utils whois traceroute tcpdump strace lsof openvpn openssl iproute iputils"
FED_gui="webkit2gtk4.1-devel libappindicator-gtk3-devel librsvg2-devel libxdo-devel xdotool xorg-x11-server-Xvfb mingw32-nsis"
PIP_USER_PKGS="boto3 cairosvg fonttools podman-compose pytest"   # pip --user (dev group)
RUST_TARGETS="x86_64-pc-windows-gnu x86_64-pc-windows-msvc"

pm_detect() {
  if has dnf; then PM=dnf
  elif has brew; then PM=brew
  elif has apt-get; then PM=apt
  elif has pacman; then PM=pacman
  elif has zypper; then PM=zypper
  elif has apk; then PM=apk
  else PM=""; fi
}
SUDO=""; [ "$(id -u)" != 0 ] && has sudo && SUDO="sudo"

pm_install() { # pm_install pkg…
  case "$PM" in
    brew)   brew install "$@" ;;
    apt)    $SUDO apt-get install -y "$@" ;;
    dnf)    $SUDO dnf install -y "$@" ;;
    pacman) $SUDO pacman -S --needed --noconfirm "$@" ;;
    zypper) $SUDO zypper --non-interactive install "$@" ;;
    apk)    $SUDO apk add "$@" ;;
    *) return 1 ;;
  esac
}

arch_go() { case "$(uname -m)" in x86_64|amd64) echo amd64 ;; aarch64|arm64) echo arm64 ;; *) uname -m ;; esac; }
in_groups() { case " $TOOL_GROUPS " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
gh_latest_tag() { curl -fsSL "https://api.github.com/repos/$1/releases/latest" 2>/dev/null | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1; }

# missing distro packages for the selected groups (sets MISSING_PKGS)
compute_missing_pkgs() {
  MISSING_PKGS=""
  local g p list
  if [ "$PM" = dnf ] && has rpm; then
    for g in $TOOL_GROUPS; do
      eval "list=\${FED_$g:-}"
      for p in $list; do rpm -q --quiet "$p" 2>/dev/null || MISSING_PKGS="$MISSING_PKGS $p"; done
    done
    in_groups dev && ! has node && MISSING_PKGS="$MISSING_PKGS nodejs"
    return 0
  fi
  # generic: command → package name per manager (core + a few cli tools)
  local pair cmd pkg
  for pair in git:git gh:gh jq:jq fzf:fzf rg:ripgrep fd:fd bat:bat eza:eza zoxide:zoxide tmux:tmux fish:fish nvim:neovim curl:curl unzip:unzip delta:git-delta lazygit:lazygit btop:btop; do
    cmd=${pair%%:*}; pkg=${pair#*:}
    case "$cmd:$PM" in fd:apt) pkg=fd-find ;; bat:apt) has batcat && continue ;; fd:*) has fdfind && continue ;; esac
    has "$cmd" || MISSING_PKGS="$MISSING_PKGS $pkg"
  done
}

# extra (non-package) installers: name|group|check-command
EXTRAS="claude|core|claude
rustup|dev|rustup
rust-targets|dev|_chk_rust_targets
cargo-xwin|dev|cargo-xwin
pip-user|dev|_chk_pip_user
kickstart.nvim|dev|_chk_nvim_cfg
aws|cloud|aws
kubectl|cloud|kubectl
kind|cloud|kind
hugo|cloud|hugo
ffuf|net|ffuf
exegol|net|exegol"

_chk_rust_targets() { has rustup || return 1; local t inst; inst=$(rustup target list --installed 2>/dev/null); for t in $RUST_TARGETS; do printf '%s\n' "$inst" | grep -qx "$t" || return 1; done; }
_chk_pip_user() { has python3 || return 1; local m; for m in boto3 cairosvg fontTools pytest; do python3 -c "import $m" 2>/dev/null || return 1; done; has podman-compose; }
_chk_nvim_cfg() { [ -e "$CFG/nvim/init.lua" ] || [ -e "$CFG/nvim/init.vim" ]; }
extra_present() { case "$1" in _chk_*) "$1" ;; *) has "$1" ;; esac; }

compute_missing_extras() { # sets MISSING_EXTRAS
  MISSING_EXTRAS=""
  local line name grp chk
  while IFS='|' read -r name grp chk; do
    [ -n "$name" ] || continue
    in_groups "$grp" || continue
    extra_present "$chk" || MISSING_EXTRAS="$MISSING_EXTRAS $name"
  done <<EOF
$EXTRAS
EOF
}

install_extra() {
  local a; a=$(arch_go); mkdir -p "$BIN"; export PATH="$BIN:$HOME/.cargo/bin:$HOME/go/bin:/usr/local/go/bin:$PATH"
  case "$1" in
    claude) curl -fsSL https://claude.ai/install.sh | bash ;;
    rustup) curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path
            [ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env" ;;
    rust-targets) has rustup || return 1; rustup target add $RUST_TARGETS ;;
    cargo-xwin) has cargo || return 1; cargo install --locked cargo-xwin ;;
    pip-user) has python3 || return 1; python3 -m pip install --user --upgrade $PIP_USER_PKGS ;;
    kickstart.nvim)
      if [ -d "$CFG/nvim" ] && [ -n "$(ls -A "$CFG/nvim" 2>/dev/null)" ]; then warn "$CFG/nvim exists but has no init file — leaving it"; return 1; fi
      git clone --depth 1 https://github.com/nvim-lua/kickstart.nvim "$CFG/nvim" ;;
    aws) local tmp; tmp=$(mktemp -d); local aa=x86_64; [ "$a" = arm64 ] && aa=aarch64
         curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-$aa.zip" -o "$tmp/aws.zip" \
           && unzip -q "$tmp/aws.zip" -d "$tmp" \
           && "$tmp/aws/install" -i "$HOME/.local/share/aws-cli" -b "$BIN" --update; local rc=$?; rm -rf "$tmp"; return $rc ;;
    kubectl) local v; v=$(curl -fsSL https://dl.k8s.io/release/stable.txt) || return 1
             curl -fsSLo "$BIN/kubectl" "https://dl.k8s.io/release/$v/bin/linux/$a/kubectl" && chmod +x "$BIN/kubectl" ;;
    kind) curl -fsSLo "$BIN/kind" "https://github.com/kubernetes-sigs/kind/releases/latest/download/kind-linux-$a" && chmod +x "$BIN/kind" ;;
    hugo) local v tmp; v=$(gh_latest_tag gohugoio/hugo); [ -n "$v" ] || return 1; tmp=$(mktemp -d)
          curl -fsSL "https://github.com/gohugoio/hugo/releases/download/$v/hugo_extended_${v#v}_linux-$a.tar.gz" -o "$tmp/h.tgz" \
            && tar -xzf "$tmp/h.tgz" -C "$tmp" hugo && install -m 755 "$tmp/hugo" "$BIN/hugo"; local rc=$?; rm -rf "$tmp"; return $rc ;;
    ffuf) has go || return 1; go install github.com/ffuf/ffuf/v2@latest ;;
    exegol) has pipx || return 1; pipx install exegol ;;
    *) return 1 ;;
  esac
}

enable_fedora_repos() { # COPRs + HashiCorp, only when something needs them
  case " $MISSING_PKGS " in *" lazygit "*|*" starship "*)
    has dnf && { rpm -q --quiet dnf5-plugins || $SUDO dnf install -y dnf5-plugins >/dev/null 2>&1 || $SUDO dnf install -y dnf-plugins-core >/dev/null 2>&1; } ;;
  esac
  case " $MISSING_PKGS " in *" lazygit "*)
    ls /etc/yum.repos.d/ 2>/dev/null | grep -q 'atim:lazygit' || { $SUDO dnf copr enable -y atim/lazygit >/dev/null 2>&1 && ok "repo: copr atim/lazygit"; } ;; esac
  case " $MISSING_PKGS " in *" starship "*)
    ls /etc/yum.repos.d/ 2>/dev/null | grep -q 'atim:starship' || { $SUDO dnf copr enable -y atim/starship >/dev/null 2>&1 && ok "repo: copr atim/starship"; } ;; esac
  case " $MISSING_PKGS " in *" terraform "*)
    if [ ! -f /etc/yum.repos.d/hashicorp.repo ]; then
      { $SUDO dnf config-manager addrepo --from-repofile=https://rpm.releases.hashicorp.com/fedora/hashicorp.repo >/dev/null 2>&1 \
        || $SUDO dnf config-manager --add-repo https://rpm.releases.hashicorp.com/fedora/hashicorp.repo >/dev/null 2>&1; } && ok "repo: hashicorp"
    fi ;;
  esac
}

tools_check() { # report only
  pm_detect; compute_missing_pkgs; compute_missing_extras
  say "Toolchain ${CD}(groups: $TOOL_GROUPS · package manager: ${PM:-none})${C0}"
  if [ -z "$MISSING_PKGS$MISSING_EXTRAS" ]; then ok "everything is installed"; return 0; fi
  [ -n "$MISSING_PKGS" ] && warn "packages missing:${CB}$MISSING_PKGS${C0}"
  [ -n "$MISSING_EXTRAS" ] && warn "extras missing:${CB}$MISSING_EXTRAS${C0}"
  return 1
}

install_tools() {
  pm_detect; compute_missing_pkgs; compute_missing_extras
  if [ -z "$MISSING_PKGS$MISSING_EXTRAS" ]; then ok "toolchain complete ${CD}($TOOL_GROUPS)${C0}"; return 0; fi
  [ -n "$MISSING_PKGS" ] && say "Missing packages:${CB}$MISSING_PKGS${C0}"
  [ -n "$MISSING_EXTRAS" ] && say "Missing extras:${CB}$MISSING_EXTRAS${C0}"
  confirm "Install them now?" || { warn "skipped installing tools (run 'glowup tools' later)"; return 0; }

  if [ -n "$MISSING_PKGS" ]; then
    if [ -z "$PM" ]; then warn "no supported package manager — install these yourself:$MISSING_PKGS"
    else
      [ "$PM" = dnf ] && enable_fedora_repos
      [ -n "$SUDO" ] && [ "$PM" != brew ] && { $SUDO -v || { warn "sudo failed — skipping packages"; MISSING_PKGS=""; }; }
      [ "$PM" = apt ] && $SUDO apt-get update -qq
      # one transaction first (fast); fall back to one-by-one so a single bad name can't block the rest
      if pm_install $MISSING_PKGS >/dev/null 2>&1; then ok "packages:$MISSING_PKGS"
      else
        local p; for p in $MISSING_PKGS; do
          if pm_install "$p" >/dev/null 2>&1; then ok "$p"; else warn "could not install $p (skipping)"; fi
        done
      fi
    fi
  fi
  # starship fallback for distros without a package
  if ! has starship && has curl; then
    curl -fsSL https://starship.rs/install.sh | sh -s -- -y -b "$BIN" >/dev/null 2>&1 && ok "starship → $BIN"
  fi

  local x
  for x in $MISSING_EXTRAS; do
    say "installing ${CB}$x${C0}"
    if install_extra "$x"; then ok "$x"; else warn "$x failed (skipping)"; fi
  done
  export PATH="$BIN:$HOME/.cargo/bin:$HOME/go/bin:$PATH"
  hash -r 2>/dev/null
}

cmd_tools() {
  local groups="" check=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --check|-c) check=1 ;;
      --list|-l) for g in $TOOL_GROUPS_ALL; do eval "printf '  %-6s %s\n' \"$g\" \"\${FED_$g}\""; done
                 printf '\n  extras:\n'; printf '%s\n' "$EXTRAS" | awk -F'|' '{printf "    %-15s (%s)\n",$1,$2}'; return 0 ;;
      -y|--yes) ASSUME_YES=1 ;;
      all) groups="$TOOL_GROUPS_ALL" ;;
      core|cli|dev|cloud|net|gui) groups="$groups $1" ;;
      *) err "unknown tools option: $1 (groups: $TOOL_GROUPS_ALL)"; return 1 ;;
    esac
    shift
  done
  [ -n "$groups" ] && TOOL_GROUPS="${groups# }"
  banner
  if [ "$check" = 1 ]; then tools_check; return $?; fi
  install_tools
}

install_font() {
  if is_wsl; then
    say "You're on WSL: fonts live on the Windows side."
    if ls /mnt/c/Windows/Fonts/JetBrainsMonoNerdFont-Regular.ttf "/mnt/c/Users/"*/AppData/Local/Microsoft/Windows/Fonts/JetBrainsMonoNerdFont-Regular.ttf >/dev/null 2>&1; then
      ok "JetBrainsMono Nerd Font is already installed in Windows"
    else
      warn "In PowerShell run:  ${CB}winget install DEVCOM.JetBrainsMonoNerdFont${C0}"
    fi
    say "glowup sets it on your Windows Terminal profile automatically."
    return 0
  fi
  local url="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz" dir tmp
  if [ "$(uname -s)" = Darwin ] && has brew; then
    brew install --cask font-jetbrains-mono-nerd-font && ok "font installed"
  else
    if [ "$(uname -s)" = Darwin ]; then dir="$HOME/Library/Fonts"; else dir="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/JetBrainsMonoNerd"; fi
    mkdir -p "$dir"; tmp=$(mktemp -d)
    say "Downloading JetBrainsMono Nerd Font…"
    curl -fL --progress-bar "$url" -o "$tmp/font.tar.xz" && tar -xJf "$tmp/font.tar.xz" -C "$dir" || { err "download failed"; rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"; has fc-cache && fc-cache -f "$dir" >/dev/null 2>&1
    ok "installed to $dir"
  fi
  say "Now pick ${CB}JetBrainsMono Nerd Font${C0} in your terminal's font settings."
}

# ═════════════════════════════════════════════════════════════════════════
# ── tmux ─────────────────────────────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
write_tmux() {
  if [ -z "$TMUX_CONF" ]; then
    if [ ! -f "$HOME/.tmux.conf" ] && [ -f "$CFG/tmux/tmux.conf" ]; then TMUX_CONF="$CFG/tmux/tmux.conf"; else TMUX_CONF="$HOME/.tmux.conf"; fi
  fi
  mkdir -p "$GDIR" "$(dirname "$TMUX_CONF")"
  cat > "$GDIR/tmux.conf" <<EOF
# ── glowup tmux core (regenerated by glowup; put your own tweaks in $TMUX_CONF) ──
set -g default-terminal "tmux-256color"
set -ag terminal-overrides ",xterm-256color:RGB,*-256color:RGB,xterm-kitty:RGB,xterm-ghostty:RGB,alacritty:RGB,wezterm:RGB"
set -sg escape-time 0
set -g history-limit 100000
set -g mouse on
set -g base-index 1
setw -g pane-base-index 1
set -g renumber-windows on
set -g set-titles on
set -g set-titles-string "#S · #W"
set -g set-clipboard on
set -g status-interval 5
set -g status-position top
set -g display-time 1500
setw -g mode-keys vi
setw -g automatic-rename on
setw -g automatic-rename-format "#{b:pane_current_path}"

# Claude Code: Shift+Enter newlines, notifications, focus tracking
set -gq allow-passthrough on
set -g focus-events on
set -sq extended-keys on
set -asq terminal-features "xterm*:extkeys"

# prefix is Ctrl-a (Ctrl-b still works)
set -g prefix C-a
set -g prefix2 C-b
bind C-a send-prefix

# splits & windows keep the current directory
unbind '"'
unbind %
bind | split-window -h -c "#{pane_current_path}"
bind - split-window -v -c "#{pane_current_path}"
bind c new-window -c "#{pane_current_path}"

# vim-style pane movement / resizing, Alt+arrows without prefix
bind h select-pane -L
bind j select-pane -D
bind k select-pane -U
bind l select-pane -R
bind -r H resize-pane -L 5
bind -r J resize-pane -D 3
bind -r K resize-pane -U 3
bind -r L resize-pane -R 5
bind -n M-Left select-pane -L
bind -n M-Right select-pane -R
bind -n M-Up select-pane -U
bind -n M-Down select-pane -D
bind -n M-1 select-window -t 1
bind -n M-2 select-window -t 2
bind -n M-3 select-window -t 3
bind -n M-4 select-window -t 4
bind -n M-5 select-window -t 5

# copy mode like vim (y also reaches the system clipboard via OSC 52)
bind -T copy-mode-vi v send -X begin-selection
bind -T copy-mode-vi y send -X copy-selection-and-cancel

# ✻ Claude Code shortcuts
bind a split-window -h -l 40% -c "#{pane_current_path}" "claude || (echo 'Claude Code not found'; read x)"
bind A new-window -n claude -c "#{pane_current_path}" "claude || (echo 'Claude Code not found'; read x)"

# popups (tmux 3.2+): theme picker, scratch shell, lazygit, btop
bind T display-popup -E -w 85% -h 80% "$BIN/glowup pick"
bind P display-popup -E -w 80% -h 75% -d "#{pane_current_path}"
bind g display-popup -E -w 90% -h 90% -d "#{pane_current_path}" "lazygit"
bind b display-popup -E -w 90% -h 90% "btop"

bind r source-file "$TMUX_CONF" \; display " config reloaded"

source-file "$GDIR/tmux-theme.conf"
EOF

  local PFX="#{?client_prefix,$RED,$ACCENT}"
  cat > "$GDIR/tmux-theme.conf" <<EOF
# glowup tmux theme: $LABEL
set -g status-style "bg=$BG,fg=$FG"
set -g status-justify left
set -g status-left-length 40
set -g status-right-length 120
set -g status-left "#[fg=$PFX,bg=$BG]$RL#[fg=$BG,bg=$PFX,bold]$I_TERM #S #[fg=$PFX,bg=$BG,nobold]$RR "
set -g window-status-separator ""
setw -g window-status-format "#[fg=$MUTED,bg=$BG] #I #W#{?#{==:#{@claude},working}, #[fg=$ACCENT2]✻,#{?#{==:#{@claude},waiting}, #[fg=$YELLOW#,bold]◆,#{?#{==:#{@claude},done}, #[fg=$GREEN]✓,#{?#{==:#{pane_current_command},claude}, ✻,}}}}#{?window_bell_flag, #[fg=$YELLOW]●,} "
setw -g window-status-current-format "#[fg=$ACCENT2,bg=$BG]$RL#[fg=$BG,bg=$ACCENT2,bold]#I #W#{?#{==:#{@claude},working}, ✻,#{?#{==:#{@claude},waiting}, ◆,#{?#{==:#{@claude},done}, ✓,#{?#{==:#{pane_current_command},claude}, ✻,}}}}#{?window_zoomed_flag, $I_ZOOM,}#[fg=$ACCENT2,bg=$BG,nobold]$RR"
set -g status-right "#[fg=$SURFACE,bg=$BG]$RL#[fg=$FG,bg=$SURFACE]$I_CAL %a %d %b #[fg=$ACCENT2]│#[fg=$FG] $I_CLOCK %H:%M #[fg=$ACCENT,bg=$SURFACE]$RL#[fg=$BG,bg=$ACCENT,bold]$I_HOST #h #[fg=$ACCENT,bg=$BG,nobold]$RR"
set -g pane-border-style "fg=$SURFACE2"
set -g pane-active-border-style "fg=$ACCENT"
set -gq pane-border-lines heavy
set -gq pane-border-status off
set -g message-style "bg=$SURFACE,fg=$ACCENT,bold"
set -g message-command-style "bg=$SURFACE,fg=$ACCENT2"
setw -g mode-style "bg=$ACCENT,fg=$BG"
setw -g clock-mode-colour "$ACCENT"
set -g display-panes-active-colour "$ACCENT"
set -g display-panes-colour "$SURFACE2"
set -gq popup-style "bg=$BG"
set -gq popup-border-style "fg=$ACCENT"
set -gq popup-border-lines rounded
set -gq menu-style "bg=$SURFACE,fg=$FG"
set -gq menu-selected-style "bg=$ACCENT,fg=$BG"
set -gq menu-border-style "fg=$ACCENT"
EOF

  append_block "$TMUX_CONF" "source-file \"$GDIR/tmux.conf\""
  ok "tmux  → $TMUX_CONF"
}

reload_tmux() {
  has tmux && tmux info >/dev/null 2>&1 || return 0
  tmux source-file "$TMUX_CONF" >/dev/null 2>&1 && tmux refresh-client -S >/dev/null 2>&1
  tmux display-message "✦ glowup: $LABEL" >/dev/null 2>&1
  return 0
}

# ═════════════════════════════════════════════════════════════════════════
# ── shared shell theme (eza / fzf / bat colours) ─────────────────────────
# ═════════════════════════════════════════════════════════════════════════
eza_colors() { # truecolor EZA_COLORS: quiet metadata so filenames pop
  local m g y r c a b
  m="38;2;$(hexrgb "$MUTED")"; g="38;2;$(hexrgb "$GREEN")"; y="38;2;$(hexrgb "$YELLOW")"
  r="38;2;$(hexrgb "$RED")"; c="38;2;$(hexrgb "$CYAN")"; a="38;2;$(hexrgb "$ACCENT")"; b="38;2;$(hexrgb "$BLUE")"
  printf 'di=1;%s:ex=1;%s:ln=%s:da=%s:uu=1;%s:un=%s:gu=%s:gn=%s:ur=%s:uw=%s:ux=%s:ue=%s:gr=%s:gw=%s:gx=%s:tr=%s:tw=%s:tx=%s:sn=%s:sb=%s:xa=%s:hd=4;%s' \
    "$a" "$g" "$c" "$m" "$b" "$m" "$m" "$m" "$y" "$r" "$g" "$g" "$y" "$r" "$g" "$y" "$r" "$g" "$c" "$m" "$m" "$m"
}
fzf_opts() {
  printf '%s' "--layout=reverse --border=rounded --height=50% --info=inline-right --prompt='❯ ' --pointer='▶' --marker='✓' --separator='─' --scrollbar='│' --color=bg+:$SURFACE,bg:-1,gutter:-1,spinner:$ACCENT2,hl:$RED,fg:$FG,header:$RED,info:$ACCENT,pointer:$ACCENT2,marker:$GREEN,fg+:$FG,prompt:$ACCENT,hl+:$RED,border:$SURFACE2,label:$ACCENT,query:$FG,separator:$SURFACE2,scrollbar:$SURFACE2"
}

# ═════════════════════════════════════════════════════════════════════════
# ── bash (your login shell) ──────────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
write_bash() {
  mkdir -p "$GDIR"
  cat > "$GDIR/bash-theme.bash" <<EOF
# glowup bash theme: $LABEL (regenerated by glowup)
export GLOWUP_THEME='$THEME' GLOWUP_ICONS='$ICONS'
GLOWUP_ACCENT='$(hexrgb "$ACCENT")' GLOWUP_ACCENT2='$(hexrgb "$ACCENT2")' GLOWUP_FG='$(hexrgb "$FG")' GLOWUP_MUTED='$(hexrgb "$MUTED")'
export BAT_THEME='$BAT'
export EZA_COLORS='$(eza_colors)'
export FZF_DEFAULT_OPTS="$(fzf_opts)"
EOF

  cat > "$GDIR/glowup.bash" <<'EOF'
# glowup — managed file (re-created by `glowup install`). Your own tweaks go
# in ~/.bashrc *below* the glowup block so they win.
case $- in *i*) ;; *) return 0 ;; esac

__glowup_cfg="${XDG_CONFIG_HOME:-$HOME/.config}/glowup"
__glowup_has() { command -v "$1" >/dev/null 2>&1; }
__glowup_path() { case ":$PATH:" in *":$1:"*) ;; *) [ -d "$1" ] && PATH="$1:$PATH" ;; esac; }

# ── PATH ──
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
__glowup_path /usr/local/go/bin
__glowup_path "$HOME/go/bin"
__glowup_path "$HOME/.local/bin"
export PATH

# ── environment ──
# Windows Terminal / VS Code do truecolor but don't always say so (delta, bat, btop check this)
if [ -z "${COLORTERM:-}" ] && { [ -n "${WT_SESSION:-}" ] || [ "${TERM_PROGRAM:-}" = vscode ]; }; then export COLORTERM=truecolor; fi
if __glowup_has nvim; then export EDITOR=nvim VISUAL=nvim; fi
export GPG_TTY=$(tty)
export HISTSIZE=-1 HISTFILESIZE=-1 HISTCONTROL=ignoreboth:erasedups HISTTIMEFORMAT='%F %T  '
shopt -s histappend checkwinsize cdspell globstar 2>/dev/null
[ -f "$__glowup_cfg/bash-theme.bash" ] && . "$__glowup_cfg/bash-theme.bash"
if __glowup_has fd; then
  export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
  export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
  export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
fi
__glowup_has bat && export FZF_CTRL_T_OPTS="--preview 'bat -n --color=always --line-range :200 {}'"
__glowup_has eza && export FZF_ALT_C_OPTS="--preview 'eza --tree --level=2 --icons=auto --color=always {}'"
__glowup_has bat && export MANPAGER="sh -c 'col -bx | bat -l man -p'" MANROFFOPT='-c'

# ── modern replacements (originals still reachable via \cmd or `command cmd`) ──
if __glowup_has eza; then
  alias ls='eza --group-directories-first --icons=auto'
  alias ll='eza -la --group-directories-first --icons=auto --git'
  alias la='eza -a --group-directories-first --icons=auto'
  alias lt='eza --tree --level=2 --icons=auto'
fi
if __glowup_has bat; then alias cat='bat -pp'
elif __glowup_has batcat; then alias bat='batcat'; alias cat='batcat -pp'; fi
__glowup_has nvim && { alias vim='nvim'; alias vi='nvim'; }
__glowup_has duf && alias df='duf'
__glowup_has btop && alias top='btop'
__glowup_has lazygit && alias lg='lazygit'
__glowup_has podman && ! __glowup_has docker && alias docker='podman'
alias grep='grep --color=auto'
alias ..='cd ..' ...='cd ../..'

# ── git & claude shortcuts ──
alias g='git' gs='git status -sb' ga='git add' gc='git commit -m' gp='git push' gd='git diff'
alias gl='git log --oneline --graph --decorate -20'
alias cc='claude' ccc='claude --continue' ccr='claude --resume'
alias th='glowup theme'

# t [name] — attach to (or create) a tmux session named after this folder
t() {
  local name; name=$(basename "$PWD"); name=${name//./_}; [ -n "${1:-}" ] && name=$1
  if [ -n "${TMUX:-}" ]; then
    tmux has-session -t="$name" 2>/dev/null || tmux new-session -ds "$name" -c "$PWD"
    tmux switch-client -t "$name"
  else tmux new-session -A -s "$name" -c "$PWD"; fi
}

# glowup wrapper: re-applies colours to this shell after a theme switch
glowup() {
  command glowup "$@" || return
  case "${1:-}" in ''|theme|pick|install) [ -f "$__glowup_cfg/bash-theme.bash" ] && . "$__glowup_cfg/bash-theme.bash" ;; esac
}

# ── tools ──
if __glowup_has fzf; then
  if fzf --bash >/dev/null 2>&1; then eval "$(fzf --bash)"
  elif [ -f /usr/share/fzf/shell/key-bindings.bash ]; then . /usr/share/fzf/shell/key-bindings.bash; fi
fi
__glowup_has zoxide && eval "$(zoxide init bash)"

# greeting (export GLOWUP_QUIET=1 to silence)
if [ -z "${GLOWUP_QUIET:-}" ] && [ -z "${TMUX:-}" ] && [ -z "${__GLOWUP_GREETED:-}" ]; then
  export __GLOWUP_GREETED=1
  printf '\n  \033[1;38;2;%sm✦ \033[0;38;2;%sm%s@%s\033[38;2;%sm  ·  %s  ·  \033[38;2;%sm%s\033[0m\n\n' \
    "$GLOWUP_ACCENT" "$GLOWUP_FG" "$USER" "${HOSTNAME%%.*}" "$GLOWUP_MUTED" "$(date '+%a %d %b, %H:%M')" "$GLOWUP_ACCENT2" "$GLOWUP_THEME"
fi

# starship goes last: it wraps PROMPT_COMMAND
if __glowup_has starship; then eval "$(starship init bash)"
else PS1='\[\e[1;38;2;'"$GLOWUP_ACCENT"'m\]\w\[\e[0m\]\n\[\e[38;2;'"$GLOWUP_ACCENT2"'m\]❯\[\e[0m\] '; fi
unset -f __glowup_path
EOF
  append_block "$BASHRC" "[ -f \"$GDIR/glowup.bash\" ] && . \"$GDIR/glowup.bash\""
  ok "bash  → $BASHRC (sources $GDIR/glowup.bash)"
}

# ═════════════════════════════════════════════════════════════════════════
# ── fish ─────────────────────────────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
write_fish() {
  mkdir -p "$FISH_DIR/conf.d" "$GDIR"
  n() { printf '%s' "${1#\#}"; }   # fish colours without '#'
  cat > "$GDIR/fish-theme.fish" <<EOF
# glowup fish theme: $LABEL (regenerated by glowup)
set -g glowup_theme $THEME
set -g glowup_icons $ICONS
set -g glowup_fg $(n "$FG")
set -g glowup_muted $(n "$MUTED")
set -g glowup_accent $(n "$ACCENT")
set -g glowup_accent2 $(n "$ACCENT2")
set -g glowup_green $(n "$GREEN")
set -g glowup_red $(n "$RED")

set -g fish_color_normal $(n "$FG")
set -g fish_color_command $(n "$BLUE")
set -g fish_color_keyword $(n "$MAGENTA")
set -g fish_color_quote $(n "$GREEN")
set -g fish_color_redirection $(n "$CYAN")
set -g fish_color_end $(n "$ORANGE")
set -g fish_color_error $(n "$RED")
set -g fish_color_param $(n "$FG")
set -g fish_color_option $(n "$ACCENT2")
set -g fish_color_comment $(n "$MUTED") --italics
set -g fish_color_operator $(n "$CYAN")
set -g fish_color_escape $(n "$ACCENT2")
set -g fish_color_autosuggestion $(n "$MUTED")
set -g fish_color_valid_path --underline
set -g fish_color_cancel $(n "$RED")
set -g fish_color_selection --background=$(n "$SURFACE2")
set -g fish_color_search_match --background=$(n "$SURFACE2")
set -g fish_color_cwd $(n "$ACCENT")
set -g fish_color_user $(n "$CYAN")
set -g fish_color_host $(n "$BLUE")
set -g fish_pager_color_progress $(n "$MUTED")
set -g fish_pager_color_prefix $(n "$ACCENT") --bold
set -g fish_pager_color_completion $(n "$FG")
set -g fish_pager_color_description $(n "$MUTED")
set -g fish_pager_color_selected_background --background=$(n "$SURFACE")

set -gx BAT_THEME "$BAT"
set -gx EZA_COLORS "$(eza_colors)"
set -gx FZF_DEFAULT_OPTS "$(fzf_opts)"
EOF

  cat > "$FISH_DIR/conf.d/glowup.fish" <<'EOF'
# glowup — managed file (re-created by `glowup install`)
status is-interactive; or return

fish_add_path -g ~/.local/bin ~/go/bin ~/.cargo/bin /usr/local/go/bin
set -l glowup_cfg (test -n "$XDG_CONFIG_HOME"; and echo $XDG_CONFIG_HOME; or echo ~/.config)/glowup
test -f $glowup_cfg/fish-theme.fish; and source $glowup_cfg/fish-theme.fish

if not set -q COLORTERM; and begin; set -q WT_SESSION; or test "$TERM_PROGRAM" = vscode; end
    set -gx COLORTERM truecolor
end
type -q nvim; and set -gx EDITOR nvim; and set -gx VISUAL nvim
set -gx GPG_TTY (tty)
if type -q fd
    set -gx FZF_DEFAULT_COMMAND 'fd --type f --hidden --follow --exclude .git'
    set -gx FZF_CTRL_T_COMMAND $FZF_DEFAULT_COMMAND
end
type -q bat; and set -gx MANPAGER "sh -c 'col -bx | bat -l man -p'"

# ── tools ──
type -q starship; and starship init fish | source
type -q zoxide; and zoxide init fish | source
type -q fzf; and fzf --fish 2>/dev/null | source

# ── modern replacements (same as bash) ──
if type -q eza
    alias ls 'eza --group-directories-first --icons=auto'
    alias ll 'eza -la --group-directories-first --icons=auto --git'
    alias la 'eza -a --group-directories-first --icons=auto'
    alias lt 'eza --tree --level=2 --icons=auto'
end
if type -q bat
    alias cat 'bat -pp'
else if type -q batcat
    alias bat batcat
    alias cat 'batcat -pp'
end
type -q nvim; and alias vim nvim; and alias vi nvim
type -q duf; and alias df duf
type -q btop; and alias top btop
type -q lazygit; and abbr -a lg lazygit
type -q podman; and not type -q docker; and alias docker podman

# ── abbreviations ──
abbr -a g git
abbr -a gs 'git status -sb'
abbr -a ga 'git add'
abbr -a gc 'git commit -m'
abbr -a gp 'git push'
abbr -a gl 'git log --oneline --graph --decorate -20'
abbr -a gd 'git diff'
abbr -a cc claude
abbr -a ccc 'claude --continue'
abbr -a ccr 'claude --resume'
abbr -a .. 'cd ..'
abbr -a ... 'cd ../..'
abbr -a th 'glowup theme'

# t [name] — attach to (or create) a tmux session named after this folder
function t --description 'tmux session for this folder'
    set -l name (string replace -a '.' '_' (basename (pwd)))
    set -q argv[1]; and set name $argv[1]
    if set -q TMUX
        tmux has-session -t="$name" 2>/dev/null; or tmux new-session -ds "$name" -c (pwd)
        tmux switch-client -t "$name"
    else
        tmux new-session -A -s "$name" -c (pwd)
    end
end

# glowup wrapper: re-applies colours to this shell after a theme switch
function glowup
    command glowup $argv; or return
    switch "$argv[1]"
        case '' theme pick install
            set -l f (test -n "$XDG_CONFIG_HOME"; and echo $XDG_CONFIG_HOME; or echo ~/.config)/glowup/fish-theme.fish
            test -f $f; and source $f
    end
end

function fish_greeting
    set -q glowup_quiet; and return   # `set -U glowup_quiet 1` to silence
    set -q TMUX; and return
    echo
    set_color $glowup_accent --bold; printf '  ✦ '
    set_color normal; set_color $glowup_fg; printf '%s@%s' $USER (prompt_hostname)
    set_color $glowup_muted; printf '  ·  %s  ·  ' (date '+%a %d %b, %H:%M')
    set_color $glowup_accent2; printf '%s\n' $glowup_theme
    set_color normal
    echo
end

# fallback prompt when starship isn't installed
if not type -q starship
    function fish_prompt
        set -l last $status
        echo
        set_color $glowup_accent --bold; printf '%s' (prompt_pwd)
        set -l branch (command git branch --show-current 2>/dev/null)
        if test -n "$branch"
            set_color normal; set_color $glowup_accent2
            test "$glowup_icons" = nerd; and printf '   %s' $branch; or printf '  git:%s' $branch
        end
        echo
        test $last -eq 0; and set_color $glowup_green; or set_color $glowup_red
        printf '❯ '; set_color normal
    end
end
EOF
  ok "fish  → $FISH_DIR/conf.d/glowup.fish"
}

# ═════════════════════════════════════════════════════════════════════════
# ── starship ─────────────────────────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
write_starship() {
  local tpl
  IFS= read -r -d '' tpl <<'EOF'
"$schema" = 'https://starship.rs/config-schema.json'
# managed by glowup — switch with: glowup theme <name>
add_newline = true
command_timeout = 800
palette = "glowup"

format = """
[@RL@](fg:c1)\
$os\
$username\
[@RR@](bg:c2 fg:c1)\
$directory\
[@RR@](fg:c2 bg:c3)\
$git_branch\
$git_status\
[@RR@](fg:c3 bg:c4)\
$nodejs\
$python\
$rust\
$golang\
$terraform\
$kubernetes\
$aws\
$container\
[@RR@](fg:c4 bg:c5)\
$cmd_duration\
$time\
[@RR@ ](fg:c5)\
$line_break$character"""

[os]
disabled = @OS_DISABLED@
style = "bg:c1 fg:base"
format = '[ $symbol]($style)'

[os.symbols]
Macos = "@APPLE@"
Linux = "@LINUX@"
Ubuntu = "@LINUX@"
Debian = "@LINUX@"
Fedora = "@FEDORA@"
Arch = "@LINUX@"

[username]
show_always = true
style_user = "bg:c1 fg:base bold"
style_root = "bg:c1 fg:red bold"
format = '[ $user ]($style)'

[directory]
style = "bg:c2 fg:base bold"
format = "[ $path ]($style)"
truncation_length = 3
truncation_symbol = "…/"
read_only = " ro"

[git_branch]
symbol = "@GIT@"
style = "bg:c3"
format = '[[ $symbol $branch ](fg:text bg:c3)]($style)'

[git_status]
style = "bg:c3"
format = '[[($all_status$ahead_behind )](fg:yellow bg:c3)]($style)'

[nodejs]
symbol = "@NODE@"
style = "bg:c4"
format = '[[ $symbol( $version) ](fg:text bg:c4)]($style)'

[python]
symbol = "@PY@"
style = "bg:c4"
format = '[[ $symbol( $version)( \($virtualenv\)) ](fg:text bg:c4)]($style)'

[rust]
symbol = "@RUST@"
style = "bg:c4"
format = '[[ $symbol( $version) ](fg:text bg:c4)]($style)'

[golang]
symbol = "@GO@"
style = "bg:c4"
format = '[[ $symbol( $version) ](fg:text bg:c4)]($style)'

[terraform]
symbol = "@TF@"
style = "bg:c4"
format = '[[ $symbol $workspace ](fg:magenta bg:c4)]($style)'

[kubernetes]
disabled = false
symbol = "@K8S@"
style = "bg:c4"
format = '[[ $symbol $context( \($namespace\)) ](fg:cyan bg:c4)]($style)'
detect_files = ["kustomization.yaml", "Chart.yaml", "skaffold.yaml"]
detect_extensions = []

[aws]
symbol = "@AWS@"
style = "bg:c4"
format = '[[ $symbol( $profile)( \($region\)) ](fg:orange bg:c4)]($style)'

[container]
style = "bg:c4"
format = '[[ ⬢ $name ](fg:muted bg:c4)]($style)'

[cmd_duration]
min_time = 2000
style = "bg:c5"
format = '[[ took $duration ](fg:yellow bg:c5)]($style)'

[time]
disabled = false
time_format = "%R"
style = "bg:c5"
format = '[[ @CLOCK@ $time ](fg:muted bg:c5)]($style)'

[line_break]
disabled = false

[character]
success_symbol = '[❯](bold fg:green)'
error_symbol = '[❯](bold fg:red)'
vimcmd_symbol = '[❮](bold fg:green)'

[palettes.glowup]
EOF
  tpl=${tpl//@RR@/$RR}; tpl=${tpl//@RL@/$RL}; tpl=${tpl//@GIT@/$I_GIT}
  tpl=${tpl//@NODE@/$I_NODE}; tpl=${tpl//@PY@/$I_PY}; tpl=${tpl//@RUST@/$I_RUST}; tpl=${tpl//@GO@/$I_GO}
  tpl=${tpl//@CLOCK@/$I_CLOCK}; tpl=${tpl//@APPLE@/$I_APPLE}; tpl=${tpl//@LINUX@/$I_LINUX}
  tpl=${tpl//@FEDORA@/${I_FEDORA:-$I_LINUX}}; tpl=${tpl//@K8S@/$I_K8S}; tpl=${tpl//@AWS@/$I_AWS}; tpl=${tpl//@TF@/$I_TF}
  tpl=${tpl//@OS_DISABLED@/$OS_DISABLED}
  backup "$STARSHIP_TOML"
  {
    printf '%s' "$tpl"
    printf 'base = "%s"\ntext = "%s"\nmuted = "%s"\n' "$BG" "$FG" "$MUTED"
    printf 'c1 = "%s"\nc2 = "%s"\nc3 = "%s"\nc4 = "%s"\nc5 = "%s"\n' "$ACCENT" "$ACCENT2" "$SURFACE2" "$SURFACE" "$SURFACE"
    printf 'red = "%s"\ngreen = "%s"\nyellow = "%s"\nblue = "%s"\nmagenta = "%s"\ncyan = "%s"\norange = "%s"\n' \
      "$RED" "$GREEN" "$YELLOW" "$BLUE" "$MAGENTA" "$CYAN" "$ORANGE"
  } > "$STARSHIP_TOML"
  ok "starship → $STARSHIP_TOML"
}

# ═════════════════════════════════════════════════════════════════════════
# ── git / delta, lazygit, btop ───────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
write_git() {
  has git || return 0
  mkdir -p "$GDIR"
  {
    echo "# managed by glowup — theme: $LABEL (included from ~/.gitconfig)"
    echo "[init]"; echo "	defaultBranch = main"
    echo "[merge]"; echo "	conflictStyle = zdiff3"
    echo "[diff]"; echo "	colorMoved = default"
    if has delta; then
      cat <<EOF
[core]
	pager = delta
[interactive]
	diffFilter = delta --color-only
[delta]
	navigate = true
	line-numbers = true
	hyperlinks = false
	$( [ "$MODE" = light ] && echo "light = true" || echo "dark = true" )
	syntax-theme = $BAT
	file-style = "$ACCENT" bold
	file-decoration-style = "$ACCENT" ul
	hunk-header-style = file line-number syntax
	hunk-header-decoration-style = "$SURFACE2" box
	hunk-header-line-number-style = "$ACCENT2"
	line-numbers-zero-style = "$MUTED"
	line-numbers-minus-style = "$RED"
	line-numbers-plus-style = "$GREEN"
	line-numbers-left-style = "$SURFACE2"
	line-numbers-right-style = "$SURFACE2"
	minus-style = syntax "$DIFF_DEL"
	minus-emph-style = syntax "$DIFF_DEL_W"
	plus-style = syntax "$DIFF_ADD"
	plus-emph-style = syntax "$DIFF_ADD_W"
	map-styles = bold purple => syntax "$SURFACE", bold cyan => syntax "$SURFACE2"
	blame-palette = "$BG" "$SURFACE" "$SURFACE2"
	merge-conflict-begin-symbol = ▼
	merge-conflict-end-symbol = ▲
EOF
    fi
  } > "$GLOWUP_GITCONFIG"
  if ! git config --global --get-all include.path 2>/dev/null | grep -qxF "$GLOWUP_GITCONFIG"; then
    backup "$HOME/.gitconfig"
    git config --global --add include.path "$GLOWUP_GITCONFIG"
  fi
  ok "git   → $GLOWUP_GITCONFIG ${CD}(delta themed, included from ~/.gitconfig)${C0}"
}

write_lazygit() {
  has lazygit || return 0
  if ! managed_or_absent "$LAZYGIT_CFG"; then warn "lazygit: $LAZYGIT_CFG is yours — not touching it"; return 0; fi
  mkdir -p "$(dirname "$LAZYGIT_CFG")"
  local nf=""; [ "$ICONS" = nerd ] && nf='  nerdFontsVersion: "3"'
  cat > "$LAZYGIT_CFG" <<EOF
# managed by glowup — theme: $LABEL (delete this line to take ownership)
gui:
$nf
  border: rounded
  theme:
    activeBorderColor: ["$ACCENT", bold]
    inactiveBorderColor: ["$SURFACE2"]
    searchingActiveBorderColor: ["$YELLOW", bold]
    optionsTextColor: ["$BLUE"]
    selectedLineBgColor: ["$SURFACE"]
    inactiveViewSelectedLineBgColor: ["$SURFACE"]
    cherryPickedCommitFgColor: ["$ACCENT"]
    cherryPickedCommitBgColor: ["$SURFACE2"]
    markedBaseCommitFgColor: ["$BLUE"]
    markedBaseCommitBgColor: ["$YELLOW"]
    unstagedChangesColor: ["$RED"]
    defaultFgColor: ["$FG"]
  authorColors:
    "*": "$ACCENT2"
EOF
  ok "lazygit → $LAZYGIT_CFG"
}

write_btop() {
  has btop || return 0
  mkdir -p "$BTOP_DIR/themes"
  cat > "$BTOP_DIR/themes/glowup.theme" <<EOF
# managed by glowup — theme: $LABEL
theme[main_bg]="$BG"
theme[main_fg]="$FG"
theme[title]="$FG"
theme[hi_fg]="$ACCENT"
theme[selected_bg]="$SURFACE2"
theme[selected_fg]="$ACCENT2"
theme[inactive_fg]="$MUTED"
theme[graph_text]="$MUTED"
theme[meter_bg]="$SURFACE2"
theme[proc_misc]="$ACCENT2"
theme[cpu_box]="$ACCENT"
theme[mem_box]="$GREEN"
theme[net_box]="$CYAN"
theme[proc_box]="$ACCENT2"
theme[div_line]="$SURFACE2"
theme[temp_start]="$GREEN"
theme[temp_mid]="$YELLOW"
theme[temp_end]="$RED"
theme[cpu_start]="$ACCENT"
theme[cpu_mid]="$ACCENT2"
theme[cpu_end]="$RED"
theme[free_start]="$GREEN"
theme[free_mid]="$GREEN"
theme[free_end]="$CYAN"
theme[cached_start]="$BLUE"
theme[cached_mid]="$BLUE"
theme[cached_end]="$CYAN"
theme[available_start]="$YELLOW"
theme[available_mid]="$YELLOW"
theme[available_end]="$ORANGE"
theme[used_start]="$ACCENT2"
theme[used_mid]="$MAGENTA"
theme[used_end]="$RED"
theme[download_start]="$CYAN"
theme[download_mid]="$BLUE"
theme[download_end]="$ACCENT"
theme[upload_start]="$ACCENT2"
theme[upload_mid]="$MAGENTA"
theme[upload_end]="$RED"
theme[process_start]="$GREEN"
theme[process_mid]="$YELLOW"
theme[process_end]="$RED"
EOF
  local conf="$BTOP_DIR/btop.conf"
  if [ -f "$conf" ]; then
    if ! grep -q '^color_theme = "glowup"' "$conf"; then
      backup "$conf"
      if grep -q '^color_theme' "$conf"; then sed -i.glowup.bak 's|^color_theme.*|color_theme = "glowup"|' "$conf" && rm -f "$conf.glowup.bak"
      else echo 'color_theme = "glowup"' >> "$conf"; fi
    fi
  else
    printf '#? Config file for btop (glowup seeded the theme; btop fills in the rest)\ncolor_theme = "glowup"\ntheme_background = False\ntruecolor = True\nrounded_corners = True\n' > "$conf"
  fi
  ok "btop  → $BTOP_DIR/themes/glowup.theme"
}

# ═════════════════════════════════════════════════════════════════════════
# ── Windows Terminal (WSL) ───────────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
wt_settings_path() {
  [ -n "${GLOWUP_WT_SETTINGS:-}" ] && { printf '%s' "$GLOWUP_WT_SETTINGS"; return 0; }   # override (testing)
  local f
  for f in /mnt/c/Users/*/AppData/Local/Packages/Microsoft.WindowsTerminal_*/LocalState/settings.json \
           /mnt/c/Users/*/AppData/Local/Packages/Microsoft.WindowsTerminalPreview_*/LocalState/settings.json \
           "/mnt/c/Users/"*"/AppData/Local/Microsoft/Windows Terminal/settings.json"; do
    [ -f "$f" ] && { printf '%s' "$f"; return 0; }
  done
  return 1
}

write_wt() { # wt apply|remove
  is_wsl || return 0
  has python3 || { warn "Windows Terminal: python3 needed to edit settings"; return 0; }
  local f; f=$(wt_settings_path) || { warn "Windows Terminal settings.json not found — skipping"; return 0; }
  backup "$f"
  local B_RED B_GREEN B_YELLOW B_BLUE B_MAGENTA B_CYAN B_WHITE
  B_RED=$(mix "$RED" "$LIFT" 85); B_GREEN=$(mix "$GREEN" "$LIFT" 85); B_YELLOW=$(mix "$YELLOW" "$LIFT" 85)
  B_BLUE=$(mix "$BLUE" "$LIFT" 85); B_MAGENTA=$(mix "$MAGENTA" "$LIFT" 85); B_CYAN=$(mix "$CYAN" "$LIFT" 85)
  B_WHITE=$(mix "$FG" "$LIFT" 85)
  local W_BLACK=$SURFACE W_WHITE=$FG; [ "$MODE" = light ] && { W_BLACK=$FG; W_WHITE=$SURFACE2; }
  local out
  out=$(python3 - "$1" "$f" "${WSL_DISTRO_NAME:-}" "$WT_PREV_SCHEME" "$ICONS" \
    "$BG" "$FG" "$ACCENT" "$SURFACE2" "$W_BLACK" "$RED" "$GREEN" "$YELLOW" "$BLUE" "$MAGENTA" "$CYAN" "$W_WHITE" \
    "$MUTED" "$B_RED" "$B_GREEN" "$B_YELLOW" "$B_BLUE" "$B_MAGENTA" "$B_CYAN" "$B_WHITE" <<'PY'
import json, os, sys, tempfile
mode, path, distro, prev, icons = sys.argv[1:6]
c = sys.argv[6:]
keys = ["background","foreground","cursorColor","selectionBackground","black","red","green","yellow","blue","purple","cyan","white",
        "brightBlack","brightRed","brightGreen","brightYellow","brightBlue","brightPurple","brightCyan","brightWhite"]
try:
    raw = open(path, encoding="utf-8-sig").read()
    d = json.loads(raw)
except Exception as e:
    print(f"ERR settings.json is not plain JSON ({e}); leaving it alone"); sys.exit(0)
before = json.dumps(d, sort_keys=True)
schemes = [s for s in d.get("schemes", []) if s.get("name") != "glowup"]
profiles = d.get("profiles", {})
plist = profiles.get("list", []) if isinstance(profiles, dict) else profiles
target = [p for p in plist if distro and p.get("name") == distro] or \
         [p for p in plist if p.get("source") == "Microsoft.WSL" and not p.get("hidden") and "podman" not in p.get("name","")][:1]
old = ""
if mode == "apply":
    s = {"name": "glowup"}; s.update(dict(zip(keys, c)))
    schemes.append(s)
    for p in target:
        cur = p.get("colorScheme", "")
        if cur != "glowup": old = cur or "-"
        p["colorScheme"] = "glowup"
        if icons == "nerd":
            font = p.setdefault("font", {})
            if "Nerd" not in font.get("face", ""): font["face"] = "JetBrainsMono Nerd Font"
            font.setdefault("size", 11)
        p.setdefault("padding", "10, 8, 10, 8")
        p.setdefault("cursorShape", "bar")
else:
    for p in target:
        if p.get("colorScheme") == "glowup":
            if prev and prev != "-": p["colorScheme"] = prev
            else: p.pop("colorScheme", None)
d["schemes"] = schemes
if json.dumps(d, sort_keys=True) == before:
    print("OK " + ",".join(p.get("name","?") for p in target) + "|" + old); sys.exit(0)
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    fh.write(json.dumps(d, indent=4, ensure_ascii=False).replace("\n", "\r\n") + "\r\n")
os.replace(tmp, path)
print("OK " + ",".join(p.get("name","?") for p in target) + "|" + old)
PY
)
  case "$out" in
    ERR*) warn "Windows Terminal: ${out#ERR }" ;;
    OK*) local rest=${out#OK }; local prof=${rest%%|*} old=${rest#*|}
         [ -n "$old" ] && [ "$1" = apply ] && WT_PREV_SCHEME="$old"
         if [ "$1" = apply ]; then ok "Windows Terminal → scheme 'glowup' on profile ${prof:-?}"; else ok "Windows Terminal scheme removed"; fi ;;
    *) warn "Windows Terminal: could not update settings" ;;
  esac
}

# ═════════════════════════════════════════════════════════════════════════
# ── Claude Code ──────────────────────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
write_claude_themes() { # one custom theme per glowup theme, so /theme lists them all
  mkdir -p "$CLAUDE_DIR/themes"
  local t
  for t in $THEMES; do
    load_theme "$t"
    cat > "$CLAUDE_DIR/themes/glowup-$t.json" <<EOF
{
  "name": "glowup · $LABEL",
  "base": "$MODE",
  "overrides": {
    "claude": "$ACCENT",
    "claudeShimmer": "$SHIM_ACCENT",
    "text": "$FG",
    "inverseText": "$BG",
    "inactive": "$MUTED",
    "inactiveShimmer": "$SHIM_MUTED",
    "subtle": "$SURFACE2",
    "suggestion": "$BLUE",
    "permission": "$MAGENTA",
    "permissionShimmer": "$SHIM_MAGENTA",
    "remember": "$CYAN",
    "success": "$GREEN",
    "error": "$RED",
    "warning": "$YELLOW",
    "warningShimmer": "$SHIM_YELLOW",
    "merged": "$ACCENT2",
    "promptBorder": "$ACCENT",
    "promptBorderShimmer": "$SHIM_BORDER",
    "planMode": "$CYAN",
    "autoAccept": "$MAGENTA",
    "bashBorder": "$ORANGE",
    "ide": "$BLUE",
    "fastMode": "$ORANGE",
    "fastModeShimmer": "$SHIM_ORANGE",
    "effortUltra": "$ACCENT2",
    "diffAdded": "$DIFF_ADD",
    "diffRemoved": "$DIFF_DEL",
    "diffAddedDimmed": "$DIFF_ADD_DIM",
    "diffRemovedDimmed": "$DIFF_DEL_DIM",
    "diffAddedWord": "$DIFF_ADD_W",
    "diffRemovedWord": "$DIFF_DEL_W",
    "userMessageBackground": "$SURFACE",
    "userMessageBackgroundHover": "$SURFACE2",
    "bashMessageBackgroundColor": "$SURFACE",
    "memoryBackgroundColor": "$SURFACE",
    "composerSidebarBackground": "$SURFACE",
    "selectionBg": "$SURFACE2",
    "rate_limit_fill": "$ACCENT",
    "rate_limit_empty": "$SURFACE2",
    "briefLabelYou": "$BLUE",
    "briefLabelClaude": "$ACCENT",
    "red_FOR_SUBAGENTS_ONLY": "$RED",
    "blue_FOR_SUBAGENTS_ONLY": "$BLUE",
    "green_FOR_SUBAGENTS_ONLY": "$GREEN",
    "yellow_FOR_SUBAGENTS_ONLY": "$YELLOW",
    "purple_FOR_SUBAGENTS_ONLY": "$ACCENT2",
    "orange_FOR_SUBAGENTS_ONLY": "$ORANGE",
    "pink_FOR_SUBAGENTS_ONLY": "$MAGENTA",
    "cyan_FOR_SUBAGENTS_ONLY": "$CYAN",
    "rainbow_red": "$RED",
    "rainbow_orange": "$ORANGE",
    "rainbow_yellow": "$YELLOW",
    "rainbow_green": "$GREEN",
    "rainbow_blue": "$BLUE",
    "rainbow_indigo": "$ACCENT",
    "rainbow_violet": "$ACCENT2",
    "rainbow_red_shimmer": "$(mix "$RED" "$LIFT" 70)",
    "rainbow_orange_shimmer": "$(mix "$ORANGE" "$LIFT" 70)",
    "rainbow_yellow_shimmer": "$(mix "$YELLOW" "$LIFT" 70)",
    "rainbow_green_shimmer": "$(mix "$GREEN" "$LIFT" 70)",
    "rainbow_blue_shimmer": "$(mix "$BLUE" "$LIFT" 70)",
    "rainbow_indigo_shimmer": "$(mix "$ACCENT" "$LIFT" 70)",
    "rainbow_violet_shimmer": "$(mix "$ACCENT2" "$LIFT" 70)"
  }
}
EOF
  done
  load_theme "$THEME"
}

write_statusline() {
  mkdir -p "$CLAUDE_DIR"
  cat > "$STATUSLINE" <<'EOF'
#!/usr/bin/env bash
# glowup status line for Claude Code (v3) — colours follow `glowup theme`
#   row 1: ✻ model ⟩  dir ⟩  branch +staged ~mod ?new ↑↓ ⟩ worktree · PR · agent · style · vim      session · cache
#   row 2: heat-bar ctx% tokens │ $cost +/- lines  time │ 5h % ↻ reset · 7d % · ◆ effort
input=$(cat)
PAL="${XDG_CONFIG_HOME:-$HOME/.config}/glowup/palette.env"
BG='#1e1e2e' SURFACE='#313244' SURFACE2='#45475a' FG='#cdd6f4' MUTED='#7f849c' ACCENT='#cba6f7' ACCENT2='#f5c2e7'
RED='#f38ba8' GREEN='#a6e3a1' YELLOW='#f9e2af' BLUE='#89b4fa' MAGENTA='#f5c2e7' CYAN='#94e2d5' ORANGE='#fab387' ICONS=nerd
# shellcheck disable=SC1090
[ -f "$PAL" ] && . "$PAL"
rgb() { local h=${1#\#}; printf '%d;%d;%d' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"; }
fg() { printf '\033[38;2;%sm' "$(rgb "$1")"; }
bg() { printf '\033[48;2;%sm' "$(rgb "$1")"; }
mix() { local a=${1#\#} b=${2#\#} p=$3 i x y o=""; for i in 0 2 4; do x=$((16#${a:$i:2})); y=$((16#${b:$i:2})); o="$o$(printf '%02x' $(( (x*p + y*(100-p)) / 100 )))"; done; printf '#%s' "$o"; }
link() { [ -n "$1" ] && printf '\033]8;;%s\033\\%s\033]8;;\033\\' "$1" "$2" || printf '%s' "$2"; }   # OSC 8 hyperlink
vislen() { printf '%s' "$1" | sed -e $'s/\033\\]8;;[^\033]*\033\\\\//g' -e $'s/\033\\[[0-9;]*m//g' | wc -m; }
R=$'\033[0m'; B=$'\033[1m'
if [ "$ICONS" = nerd ]; then
  SEP=$(printf '\356\202\264'); CAP=$(printf '\356\202\266'); IDIR=$(printf '\357\204\225 '); IGIT=$(printf '\356\202\240 ')
  ICLK=$(printf '\357\200\227 '); ITREE=$(printf '\357\206\273 '); IPR=$(printf '\357\220\207 '); IBOT=$(printf '\363\260\232\251 ')
  ICTX=$(printf '\357\213\233 '); ICACHE=$(printf '\363\260\203\250 ')
else SEP=""; CAP=""; IDIR=""; IGIT="git:"; ICLK=""; ITREE="wt:"; IPR="PR"; IBOT=""; ICTX=""; ICACHE="cache "; fi

if ! command -v jq >/dev/null 2>&1; then printf '✻ glowup: install jq for the full status line'; exit 0; fi
eval "$(printf '%s' "$input" | jq -r '{
  MODEL:   (.model.display_name // "Claude"),
  DIR:     (.workspace.current_dir // .cwd // "."),
  SNAME:   (.session_name // ""),
  SID:     (.session_id // ""),
  PCT:     (.context_window.used_percentage // 0),
  CTXMAX:  (.context_window.context_window_size // 0),
  TOK:     ((.context_window.current_usage // {}) | ((.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0))),
  COST:    (.cost.total_cost_usd // 0),
  DUR:     (.cost.total_duration_ms // 0),
  ADDED:   (.cost.total_lines_added // 0),
  REMOVED: (.cost.total_lines_removed // 0),
  EFFORT:  (.effort.level // ""),
  STYLE:   (.output_style.name // ""),
  VIM:     (.vim.mode // ""),
  AGENT:   (.agent.name // ""),
  WTREE:   (.worktree.name // ""),
  REPO:    (if .workspace.repo.name then "https://\(.workspace.repo.host // "github.com")/\(.workspace.repo.owner)/\(.workspace.repo.name)" else "" end),
  PRN:     (.pr.number // ""),
  PRS:     (.pr.review_state // ""),
  PRURL:   (.pr.url // ""),
  FAST:    (.fast_mode // false),
  CWARM:   (.prompt_cache.warm // ""),
  CSEEN:   (.prompt_cache.caching_observed // false),
  CEXP:    (.prompt_cache.expires_at // ""),
  H5:      (.rate_limits.five_hour.used_percentage // ""),
  H5R:     (.rate_limits.five_hour.resets_at // ""),
  D7:      (.rate_limits.seven_day.used_percentage // "")
} | to_entries[] | "\(.key)=\(.value | tostring | @sh)"' 2>/dev/null)"

COLS=${COLUMNS:-120}; WIDE=1; [ "$COLS" -lt 100 ] && WIDE=0
lvl() { local p=${1%.*}; [ -z "$p" ] && p=0; if [ "$p" -ge 80 ]; then printf '%s' "$RED"; elif [ "$p" -ge 50 ]; then printf '%s' "$YELLOW"; else printf '%s' "$GREEN"; fi; }
human() { awk -v n="${1:-0}" 'BEGIN{ if (n>=1000000) printf "%.1fM", n/1000000; else if (n>=1000) printf "%.0fk", n/1000; else printf "%d", n }'; }
until_ts() { # epoch s/ms or ISO-8601 -> "2h10m"
  local t=$1 s; [ -z "$t" ] && return
  case "$t" in *[!0-9.]*) s=$(date -d "$t" +%s 2>/dev/null) || return ;; *) s=${t%.*}; [ ${#s} -gt 11 ] && s=$((s / 1000)) ;; esac
  s=$((s - $(date +%s))); [ $s -le 0 ] && return
  if [ $s -ge 86400 ]; then printf '%dd%dh' $((s/86400)) $((s%86400/3600)); elif [ $s -ge 3600 ]; then printf '%dh%02dm' $((s/3600)) $((s%3600/60)); else printf '%dm' $(( (s+59)/60 )); fi
}

# ── Clawd state (written by glowup-hook.sh) ──
GCFG="${XDG_CONFIG_HOME:-$HOME/.config}/glowup"; GCACHE="${XDG_CACHE_HOME:-$HOME/.cache}/glowup/claude"
BUDDY=1; [ -f "$GCFG/buddy-off" ] && BUDDY=0
BUDPOS=top; [ -f "$GCFG/buddy-pos" ] && BUDPOS=$(cat "$GCFG/buddy-pos" 2>/dev/null)   # top | side
CSTATE=""; [ -n "$SID" ] && [ -f "$GCACHE/$SID" ] && CSTATE=$(cat "$GCACHE/$SID" 2>/dev/null)
BUDW=0; [ "$BUDDY" = 1 ] && [ "$BUDPOS" = side ] && BUDW=17   # 9-cell Clawd + 6-cell walk track + gap

# ── git ──
dir=${DIR/#$HOME/\~}; base=${dir##*/}; parent=${dir%/*}; parent=${parent##*/}
if [ "$dir" != "$base" ] && [ -n "$parent" ]; then short="$parent/$base"; else short="$dir"; fi
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }
NOW=$(date +%s)
gkey=$(printf '%s' "$DIR" | cksum | cut -d' ' -f1); gcf="$GCACHE/git-$gkey"
if [ -f "$gcf" ] && [ $(( NOW - $(mtime "$gcf") )) -lt 3 ]; then . "$gcf"
else
  branch=$(git -C "$DIR" --no-optional-locks branch --show-current 2>/dev/null)
  [ -z "$branch" ] && branch=$(git -C "$DIR" --no-optional-locks rev-parse --short HEAD 2>/dev/null)
  gitinfo=""
  if [ -n "$branch" ]; then
    counts=$(git -C "$DIR" --no-optional-locks status --porcelain 2>/dev/null | awk '
      /^\?\?/ {u++; next} { if (substr($0,1,1)!=" ") s++; if (substr($0,2,1)!=" ") m++ }
      END { printf "%d %d %d", s, m, u }')
    set -- $counts
    [ "${1:-0}" -gt 0 ] && gitinfo="$gitinfo $(fg "$GREEN")+$1"
    [ "${2:-0}" -gt 0 ] && gitinfo="$gitinfo $(fg "$YELLOW")~$2"
    [ "${3:-0}" -gt 0 ] && gitinfo="$gitinfo $(fg "$MUTED")?$3"
    ab=$(git -C "$DIR" --no-optional-locks rev-list --left-right --count '@{u}...HEAD' 2>/dev/null)
    if [ -n "$ab" ]; then set -- $ab; [ "$2" -gt 0 ] && gitinfo="$gitinfo $(fg "$CYAN")↑$2"; [ "$1" -gt 0 ] && gitinfo="$gitinfo $(fg "$ORANGE")↓$1"; fi
  fi
  mkdir -p "$GCACHE" 2>/dev/null && { printf 'branch=%q\n' "$branch"; printf 'gitinfo=%q\n' "$gitinfo"; } > "$gcf.$$" 2>/dev/null && mv -f "$gcf.$$" "$gcf"
fi

# ── row 1 (left) ──
model="✻ $MODEL"; [ "$FAST" = true ] && model="$model ⚡"
l1="$(fg "$ACCENT")$CAP$(bg "$ACCENT")$(fg "$BG")$B$model $R"
if [ -n "$branch" ]; then
  l1="$l1$(fg "$ACCENT")$(bg "$SURFACE")$SEP$R$(bg "$SURFACE")$(fg "$FG") $IDIR$(link "$REPO" "$short") $R"
  l1="$l1$(fg "$SURFACE")$(bg "$SURFACE2")$SEP$R$(bg "$SURFACE2")$(fg "$ACCENT2") $IGIT$branch$gitinfo $R$(fg "$SURFACE2")$SEP$R"
else
  l1="$l1$(fg "$ACCENT")$(bg "$SURFACE")$SEP$R$(bg "$SURFACE")$(fg "$FG") $IDIR$short $R$(fg "$SURFACE")$SEP$R"
fi
[ -n "$WTREE" ] && l1="$l1  $(fg "$CYAN")$ITREE$WTREE$R"
if [ -n "$PRN" ]; then
  case "$PRS" in approved) pc=$GREEN ;; changes_requested) pc=$RED ;; draft) pc=$MUTED ;; *) pc=$YELLOW ;; esac
  l1="$l1  $(fg "$pc")$(link "$PRURL" "$IPR#$PRN")${PRS:+ ${PRS//_/ }}$R"
fi
[ -n "$AGENT" ] && l1="$l1  $(fg "$BLUE")$IBOT$AGENT$R"
[ "$WIDE" = 1 ] && [ -n "$STYLE" ] && [ "$STYLE" != default ] && l1="$l1  $(fg "$MUTED")✎ $STYLE$R"
case "$VIM" in
  NORMAL) l1="$l1  $(bg "$BLUE")$(fg "$BG")$B NORMAL $R" ;;
  INSERT) l1="$l1  $(bg "$GREEN")$(fg "$BG")$B INSERT $R" ;;
  VISUAL*) l1="$l1  $(bg "$MAGENTA")$(fg "$BG")$B $VIM $R" ;;
esac

# ── row 1 (right): session name + prompt-cache state ──
r1=""
[ -n "$SNAME" ] && r1="$(fg "$ACCENT2")$B$SNAME$R"
if [ "$CWARM" = true ]; then
  left=$(until_ts "$CEXP"); r1="$r1${r1:+  }$(fg "$GREEN")$ICACHE${left:-warm}$R"
elif [ "$CWARM" = false ] && [ "$CSEEN" = true ]; then
  r1="$r1${r1:+  }$(fg "$MUTED")${ICACHE}cold$R"
fi
if [ -n "$r1" ] && [ "$WIDE" = 1 ]; then
  pad=$(( COLS - 6 - BUDW - $(vislen "$l1") - $(vislen "$r1") ))
  [ $pad -ge 2 ] && l1="$l1$(printf '%*s' $pad '')$r1"
fi

# ── row 2: heat-gradient context bar ──
pct=$(printf '%.0f' "${PCT:-0}" 2>/dev/null || echo 0)
cc=$(lvl "$pct"); width=14; [ "$WIDE" = 0 ] && width=8
filled=$(( (pct * width + 50) / 100 )); [ $filled -gt $width ] && filled=$width
bar=""; i=0
while [ $i -lt $width ]; do
  if [ $i -lt $filled ]; then
    h=$(( i * 100 / (width - 1) ))   # position along the bar: green → yellow → red
    if [ $h -le 50 ]; then c=$(mix "$YELLOW" "$GREEN" $((h * 2))); else c=$(mix "$RED" "$YELLOW" $(((h - 50) * 2))); fi
    bar="$bar$(fg "$c")━"
  else bar="$bar$(fg "$SURFACE2")━"; fi
  i=$((i+1))
done
l2="$(fg "$MUTED")$ICTX$R$bar$R $(fg "$cc")$B$pct%$R"
[ "${CTXMAX:-0}" -gt 0 ] 2>/dev/null && l2="$l2 $(fg "$MUTED")$(human "$TOK")/$(human "$CTXMAX")$R"
l2="$l2  $(fg "$SURFACE2")│$R  $(fg "$YELLOW")\$$(printf '%.2f' "${COST:-0}" 2>/dev/null || echo 0.00)$R"
l2="$l2  $(fg "$GREEN")+$ADDED$R $(fg "$RED")-$REMOVED$R"
mins=$(( ${DUR%.*} / 60000 )); if [ $mins -ge 60 ]; then el="$((mins/60))h$((mins%60))m"; else el="${mins}m"; fi
l2="$l2  $(fg "$MUTED")$ICLK$el$R"
lim=""
if [ -n "$H5" ]; then
  p5=$(printf '%.0f' "$H5" 2>/dev/null || echo 0); r5=$(until_ts "$H5R")
  lim="$(fg "$MUTED")5h$R $(fg "$(lvl "$p5")")$p5%$R${r5:+ $(fg "$MUTED")↻ $r5$R}"
fi
if [ -n "$D7" ] && [ "$WIDE" = 1 ]; then
  p7=$(printf '%.0f' "$D7" 2>/dev/null || echo 0)
  lim="$lim${lim:+  }$(fg "$MUTED")7d$R $(fg "$(lvl "$p7")")$p7%$R"
fi
[ -n "$EFFORT" ] && lim="$lim${lim:+  }$(fg "$MAGENTA")◆ $EFFORT$R"

if [ "$BUDDY" = 0 ]; then
  [ -n "$lim" ] && l2="$l2  $(fg "$SURFACE2")│$R  $lim"
  printf '%s\n%s' "$l1" "$l2"; exit 0
fi

# ── Clawd, Claude Code's mascot, stands on (or beside) the status line ──
# The status line redraws every second; each redraw picks a frame from the clock.
# Every row starts with $R: Claude Code trims leading spaces, which knocked his head out of line with his body.
O=$(fg '#d77757'); t=$NOW
EYES=" $O▐▛███▜▌$R "; BLINK=" $O▐█████▌$R "; ARMS="$O▝▜█████▛▘$R"
LOOKL=" $O▐▜██▛█▌$R "; LOOKR=" $O▐█▜██▛▌$R "             # eyes shift half a cell left / right
UP1="$O▐▟▛███▜▙▌$R"; UP2="$O ▐█████▌ $R"                 # arms raised
LUP1="$O▐▟▛███▜▌$R "; LUP2="$O ▐█████▛▘$R"; RUP1=" $O▐▛███▜▙▌$R"; RUP2="$O▝▜█████▌$R "   # one arm up: left / right
K="$(fg '#ff8fab')$(bg '#d77757')"                         # blush: a pink quarter-cell under each eye
BLUSH="$O▝▜$K▘$R$O███$K▝$R$O▛▘$R"; UPBLUSH="$O ▐$K▘$R$O███$K▝$R$O▌ $R"
PINK=$(fg '#ff8fab'); deco=""; dw=2; deco2=""             # deco ($dw cells) floats beside his head, deco2 beside his arms
shades() {   # $1: ▀ = over his eyes, ▄ = up on his forehead; $2: lens cell (2,3,5,6) catching a glint
  local s=" $O▐" c b
  for c in 2 3 4 5 6; do
    case $c in 2|5) b='#4a4f86' ;; 3|6) b='#262840' ;; *) b='#0e0e14' ;; esac   # tinted lens fading out · black bridge
    [ "$c" = "${2:-}" ] && b='#a3a9e6'
    s="$s$(fg '#d77757')$(bg "$b")$1"
  done
  c1="$s$R$O▌$R "
}
FEET="$O  ▘▘ ▝▝  $R"; STEP="$O  ▝▝ ▘▘  $R"; TUCK="$O   ▝▘▝▘  $R"
c1=$EYES; c2=$ARMS; c3=$FEET; lbl=""
TRACK=14; [ "$BUDPOS" = side ] && TRACK=6; x=0; mv=0     # he walks along a track: 14 cells on top, 6 beside
since=999; [ -n "$SID" ] && [ -f "$GCACHE/$SID" ] && since=$(( t - $(mtime "$GCACHE/$SID") ))
walk() {   # walk $1: ping-pong across the track, legs alternating
  local p=$(( $1 % (2 * TRACK) ))
  if [ $p -lt $TRACK ]; then x=$p; mv=1; else x=$(( 2 * TRACK - p )); mv=-1; fi
  [ $((p % 2)) = 1 ] && c3=$STEP
  if [ $mv = 1 ]; then c1=$LOOKR; else c1=$LOOKL; fi     # looks where he's going
}
hop() { c3=$TUCK; c1=$EYES; }                            # feet tucked: mid-jump
dance() { x=$(( TRACK / 2 + (t % 4 == 1) - (t % 4 == 3) )); c3=$STEP   # shuffle side to side, arms swapping
  if [ $((t % 2)) = 0 ]; then c1=$LUP1; c2=$LUP2; else c1=$RUP1; c2=$RUP2; c3=$FEET; fi; }
cool() {   # sunglasses on, cigarette in hand, smoke curling up
  local g=""; case $((t % 10)) in 3) g=2 ;; 4) g=3 ;; 5) g=5 ;; 6) g=6 ;; esac   # a glint sweeps across
  if [ $((t % 30)) = 0 ]; then shades ▄; else shades ▀ "$g"; fi   # first second: shades still on his forehead
  local ember='#ff6a3d'; [ $((t % 4)) = 0 ] && ember='#ffd166'   # glows on each drag
  deco2="$(fg '#e8e8e8')━$(fg "$ember")▪$R"
  set -- " ~   " "  ~  " "  °~ " " ˚  ~"; shift $((t % 4)); deco="$(fg "$MUTED")$1$R"; dw=5
}
jacks() { if [ $((t % 2)) = 0 ]; then c1=$UP1; c2=$UP2; c3=$TUCK; fi; }   # jumping jacks
wave() { [ $((t % 2)) = 0 ] && { c1=$RUP1; c2=$RUP2; }; [ $((t % 4)) = 0 ] && c2=$BLUSH; }
idle() {   # a different routine every 30s: stroll, dance, jumping jacks, wave, smoking in shades, or just looking around; naps after 5 quiet minutes
  if [ "$since" -ge 300 ] && [ "$since" != 999 ]; then
    c1=$BLINK; set -- "ᶻ" "z" "Z"; shift $((t % 3)); deco=" $(fg "$MUTED")$1$R"   # z… Z… floating up
    [ $((t % 4)) = 0 ] && c3=$TUCK                        # little snore-wiggle
    return
  fi
  case $((t % 11)) in 3) c1=$LOOKL ;; 4) c1=$LOOKR ;; 7) c1=$BLINK ;; esac
  [ $((t % 30)) -ge 20 ] && return                         # 10s rest between routines
  [ $((t / 30 % 2)) = 1 ] && { cool; return; }            # every other routine is a smoke break
  case $(( (t / 60 * 7 + ${#SID}) % 5 )) in                # *7 shuffles the order a little
    0) walk $((t % 30)) ;;
    1) dance ;;
    2) [ $((t % 6)) -lt 4 ] && jacks ;;
    3) wave ;;
    *) [ $((t % 13)) = 9 ] && { hop; c2=$BLUSH; } ;;
  esac
}
case "$CSTATE" in
  working) case $(( t / 20 % 3 )) in                      # switches gait every 20s
             0) walk "$t" ;;                               # march
             1) walk $((t * 2)); c3=$( [ $((t % 2)) = 0 ] && echo "$STEP" || echo "$FEET" ) ;;   # run: 2 cells a step
             2) walk "$t"; [ $((t % 2)) = 0 ] && c3=$TUCK ;;   # skip along
           esac
           [ $((t % 7)) = 0 ] && c1=$BLINK
           set -- ✻ ✶ ✷ ✸; shift $((t % 4)); lbl="$(fg "$ACCENT2")$1 working$R" ;;
  waiting) if [ $((t % 2)) = 0 ]; then c1=$UP1; c2=$UPBLUSH; else hop; c2=$BLUSH; fi   # blushing, hopping, waving at you
           lbl="$(fg "$YELLOW")$B◆ needs you$R" ;;
  done)    if [ "$since" -lt 8 ]; then                     # victory jumps
             if [ $((t % 2)) = 0 ]; then c1=$UP1; c2=$UPBLUSH; c3=$TUCK; else c1=$BLINK; c2=$BLUSH; fi   # jump, then a happy squint
             deco=" $PINK♥$R"
           else idle; fi
           lbl="$(fg "$GREEN")✓ done$R" ;;
  *)       idle ;;
esac
if [ "${H5%.*}" -ge 100 ] 2>/dev/null; then              # 5h limit used up: dead, greyed out, soul drifting off
  X="$(fg '#16161e')$(bg '#6c6f85')"; c1=" $O▐$X×$R$O███$X×$R$O▌$R "; c2=$ARMS; c3=$FEET; x=0; mv=0; deco2=""
  [ $((t % 7)) = 0 ] && c3=$STEP                          # the odd twitch
  GR=$(fg '#6c6f85'); c1=${c1//$O/$GR}; c2=${c2//$O/$GR}; c3=${c3//$O/$GR}
  set -- " ˚" "  °" "   ∘" "    ·"; shift $((t % 4)); deco="$(fg "$MUTED")$1$R"; dw=$(( 2 + t % 4 ))
  lbl="$(fg "$RED")$B✕ out of usage$R${r5:+ $(fg "$MUTED")↻ $r5$R}"
elif [ "$pct" -ge 90 ]; then
  lbl="$(fg "$RED")$B● context almost full$R"
  case "$CSTATE" in working|waiting) ;; *)                 # idle: plugged in, recharging
    c1=$BLINK; c2=$ARMS; c3=$TUCK; x=0; mv=0
    set -- ▁ ▂ ▃ ▄ ▅ ▆ ▇ █; shift $((t % 8)); deco2="$(fg "$MUTED")╾$(fg "$GREEN")$1$R"
    deco=" $(fg "$YELLOW")$( [ $((t % 2)) = 0 ] && echo ϟ || echo ' ')$R"; dw=2
    lbl="$(fg "$YELLOW")$Bϟ recharging$R $(fg "$MUTED")$pct%$R" ;;
  esac
fi
L=$(printf '%*s' "$x" ''); Rp=$(printf '%*s' $((TRACK - x)) ''); LF=$L; RF=$Rp   # pads keep the text beside him still
D="$(fg "$MUTED")∙$R"                                     # dust kicked up behind him
[ $mv = 1 ] && [ $x -gt 0 ] && LF="${L% }$D"
[ $mv = -1 ] && [ $x -lt $TRACK ] && RF="$D${Rp% }"
H=$Rp; [ -n "$deco" ] && [ $((TRACK - x)) -ge $dw ] && H="$deco${Rp:dw}"   # ♥ / z / smoke beside his head
A=$Rp; [ -n "$deco2" ] && [ $((TRACK - x)) -ge 2 ] && A="$deco2${Rp:2}"   # cigarette in his hand
if [ "$BUDPOS" = side ]; then
  l3="$lbl"; [ -n "$lim" ] && l3="$l3${l3:+  $(fg "$SURFACE2")│$R  }$lim"
  printf '%s  %s\n%s  %s\n%s  %s' "$R$L$c1$H" "$l1" "$R$L$c2$A" "$l2" "$R$LF$c3$RF" "$l3"
else   # top: Clawd walks on the status line, his mood beside him
  [ -n "$lim" ] && l2="$l2  $(fg "$SURFACE2")│$R  $lim"
  printf '%s\n%s\n%s\n%s\n%s' "$R $L$c1$H" "$R $L$c2$A  $lbl" "$R $LF$c3$RF" "$l1" "$l2"
fi
EOF
  chmod +x "$STATUSLINE"
}

write_claude_hook() { # Claude activity → tmux window badge (✻ working · ◆ needs you · ✓ done)
  mkdir -p "$CLAUDE_DIR"
  cat > "$CLAUDE_HOOK" <<'EOF'
#!/usr/bin/env bash
# glowup: mirror Claude Code's state onto its tmux window (read by glowup's tmux theme)
state=${1:-}; input=$(cat 2>/dev/null)
sid=$(printf '%s' "$input" | sed -n 's/.*"session_id" *: *"\([A-Za-z0-9_-]*\)".*/\1/p' | head -1)
dir="${XDG_CACHE_HOME:-$HOME/.cache}/glowup/claude"
if [ -n "$sid" ]; then   # read by the status line so Clawd can react
  mkdir -p "$dir"
  if [ "$state" = clear ]; then rm -f "$dir/$sid"; else printf '%s' "$state" > "$dir/$sid"; fi
  find "$dir" -type f -mtime +2 -delete 2>/dev/null
fi
[ -n "${TMUX:-}" ] && [ -n "${TMUX_PANE:-}" ] && command -v tmux >/dev/null 2>&1 || exit 0
if [ "$state" = clear ]; then tmux set-option -wqu -t "$TMUX_PANE" @claude 2>/dev/null
else tmux set-option -wq -t "$TMUX_PANE" @claude "$state" 2>/dev/null; fi
tmux refresh-client -S 2>/dev/null
exit 0
EOF
  chmod +x "$CLAUDE_HOOK"
}

claude_settings() { # claude_settings apply|remove
  mkdir -p "$CLAUDE_DIR"
  [ "$1" = remove ] && [ ! -f "$CLAUDE_SETTINGS" ] && return 0
  has python3 || { warn "need python3 to edit $CLAUDE_SETTINGS — add manually:"
    printf '    "theme": "custom:glowup-%s",\n    "statusLine": {"type": "command", "command": "%s", "refreshInterval": 30}\n' "$THEME" "$STATUSLINE"; return 1; }
  backup "$CLAUDE_SETTINGS"
  [ -f "$CLAUDE_SETTINGS" ] || echo '{}' > "$CLAUDE_SETTINGS"
  python3 - "$1" "$CLAUDE_SETTINGS" "custom:glowup-$THEME" "$STATUSLINE" "$CLAUDE_HOOK" <<'PY' || return 1
import json, os, sys, tempfile
mode, path, theme, cmd, hook = sys.argv[1:6]
HOOK_EVENTS = {"UserPromptSubmit": "working", "PostToolUse": "working", "Notification": "waiting",
               "Stop": "done", "SessionEnd": "clear"}
def strip_glowup_hooks(d):
    hooks = d.get("hooks")
    if not isinstance(hooks, dict): return
    for ev in list(hooks):
        groups = []
        for g in hooks[ev] if isinstance(hooks[ev], list) else []:
            hs = [h for h in g.get("hooks", []) if "glowup-hook" not in str(h.get("command", ""))]
            if hs: g["hooks"] = hs; groups.append(g)
        if groups: hooks[ev] = groups
        else: hooks.pop(ev)
    if not hooks: d.pop("hooks")
verbs = ["Glowing up", "Vibing", "Synthwaving", "Caffeinating", "Pixel-pushing", "Moonwalking",
         "Conjuring", "Riffing", "Spelunking", "Neon-ing", "Tmuxing", "Starshipping", "Grokking",
         "Shimmering", "Rice-ing", "Defragmenting vibes", "Compiling sparkles", "Polishing pixels"]
old_verbs = verbs[:10]
tips = {"label": "glowup", "tips": [
    {"id": "glowup-tmux-a", "text": "tmux: prefix a opens Claude in a side pane, prefix A in a new window"},
    {"id": "glowup-theme", "text": "Switch every theme at once: glowup theme (or prefix T inside tmux)"},
    {"id": "glowup-t", "text": "Type t in any folder to jump into a tmux session named after it"},
    {"id": "glowup-cc", "text": "Shell shortcuts: cc = claude, ccc = continue, ccr = resume"},
    {"id": "glowup-lg", "text": "tmux: prefix g pops up lazygit, prefix b pops up btop"},
    {"id": "glowup-badges", "text": "tmux tabs show Claude's state: ✻ working · ◆ needs you · ✓ done"},
    {"id": "glowup-doctor", "text": "Something off? glowup doctor checks tools, fonts and config"}]}
try:
    with open(path) as f: txt = f.read().strip()
    d = json.loads(txt) if txt else {}
except json.JSONDecodeError as e:
    sys.stderr.write(f"settings.json is not valid JSON ({e}); leaving it alone\n"); sys.exit(1)
ours_verbs = lambda v: isinstance(v, dict) and v.get("verbs") in (verbs, old_verbs)
ours_tips = lambda v: isinstance(v, dict) and v.get("label") == "glowup"
if mode == "apply":
    # respect an animated plugin theme picked in /theme (hacker-terminal / theme-pack)
    if not str(d.get("theme", "")).startswith(("custom:theme-pack:", "custom:hacker-terminal:")):
        d["theme"] = theme
    d["statusLine"] = {"type": "command", "command": cmd, "padding": 0, "refreshInterval": 1, "hideVimModeIndicator": True}
    if "spinnerVerbs" not in d or ours_verbs(d["spinnerVerbs"]):
        d["spinnerVerbs"] = {"mode": "append", "verbs": verbs}
    if "spinnerTipsOverride" not in d or ours_tips(d["spinnerTipsOverride"]):
        d["spinnerTipsOverride"] = tips
    strip_glowup_hooks(d)
    hooks = d.setdefault("hooks", {})
    for ev, state in HOOK_EVENTS.items():
        hooks.setdefault(ev, []).append({"hooks": [{"type": "command", "command": f"{hook} {state}", "timeout": 5}]})
else:
    if str(d.get("theme", "")).startswith("custom:glowup-"): d.pop("theme")
    if "statusline-glowup" in str(d.get("statusLine", {}).get("command", "")): d.pop("statusLine")
    if ours_verbs(d.get("spinnerVerbs")): d.pop("spinnerVerbs")
    if ours_tips(d.get("spinnerTipsOverride")): d.pop("spinnerTipsOverride")
    strip_glowup_hooks(d)
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".")
with os.fdopen(fd, "w") as f:
    json.dump(d, f, indent=2, ensure_ascii=False); f.write("\n")
os.chmod(tmp, os.stat(path).st_mode & 0o777); os.replace(tmp, path)
PY
}

# Animated Claude Code themes (third-party, MIT): https://github.com/CodySpooner/ClaudeCodeThemes
#   hacker-terminal → Hacker (matrix rain + boot banner)
#   theme-pack      → Sakura, Voltage, Royal, Crunch, Xody (animations, banners)
# They only use Claude Code's plugin UI API: no network, files or shell. Pick them in /theme.
CLAUDE_THEME_MARKET="CodySpooner/ClaudeCodeThemes"
CLAUDE_THEME_PLUGINS="hacker-terminal theme-pack"
install_claude_plugins() {
  has claude || { warn "claude not found — skipping animated Claude themes"; return 0; }
  local installed p; installed=$(claude plugin list --json 2>/dev/null)
  for p in $CLAUDE_THEME_PLUGINS; do
    if printf '%s' "$installed" | grep -q "\"$p@"; then ok "claude plugin $p ${CD}(already installed)${C0}"; continue; fi
    if claude plugin install "$p" --marketplace "$CLAUDE_THEME_MARKET" -y >/dev/null 2>&1; then ok "claude plugin $p"
    else warn "claude plugin $p failed — try: claude plugin install $p --marketplace $CLAUDE_THEME_MARKET"; fi
  done
  # installed ≠ active: their matrix rain / boot banners draw whatever /theme says,
  # so keep them off until one of their themes is picked (glowup claude hacker …)
  claude_theme_plugins_for ""
}

# claude_theme_plugins_for <plugin|""> — enable only that animated-theme plugin, disable the rest
claude_theme_plugins_for() {
  has claude || return 0
  local want="${1:-}" p
  for p in $CLAUDE_THEME_PLUGINS; do
    if [ "$p" = "$want" ]; then claude plugin enable "$p@claude-code-themes" >/dev/null 2>&1 || true
    else claude plugin disable "$p@claude-code-themes" >/dev/null 2>&1 || true; fi
  done
}

# glowup claude [name] — set only Claude Code's theme (picker when no name)
cmd_claude_theme() {
  local t="${1:-}" id list x
  list=$(for x in $THEMES; do echo "glowup-$x"; done
         printf '%s\n' hacker sakura voltage royal crunch xody dark light dark-daltonized light-daltonized dark-ansi light-ansi)
  if [ -z "$t" ]; then
    if has fzf && tty_ok; then t=$(printf '%s\n' "$list" | fzf --height=60% --layout=reverse --border=rounded --prompt='claude theme ❯ ' --header='glowup-* palettes · animated plugin themes · built-ins')
    else printf '%s\n' "$list"; return 0; fi
  fi
  [ -z "$t" ] && return 0
  case "$t" in
    custom:*) id=$t ;;
    glowup-*) id="custom:$t" ;;
    hacker) id="custom:hacker-terminal:hacker" ;;
    sakura|voltage|royal|crunch|xody) id="custom:theme-pack:$t" ;;
    dark|light|dark-daltonized|light-daltonized|dark-ansi|light-ansi|auto) id=$t ;;
    *) if load_theme "$t" 2>/dev/null; then id="custom:glowup-$t"; else err "unknown Claude theme: $t (run: glowup claude to see the list)"; return 1; fi ;;
  esac
  has python3 || { err "python3 needed"; return 1; }
  backup "$CLAUDE_SETTINGS"
  python3 - "$CLAUDE_SETTINGS" "$id" <<'PY' || return 1
import json, os, sys, tempfile
path, theme = sys.argv[1:3]
try: d = json.load(open(path))
except FileNotFoundError: d = {}
d["theme"] = theme
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".")
with os.fdopen(fd, "w") as f: json.dump(d, f, indent=2, ensure_ascii=False); f.write("\n")
if os.path.exists(path): os.chmod(tmp, os.stat(path).st_mode & 0o777)
os.replace(tmp, path)
PY
  case "$id" in
    custom:hacker-terminal:*) claude_theme_plugins_for hacker-terminal ;;
    custom:theme-pack:*)      claude_theme_plugins_for theme-pack ;;
    *)                        claude_theme_plugins_for "" ;;
  esac
  ok "Claude Code theme → $id ${CD}(open sessions may need a restart)${C0}"
}

write_claude() {
  write_claude_themes
  write_statusline
  write_claude_hook
  if claude_settings apply; then ok "claude → theme custom:glowup-$THEME · status line v3 · tmux activity badges · tips"
  else warn "claude themes written, but settings.json was not updated"; fi
  local cur; cur=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("theme",""))' "$CLAUDE_SETTINGS" 2>/dev/null)
  case "$cur" in
    custom:hacker-terminal:*) claude_theme_plugins_for hacker-terminal ;;
    custom:theme-pack:*)      claude_theme_plugins_for theme-pack ;;
    *)                        claude_theme_plugins_for "" ;;
  esac
}

# ═════════════════════════════════════════════════════════════════════════
# ── orchestration ────────────────────────────────────────────────────────
# ═════════════════════════════════════════════════════════════════════════
apply_all() {
  load_theme "$THEME" || { err "unknown theme '$THEME' — try: glowup list"; exit 1; }
  set_glyphs
  save_state
  [ "$DO_TMUX" = 1 ] && write_tmux
  [ "$DO_BASH" = 1 ] && write_bash
  [ "$DO_FISH" = 1 ] && write_fish
  { [ "$DO_BASH" = 1 ] || [ "$DO_FISH" = 1 ]; } && write_starship
  [ "$DO_GIT" = 1 ] && write_git
  if [ "$DO_APPS" = 1 ]; then write_lazygit; write_btop; fi
  [ "$DO_WT" = 1 ] && write_wt apply
  [ "$DO_CLAUDE" = 1 ] && write_claude
  save_state
  [ "$DO_TMUX" = 1 ] && reload_tmux
  return 0
}

install_self() {
  mkdir -p "$BIN"
  if [ "$SELF" != "$BIN/glowup" ]; then cp "$SELF" "$BIN/glowup" && chmod +x "$BIN/glowup"; fi
  ok "glowup command → $BIN/glowup"
  case ":$PATH:" in *":$BIN:"*) ;; *) warn "$BIN is not on your PATH yet (the bash/fish config adds it)" ;; esac
}

cmd_install() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --theme|-t) THEME="${2:-}"; shift ;;
      --theme=*) THEME="${1#*=}" ;;
      --tools=*) TOOL_GROUPS=$(printf '%s' "${1#*=}" | tr ',' ' ') ;;
      --minimal) TOOL_GROUPS="core" ;;
      --plain) ICONS=plain ;;
      --nerd) ICONS=nerd ;;
      --no-deps|--no-tools) DO_DEPS=0 ;;
      --no-tmux) DO_TMUX=0 ;;
      --no-fish) DO_FISH=0 ;;
      --no-bash) DO_BASH=0 ;;
      --no-claude) DO_CLAUDE=0 ;;
      --no-git) DO_GIT=0 ;;
      --no-apps) DO_APPS=0 ;;
      --no-wt) DO_WT=0 ;;
      --no-plugins) DO_PLUGINS=0 ;;
      -y|--yes) ASSUME_YES=1 ;;
      *) err "unknown option: $1"; usage; exit 1 ;;
    esac
    shift
  done
  banner
  if [ -z "$THEME" ]; then
    if [ "$ASSUME_YES" = 1 ] || ! tty_ok; then THEME=$DEFAULT_THEME
    else say "Pick your theme"; THEME=$(pick_theme); [ -z "$THEME" ] && THEME=$DEFAULT_THEME; fi
  fi
  load_theme "$THEME" || { err "unknown theme '$THEME' — try: glowup list"; exit 1; }
  say "Theme: ${CB}$LABEL${C0}   icons: $ICONS   tools: $TOOL_GROUPS"
  if [ "$DO_DEPS" = 1 ]; then say "Checking toolchain"; install_tools; fi
  say "Writing config (backups → $BK)"
  install_self
  apply_all
  if [ "$DO_CLAUDE" = 1 ] && [ "$DO_PLUGINS" = 1 ]; then say "Animated Claude Code themes"; install_claude_plugins; fi

  if [ "$DO_FISH" = 1 ] && has fish; then
    local fishp; fishp=$(command -v fish)
    case "${SHELL:-}" in *fish) ;; *)
      if confirm_no "Make fish your default shell? (bash is fully themed too)"; then
        grep -qx "$fishp" /etc/shells 2>/dev/null || echo "$fishp" | $SUDO tee -a /etc/shells >/dev/null
        chsh -s "$fishp" && ok "default shell → fish (log out and back in)" || warn "chsh failed; run: chsh -s $fishp"
      fi ;;
    esac
  fi
  summary
}

cmd_theme() {
  local t="${1:-}"
  [ -f "$STATE" ] || { warn "glowup isn't installed yet — running install"; cmd_install ${t:+--theme "$t"}; return; }
  if [ "$t" = random ]; then
    set -- $THEMES; local n=$(( $(od -An -N2 -tu2 /dev/urandom | tr -d ' ') % $# + 1 )); eval "t=\${$n}"
  fi
  [ -z "$t" ] && t=$(pick_theme)
  [ -z "$t" ] && { warn "no theme chosen"; return 0; }
  THEME=$t
  apply_all
  say "Switched to ${CB}$LABEL${C0}. Open a new shell (or run ${CB}exec \$SHELL${C0}) to pick it up."
}

doctor() {
  banner
  say "Core tools"
  local p
  for p in claude tmux bash fish starship nvim git delta jq fzf rg fd eza bat zoxide lazygit btop python3; do
    if has "$p"; then ok "$p ${CD}$("$p" --version 2>/dev/null | head -1 | cut -c1-60)${C0}"; else warn "$p not found"; fi
  done
  tools_check
  say "Config"
  if [ -f "$STATE" ]; then ok "theme: $THEME  icons: $ICONS"; else warn "not installed (run: glowup install)"; fi
  [ -f "$CLAUDE_SETTINGS" ] && grep -q glowup "$CLAUDE_SETTINGS" && ok "claude settings use glowup" || warn "claude settings not using glowup"
  [ -n "$TMUX_CONF" ] && grep -q '>>> glowup' "$TMUX_CONF" 2>/dev/null && ok "tmux sources glowup" || warn "tmux not configured"
  grep -q '>>> glowup' "$BASHRC" 2>/dev/null && ok "bash sources glowup" || warn "bash not configured"
  [ -f "$FISH_DIR/conf.d/glowup.fish" ] && ok "fish conf.d/glowup.fish present" || warn "fish not configured"
  git config --global --get-all include.path 2>/dev/null | grep -qxF "$GLOWUP_GITCONFIG" && ok "git includes glowup (delta themed)" || warn "git not configured"
  if is_wsl; then
    local f; f=$(wt_settings_path) && grep -q '"glowup"' "$f" && ok "Windows Terminal uses glowup scheme" || warn "Windows Terminal not configured"
  else
    case "${COLORTERM:-}" in truecolor|24bit) ok "terminal reports truecolor" ;; *) warn "COLORTERM isn't truecolor — colours may look off" ;; esac
  fi
  say "Glyph test (should show icons, not boxes): $(printf '\356\202\266\356\202\264 \356\202\240 \357\204\225 \357\200\227 \357\214\212')"
}

uninstall() {
  banner
  confirm "Remove glowup's config from tmux, bash, fish, starship, git, lazygit, btop, Windows Terminal and Claude Code?" || exit 0
  if [ -n "$TMUX_CONF" ]; then
    backup "$TMUX_CONF"; strip_block "$TMUX_CONF"; ok "tmux block removed"
    [ -e "$BK/original/$(bk_name "$TMUX_CONF").absent" ] && [ ! -s "$TMUX_CONF" ] && rm -f "$TMUX_CONF"
  fi
  [ -f "$BASHRC" ] && { backup "$BASHRC"; strip_block "$BASHRC"; ok "bash block removed"; }
  rm -f "$FISH_DIR/conf.d/glowup.fish" && ok "fish config removed"
  local sname; sname=$(bk_name "$STARSHIP_TOML")
  if [ -f "$BK/original/$sname" ]; then cp -p "$BK/original/$sname" "$STARSHIP_TOML"; ok "starship.toml restored"
  elif [ -e "$BK/original/$sname.absent" ]; then rm -f "$STARSHIP_TOML"; ok "starship.toml removed"; fi
  if has git && git config --global --get-all include.path 2>/dev/null | grep -qxF "$GLOWUP_GITCONFIG"; then
    backup "$HOME/.gitconfig"
    git config --global --fixed-value --unset-all include.path "$GLOWUP_GITCONFIG" 2>/dev/null \
      || git config --global --unset-all include.path "^$(printf '%s' "$GLOWUP_GITCONFIG" | sed 's/[.[\*^$/]/\\&/g')\$"
    ok "git include removed"
  fi
  managed_or_absent "$LAZYGIT_CFG" && rm -f "$LAZYGIT_CFG"
  rm -f "$BTOP_DIR/themes/glowup.theme"
  [ -f "$BTOP_DIR/btop.conf" ] && sed -i.glowup.bak 's|^color_theme = "glowup"|color_theme = "Default"|' "$BTOP_DIR/btop.conf" && rm -f "$BTOP_DIR/btop.conf.glowup.bak"
  load_theme "${THEME:-$DEFAULT_THEME}" >/dev/null 2>&1 || load_theme "$DEFAULT_THEME"
  [ "$DO_WT" = 1 ] && is_wsl && { f=$(wt_settings_path) && grep -q '"glowup"' "$f"; } && write_wt remove
  claude_settings remove && ok "claude settings cleaned"
  rm -f "$CLAUDE_DIR"/themes/glowup-*.json "$STATUSLINE" "$CLAUDE_HOOK"
  rm -f "$GDIR"/tmux.conf "$GDIR"/tmux-theme.conf "$GDIR"/fish-theme.fish "$GDIR"/bash-theme.bash "$GDIR"/glowup.bash \
        "$GLOWUP_GITCONFIG" "$GDIR"/palette.env "$STATE" "$BIN/glowup"
  ok "done — backups kept in $BK (installed tools were left in place)"
  has claude && say "Animated themes stay installed; remove with: claude plugin uninstall hacker-terminal theme-pack"
}

summary() {
  cat <<EOF

${CP}${CB}  ✦ all set!${C0}

  ${CB}Claude Code${C0}  restart it · /theme lists every glowup-* theme + animated Hacker,
                 Sakura, Voltage, Royal, Crunch, Xody · status line v3
                 tmux tabs show Claude's state: ✻ working  ◆ needs you  ✓ done
  ${CB}tmux${C0}         prefix is ${CB}Ctrl-a${C0} (Ctrl-b still works)
                 a  Claude in a side pane      A  Claude in a new window
                 |  -  split                   h j k l  move · Alt+arrows too
                 g  lazygit popup              b  btop popup
                 T  theme picker popup         P  scratch shell popup     r  reload
  ${CB}bash/fish${C0}    t (tmux session for this folder) · cc/ccc/ccr (claude) · th (theme)
                 ls/ll/lt → eza · cat → bat · vim → nvim · lg → lazygit · z → zoxide
  ${CB}tools${C0}        glowup tools --check     ${CD}# what's missing vs. your reference setup${C0}
  ${CB}switch${C0}       glowup theme            ${CD}# picker${C0}
                 glowup theme dracula    glowup theme random

  ${CD}Icons need a Nerd Font in your terminal: run 'glowup font' or re-run with --plain.${C0}
EOF
}

usage() {
  cat <<EOF
glowup $VERSION — rebuild & theme your terminal: tools, shells, tmux, Claude Code

usage:
  glowup                         pick a theme (installs on first run)
  glowup install [options]       --theme NAME   --tools=core,cli,dev,cloud,net,gui
                                 --minimal (core tools only)   --plain   -y
                                 --no-tools --no-tmux --no-bash --no-fish
                                 --no-claude --no-git --no-apps --no-wt --no-plugins
  glowup tools [GROUP…]          install the toolchain (default: all groups)
  glowup tools --check | --list  show what's missing / what each group holds
  glowup theme [NAME|random]     switch theme everywhere
  glowup list                    list themes
  glowup preview NAME            preview a theme
  glowup font                    install JetBrainsMono Nerd Font
  glowup claude [NAME]           set only Claude Code's theme (picker if none):
                                 glowup-<palette>, hacker, sakura, voltage, royal,
                                 crunch, xody, dark, light …
  glowup plugins                 install the animated Claude themes (hacker, sakura,
                                 voltage, royal, crunch, xody) — pick them in /theme
  glowup buddy [top|side|off|on] Clawd on top of / beside the Claude Code status line
  glowup doctor                  check your setup
  glowup uninstall [-y]          remove glowup's changes (keeps installed tools)

themes: $THEMES
tool groups: $TOOL_GROUPS_ALL
EOF
}

case "${1:-}" in
  install) shift; cmd_install "$@" ;;
  tools) shift; cmd_tools "$@" ;;
  theme) shift; cmd_theme "${1:-}" ;;
  pick) cmd_theme "" ;;
  list) list_themes ;;
  preview) preview "${2:-$DEFAULT_THEME}" ;;
  font) install_font ;;
  doctor) doctor ;;
  uninstall) case "${2:-}" in -y|--yes) ASSUME_YES=1 ;; esac; uninstall ;;
  -h|--help|help) usage ;;
  -v|--version) echo "glowup $VERSION" ;;
  plugins) install_claude_plugins ;;
  claude) cmd_claude_theme "${2:-}" ;;
  buddy) case "${2:-}" in
           off) mkdir -p "$GDIR"; : > "$GDIR/buddy-off"; ok "Clawd is off (glowup buddy on to bring him back)" ;;
           on|"") rm -f "$GDIR/buddy-off"; ok "Clawd is back" ;;
           top|side) mkdir -p "$GDIR"; rm -f "$GDIR/buddy-off"; printf '%s' "$2" > "$GDIR/buddy-pos"
                     ok "Clawd sits $( [ "$2" = top ] && echo on top of || echo beside ) your status line" ;;
           *) usage; exit 1 ;;
         esac ;;
  "") if [ -f "$STATE" ]; then cmd_theme ""; else cmd_install; fi ;;
  *) usage; exit 1 ;;
esac
