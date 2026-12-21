#!/bin/bash
# Instalador automático do status line do Claude Code
# (context usage + quota 5h/7d + git branch + duração da sessão)
#
# O que este script faz:
#   1. Verifica/instala o jq (necessário para o statusline.sh)
#   2. Cria ~/.claude/statusline.sh (faz backup se já existir)
#   3. Torna o script executável
#   4. Adiciona/atualiza a chave "statusLine" em ~/.claude/settings.json
#      sem apagar outras configurações que já existam ali
#
# Uso:
#   chmod +x install-statusline.sh
#   ./install-statusline.sh

set -e

CLAUDE_DIR="$HOME/.claude"
STATUSLINE_PATH="$CLAUDE_DIR/statusline.sh"
SETTINGS_PATH="$CLAUDE_DIR/settings.json"
TIMESTAMP=$(date +%Y%m%d%H%M%S)

echo "==> Configurando status line do Claude Code..."

# ---------------------------------------------------------------
# 1. Verificar / instalar jq
# ---------------------------------------------------------------
if command -v jq > /dev/null 2>&1; then
  echo "✓ jq já está instalado."
else
  echo "! jq não encontrado. Tentando instalar automaticamente..."
  if command -v brew > /dev/null 2>&1; then
    brew install jq
  elif command -v apt-get > /dev/null 2>&1; then
    sudo apt-get update && sudo apt-get install -y jq
  elif command -v dnf > /dev/null 2>&1; then
    sudo dnf install -y jq
  elif command -v pacman > /dev/null 2>&1; then
    sudo pacman -S --noconfirm jq
  else
    echo "✗ Não foi possível detectar um gerenciador de pacotes conhecido (brew/apt/dnf/pacman)."
    echo "  Instale o jq manualmente (https://jqlang.org/download/) e rode este script de novo."
    exit 1
  fi
fi

if ! command -v jq > /dev/null 2>&1; then
  echo "✗ A instalação do jq falhou. Instale manualmente e rode este script de novo."
  exit 1
fi

# ---------------------------------------------------------------
# 2. Criar ~/.claude e escrever o statusline.sh (com backup se existir)
# ---------------------------------------------------------------
mkdir -p "$CLAUDE_DIR"

if [ -f "$STATUSLINE_PATH" ]; then
  cp "$STATUSLINE_PATH" "$STATUSLINE_PATH.bak.$TIMESTAMP"
  echo "✓ Script existente salvo como backup: statusline.sh.bak.$TIMESTAMP"
fi

cat > "$STATUSLINE_PATH" << 'STATUSLINE_EOF'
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
STATUSLINE_EOF

chmod +x "$STATUSLINE_PATH"
echo "✓ Script criado em: $STATUSLINE_PATH"

# ---------------------------------------------------------------
# 3. Atualizar settings.json sem apagar o que já existe
# ---------------------------------------------------------------
if [ -f "$SETTINGS_PATH" ]; then
  cp "$SETTINGS_PATH" "$SETTINGS_PATH.bak.$TIMESTAMP"
  echo "✓ settings.json existente salvo como backup: settings.json.bak.$TIMESTAMP"

  if ! jq empty "$SETTINGS_PATH" > /dev/null 2>&1; then
    echo "✗ $SETTINGS_PATH existe mas não é um JSON válido."
    echo "  Corrija o arquivo manualmente (veja o backup) e rode este script de novo."
    exit 1
  fi

  jq '.statusLine = {"type": "command", "command": "~/.claude/statusline.sh"}' \
    "$SETTINGS_PATH" > "$SETTINGS_PATH.tmp" && mv "$SETTINGS_PATH.tmp" "$SETTINGS_PATH"
else
  cat > "$SETTINGS_PATH" << 'SETTINGS_EOF'
{
  "statusLine": {
    "type": "command",
    "command": "~/.claude/statusline.sh"
  }
}
SETTINGS_EOF
fi

echo "✓ settings.json atualizado em: $SETTINGS_PATH"
echo ""
echo "==> Tudo pronto! Abra (ou reinicie) o Claude Code e a status line já deve aparecer."
echo "    Se ela não aparecer, verifique se você aceitou o diálogo de 'workspace trust' da pasta."
