# Claude Code Status Line — Context & Quota Tracker

A drop-in status line for [Claude Code](https://code.claude.com) that shows, always visible at the bottom of your terminal:

- **Model** and **reasoning effort** in use (when supported)
- **Current folder** and **git branch** (with staged `+`/modified `~` counts)
- **Context window usage** as a color-coded progress bar, with the current token count
- **Rate-limit quota** used (5-hour / 7-day windows)
- **Session duration**

Example output:

```
◆ Sonnet high › domestic-budget › ⎇ feature/start-project +2 ~5
ctx ━━━━━━━━━━━━━━ 62% 124.0k · 5h 24%  7d 41% · ◷ 12m 08s
```

Colors shift as usage climbs: **green** under 70%, **amber** 70–89%, **coral** 90%+ — for the context bar and for each quota window on its own.

## Requirements

- Claude Code (any recent version with `statusLine` support)
- A terminal with 24-bit truecolor support (iTerm2, Ghostty, WezTerm, Kitty, Windows Terminal, recent macOS Terminal.app)
- [`jq`](https://jqlang.org/) installed
  - macOS: `brew install jq`
  - Linux (Debian/Ubuntu): `sudo apt install jq`
- On Windows, this script runs via Git Bash. If you don't have Git Bash, see the [PowerShell alternative](https://code.claude.com/docs/en/statusline#windows-configuration) in Anthropic's docs.

## Automatic install (recommended)

Run:

```bash
git clone git@github.com:joaovictorlongo/claude-code-status-line.git
cd claude-code-status-line
chmod +x install-statusline.sh
./install-statusline.sh
```

The installer will:

- Check whether `jq` is available and, if necessary, try to install it with Homebrew, `apt`, `dnf`, or `pacman`.
- Create `~/.claude/statusline.sh` and make it executable.
- Add or update the `statusLine` entry in `~/.claude/settings.json` without removing your other settings.
- Back up an existing status-line script or settings file using a timestamped `.bak` file before replacing it.

The script may ask for your password through `sudo` when installing `jq` on Linux. If it cannot detect a supported package manager, install [`jq`](https://jqlang.org/download/) manually and run the installer again.

Once it finishes, open or restart Claude Code. If the status line does not appear, make sure you have accepted the workspace trust prompt for the folder.

> **Windows:** run the installer from Git Bash. Without Git Bash, use the [PowerShell alternative](https://code.claude.com/docs/en/statusline#windows-configuration) from Anthropic's documentation.

## Update

If you cloned the repository with Git, enter the project directory, download the latest changes, and run the installer again:

```bash
cd claude-code-status-line
git pull
./install-statusline.sh
```

If you downloaded the files manually, download the latest `install-statusline.sh`, replace your local copy, and run:

```bash
chmod +x install-statusline.sh
./install-statusline.sh
```

Running the installer again updates `~/.claude/statusline.sh` and preserves your other Claude Code settings. Before replacing existing files, it creates timestamped backups such as `statusline.sh.bak.YYYYMMDDHHMMSS` and `settings.json.bak.YYYYMMDDHHMMSS` inside `~/.claude`.

Open or restart Claude Code after updating to load the latest status line.

## Manual install

1. Save the script below as `~/.claude/statusline.sh` (`~` is your home directory).
2. Make it executable:
   ```bash
   chmod +x ~/.claude/statusline.sh
   ```
3. Add this to `~/.claude/settings.json` (create the file if it doesn't exist):
   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "~/.claude/statusline.sh"
     }
   }
   ```
4. Restart Claude Code, or just send your next message — the status line appears automatically.

That's it. No restart of your shell needed, and it doesn't consume any API tokens.

## The script

```bash
#!/bin/bash
# Claude Code custom status line
#   line 1: model · effort › folder › git branch + staged/modified
#   line 2: context bar + tokens · 5h/7d quota · session duration
#
# Note: rate_limits (5h/7d quota) is only sent for Claude.ai Pro/Max
# subscribers, and only after the first API response in the session.
# On API/console billing this field is absent, so the quota segment
# shows "quota —" instead.
#
# Colors use 24-bit truecolor escapes (iTerm2, Ghostty, WezTerm, Kitty,
# Windows Terminal, recent macOS Terminal.app).

input=$(cat)

# One jq call. Fields are joined with \x1f (not tab) so empty values
# keep their position when read back.
IFS=$'\x1f' read -r MODEL EFFORT DIR DURATION_MS PCT TOKENS FIVE_H WEEK < <(
  echo "$input" | jq -r '[
    (.model.display_name // "Claude"),
    (.effort.level // ""),
    (.workspace.current_dir // ""),
    (.cost.total_duration_ms // 0 | floor),
    (.context_window.used_percentage // 0 | floor),
    (.context_window.total_input_tokens //
      ((.context_window.current_usage.input_tokens // 0) +
       (.context_window.current_usage.cache_creation_input_tokens // 0) +
       (.context_window.current_usage.cache_read_input_tokens // 0))),
    (.rate_limits.five_hour.used_percentage // "" | if . == "" then "" else floor end),
    (.rate_limits.seven_day.used_percentage // "" | if . == "" then "" else floor end)
  ] | map(tostring) | join("\u001f")'
)

# Palette (truecolor)
rgb() { printf '\033[38;2;%d;%d;%dm' "$1" "$2" "$3"; }
R=$'\033[0m'; B=$'\033[1m'
ACCENT=$(rgb 180 167 245)   # lavender
TEXT=$(rgb 220 223 228)
MUTED=$(rgb 110 118 129)
TRACK=$(rgb 59 64 72)
BRANCH_C=$(rgb 115 201 196) # teal
OK=$(rgb 126 231 135)
WARN=$(rgb 242 204 96)
CRIT=$(rgb 255 123 114)

SEP=" ${MUTED}·${R} "
ARROW=" ${MUTED}›${R} "

# Green under 70%, amber 70–89%, coral 90%+
level_color() {
  if   [ "$1" -ge 90 ]; then printf '%s' "$CRIT"
  elif [ "$1" -ge 70 ]; then printf '%s' "$WARN"
  else                       printf '%s' "$OK"
  fi
}

repeat() { local s; printf -v s "%${2}s" ""; printf '%s' "${s// /$1}"; }

# Compact token count: 46600 -> 46.6k
TOKENS_DISPLAY=$(awk -v t="$TOKENS" 'BEGIN {
  if (t >= 1000000) printf "%.1fM", t / 1000000
  else if (t >= 1000) printf "%.1fk", t / 1000
  else printf "%d", t
}')

# Context bar
WIDTH=14
[ "$PCT" -gt 100 ] && PCT=100
FILLED=$(( (PCT * WIDTH + 50) / 100 ))
CTX_C=$(level_color "$PCT")
BAR="${CTX_C}$(repeat '━' "$FILLED")${TRACK}$(repeat '━' $((WIDTH - FILLED)))${R}"
CTX="${MUTED}ctx${R} ${BAR} ${CTX_C}${B}${PCT}%${R} ${MUTED}${TOKENS_DISPLAY}${R}"

# Quota, each window colored by its own usage
quota_item() { # label value
  [ -z "$2" ] && return
  printf '%s%s%s %s%s%%%s' "$MUTED" "$1" "$R" "$(level_color "$2")" "$2" "$R"
}
QUOTA="$(quota_item 5h "$FIVE_H")"
W="$(quota_item 7d "$WEEK")"
[ -n "$W" ] && QUOTA="${QUOTA:+$QUOTA  }$W"
[ -z "$QUOTA" ] && QUOTA="${MUTED}quota —${R}"

# Duration as Xm YYs, or Xh YYm after one hour
S=$((DURATION_MS / 1000))
if [ "$S" -ge 3600 ]; then
  DUR=$(printf '%dh %02dm' $((S / 3600)) $((S % 3600 / 60)))
else
  DUR=$(printf '%dm %02ds' $((S / 60)) $((S % 60)))
fi
DUR="${MUTED}◷${R} ${TEXT}${DUR}${R}"

# Git branch + dirty state (skips cleanly if not a git repo)
GIT=""
if git rev-parse --git-dir >/dev/null 2>&1; then
  BR=$(git branch --show-current 2>/dev/null)
  [ -z "$BR" ] && BR=$(git rev-parse --short HEAD 2>/dev/null)
  STAGED=$(git diff --cached --numstat 2>/dev/null | wc -l | tr -d ' ')
  MODIFIED=$(git diff --numstat 2>/dev/null | wc -l | tr -d ' ')
  STATE=""
  [ "$STAGED"   -gt 0 ] && STATE+=" ${OK}+${STAGED}${R}"
  [ "$MODIFIED" -gt 0 ] && STATE+=" ${WARN}~${MODIFIED}${R}"
  GIT="${ARROW}${BRANCH_C}⎇ ${BR}${R}${STATE}"
fi

# Model, plus effort when the model supports it
MODEL_DISPLAY="${ACCENT}${B}◆ ${MODEL}${R}"
[ -n "$EFFORT" ] && MODEL_DISPLAY+=" ${MUTED}${EFFORT}${R}"

printf '%s\n' "${MODEL_DISPLAY}${ARROW}${TEXT}${DIR##*/}${R}${GIT}"
printf '%s\n' "${CTX}${SEP}${QUOTA}${SEP}${DUR}"
```

## Notes

- **Quota (`5h`/`7d`) only shows for Claude.ai Pro/Max subscriptions.** On API or console billing, that field isn't sent, and the script prints `quota —` instead of breaking.
- **Effort only appears for models that support it.** The status line follows live changes made with `/effort` during the session.
- The script runs locally on your machine and doesn't cost API tokens.
- It updates automatically whenever a new message arrives, after `/compact`, or when the permission mode changes.
- To customize further, ask Claude Code directly: `/statusline show <what you want>` will generate/adjust a script for you interactively.
- Full field reference: [Claude Code — Customize your status line](https://code.claude.com/docs/en/statusline)
