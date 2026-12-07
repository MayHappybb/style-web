#!/bin/bash
# Claude Code statusLine script
# Shows: path · model effort · context-remaining bar · DeepSeek balance

input=$(cat)

# --- Current path (shortened) ---
cwd=$(echo "$input" | jq -r '.workspace.current_dir')
# Replace $HOME with ~ for shorter display
cwd="${cwd/#$HOME/~}"

# --- Model display name ---
model_name=$(echo "$input" | jq -r '.model.display_name // empty')

# --- Effort level ---
effort=$(echo "$input" | jq -r '.effort.level // empty')

# --- Context window usage ---
ctx_remaining=$(echo "$input" | jq -r '.context_window.remaining_percentage // empty')

# --- DeepSeek balance (cached; API hit at most once per TTL) ---
BALANCE_CACHE="$HOME/.claude/.deepseek-balance.cache"
BALANCE_TTL=60
balance=""
stale=""

if [ -f "$BALANCE_CACHE" ]; then
    cache_time=$(sed -n '1p' "$BALANCE_CACHE")
    stale=$(sed -n '2p' "$BALANCE_CACHE")
    case "$cache_time" in ''|*[!0-9]*) cache_time=0 ;; esac
    if [ $(( $(date +%s) - cache_time )) -lt "$BALANCE_TTL" ]; then
        balance="$stale"
    fi
fi

if [ -z "$balance" ]; then
    key="${DEEPSEEK_API_KEY:-${ANTHROPIC_AUTH_TOKEN:-}}"
    if [ -z "$key" ] && [ -f "$HOME/.claude/settings.json" ]; then
        key=$(jq -r '.env.ANTHROPIC_AUTH_TOKEN // empty' "$HOME/.claude/settings.json" 2>/dev/null)
    fi
    if [ -n "$key" ]; then
        resp=$(curl -sS --connect-timeout 2 --max-time 3 \
            -H "Authorization: Bearer $key" \
            https://api.deepseek.com/user/balance 2>/dev/null)
        parsed=$(echo "$resp" | jq -r '.balance_infos[0] | "\(.currency)\t\(.total_balance)"' 2>/dev/null)
        if [ -n "$parsed" ] && [ "$parsed" != "null" ]; then
            cur=${parsed%%$'\t'*}
            amt=${parsed#*$'\t'}
            case "$cur" in
                CNY) sym="¥" ;;
                USD) sym="$" ;;
                *)   sym="${cur} " ;;
            esac
            balance="${sym}${amt}"
            # Atomic cache write
            tmp=$(mktemp)
            printf '%s\n%s\n' "$(date +%s)" "$balance" > "$tmp" && mv "$tmp" "$BALANCE_CACHE"
        fi
    fi
    # If the fetch failed, keep showing the last known balance
    [ -z "$balance" ] && balance="$stale"
fi

# --- Styling ---
RST=$'\033[0m'; BOLD=$'\033[1m'; DIM=$'\033[2m'
BLUE=$'\033[38;5;75m'; PURPLE=$'\033[38;5;141m'; GRAY=$'\033[38;5;244m'
GREEN=$'\033[38;5;114m'; YELLOW=$'\033[38;5;221m'; RED=$'\033[38;5;203m'
GOLD=$'\033[38;5;179m'

SEP="  ${DIM}${GRAY}·${RST}  "

# --- Assemble segments ---
segs=()

# Path
segs+=("${BLUE}${BOLD}❯ ${cwd}${RST}")

# Model (+ effort)
if [ -n "$model_name" ]; then
    m="${PURPLE}◆ ${model_name}${RST}"
    [ -n "$effort" ] && m="${m} ${DIM}${GRAY}${effort}${RST}"
    segs+=("$m")
fi

# Context remaining as a mini bar
if [ -n "$ctx_remaining" ]; then
    ctx_int=$(printf "%.0f" "$ctx_remaining")
    if   [ "$ctx_int" -gt 50 ]; then c="$GREEN"
    elif [ "$ctx_int" -gt 20 ]; then c="$YELLOW"
    else c="$RED"; fi
    filled=$(( (ctx_int + 5) / 10 )); [ $filled -gt 10 ] && filled=10
    bar=""
    for ((i=0; i<10; i++)); do
        if [ $i -lt $filled ]; then bar="${bar}━"; else bar="${bar}${DIM}${GRAY}━${RST}${c}"; fi
    done
    segs+=("${c}${bar} ${ctx_int}%${RST}")
fi

# DeepSeek balance
if [ -n "$balance" ]; then
    segs+=("${GOLD}${balance}${RST}")
fi

out=""
for s in "${segs[@]}"; do
    [ -n "$out" ] && out="${out}${SEP}"
    out="${out}${s}"
done

printf "%s" "$out"
