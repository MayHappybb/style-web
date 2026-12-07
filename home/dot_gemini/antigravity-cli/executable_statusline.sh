#!/bin/bash
# Antigravity CLI custom status line — Tokyo Night theme (2-line, pipe-free)
#   Line 1: Agent state · Model & effort · Workspace (VCS) · Context window · Active badges
#   Line 2: Gemini (5h & 1w) and 3rd-party (5h & 1w) usage limits & reset timers

set -uo pipefail
export LC_NUMERIC=C

# ─── Tokyo Night TrueColor Palette ───────────────────────────────────────────
R="\033[0m"
BOLD="\033[1m"

C_DOT="\033[38;2;65;72;104m"        # #414868 Subtle interpunct
C_MUTED="\033[38;2;120;124;153m"    # #787c99 Muted label
C_TEXT="\033[38;2;192;202;245m"     # #c0caf5 Primary text
C_BLUE="\033[38;2;122;162;247m"     # #7aa2f7 Path / info
C_CYAN="\033[38;2;125;207;255m"     # #7dcfff Working / healthy ctx
C_PURPLE="\033[38;2;187;154;247m"   # #bb9af7 Model / Gemini accent
C_GREEN="\033[38;2;158;206;106m"    # #9ece6a Ready / healthy quota
C_YELLOW="\033[38;2;224;175;104m"   # #e0af68 Caution / high effort
C_ORANGE="\033[38;2;255;158;100m"   # #ff9e64 Confirm / 3P / xhigh
C_RED="\033[38;2;247;118;142m"      # #f7768e Error / critical / max
C_TRACK="\033[38;2;59;66;97m"       # #3b4261 Unfilled bar track

# ─── Parse stdin JSON in a single jq pass ────────────────────────────────────
PAYLOAD="$(cat)"; printf "%s" "$PAYLOAD" > /tmp/agy_payload.json

PARSED="$(printf '%s' "$PAYLOAD" | /usr/bin/jq -r --arg home "$HOME" '
  def clean_str: gsub("[\r\n]+"; " ");

  def pad2:
    tostring | if length == 1 then "0" + . else . end;

  def fmt_tokens:
    if . >= 1000000 then
      ((. / 100000 | round) / 10) as $m |
      if ($m == ($m | floor)) then "\($m | floor)M" else "\($m)M" end
    elif . >= 1000 then
      "\((. / 1000) | round)k"
    else
      "\(. | floor)"
    end;

  def fmt_dur:
    if (. == null) or (. <= 0) then ""
    elif . >= 86400 then
      ((. / 86400) | floor) as $d |
      (((. % 86400) / 3600) | floor) as $h |
      if $h > 0 then "\($d)d\($h)h" else "\($d)d" end
    elif . >= 3600 then
      ((. / 3600) | floor) as $h |
      (((. % 3600) / 60) | floor) as $m |
      if $m > 0 then "\($h)h\($m | pad2)m" else "\($h)h" end
    elif . >= 60 then
      "\((. / 60) | floor)m"
    else
      "<1m"
    end;

  def reset_secs($b):
    if ($b.reset_in_seconds // null) != null then
      ($b.reset_in_seconds | tonumber)
    elif ($b.reset_time // null) != null then
      (try (($b.reset_time | fromdateiso8601) - now) catch null)
    else
      null
    end;

  def is_3p_key($k):
    ($k | test("(^|[-_])3p($|[-_])|third|claude|gpt|openai|anthropic|partner"));

  def is_gem_key($k):
    (is_3p_key($k) | not) and ($k | test("gemini|argon|neon|hydrogen|flash|pro"));

  def pick_pool_quota($q; $pool; $window; $ml):
    if ($q | type) != "object" then null
    else
      [
        $q | to_entries[]
        | select((.value | type) == "object" and (.value.disabled != true))
        | select(.value.remaining_fraction != null)
        | . as $e
        | ($e.key | ascii_downcase) as $k
        | (reset_secs($e.value)) as $rs
        | (if $pool == "3p" then
             if is_3p_key($k) then 100 else -1 end
           else
             if is_gem_key($k) then 100
             elif (is_3p_key($k) | not) then 40
             else -1 end
           end) as $pscore
        | select($pscore > 0)
        | (if $window == "5h" then
             if ($k | test("5h|5[-_]?hour|five[-_]?hour|short|rolling")) then 100
             elif ($k | test("week|weekly|7d|7[-_]?day|seven[-_]?day|1w|1[-_]?week|month")) then -1
             elif ($rs != null and $rs > 0 and $rs <= 21600) then 50
             else -1 end
           else
             if ($k | test("week|weekly|7d|7[-_]?day|seven[-_]?day|1w|1[-_]?week")) then 100
             elif ($k | test("5h|5[-_]?hour|five[-_]?hour|short|rolling")) then -1
             elif ($rs != null and $rs > 86400) then 50
             else -1 end
           end) as $wscore
        | select($wscore > 0)
        | (if $pool == "gem" and ($ml | test("flash")) and ($k | test("flash")) then 15
           elif $pool == "3p" and ($ml | test("claude")) and ($k | test("claude")) then 15
           elif $pool == "3p" and ($ml | test("gpt")) and ($k | test("gpt")) then 15
           elif ($k | test("^(gemini|3p)[-_](5h|weekly)$")) then 10
           else 0 end) as $bonus
        | {
            key: $e.key,
            score: ($pscore + $wscore + $bonus),
            frac: ($e.value.remaining_fraction | tonumber),
            reset: $rs
          }
      ]
      | sort_by([-.score, .frac])
      | .[0] // null
    end;

  def pct_or_neg($item):
    if $item != null then (([([($item.frac * 100 | round), 0] | max), 100] | min)) else -1 end;

  def rst_or_empty($item):
    if $item != null then ($item.reset | fmt_dur) else "" end;

  def shorten_path($p; $home):
    (if ($home != "" and ($p | startswith($home))) then "~" + ($p[$home | length:]) else $p end) as $rel |
    if ($rel | length) <= 22 then $rel
    else
      ($rel | split("/") | map(select(length > 0))) as $parts |
      if ($parts | length) >= 2 then
        "…/" + $parts[-2] + "/" + $parts[-1]
      else
        $rel
      end
    end;

  # State
  (if .tool_confirmation_pending == true then "confirm"
   else (.agent_state // "idle") end) as $state |

  # Model & Effort (strip trailing "(High)" etc. to avoid duplication)
  (.model.display_name // .model.id // "") as $raw_model |
  (first($raw_model | capture("\\s*\\((?<e>low|medium|high|xhigh|max)\\)\\s*$"; "i") | .e | ascii_downcase) // null) as $paren_effort |
  ($raw_model | sub("\\s*\\((low|medium|high|xhigh|max)\\)\\s*$"; ""; "i") | clean_str) as $model_name |
  ((.model.effort // $paren_effort // "") | ascii_downcase | clean_str) as $effort |
  (($raw_model + " " + (.model.id // "")) | ascii_downcase) as $model_lower |
  (if ($model_lower | test("claude|anthropic|gpt|openai|\\bo[134]\\b|sonnet|opus|haiku|codex")) then "3p" else "gem" end) as $active_pool |

  # Workspace & VCS
  ((.workspace.current_dir // .cwd // "") | clean_str) as $raw_dir |
  (if $raw_dir != "" then shorten_path($raw_dir; $home) else "" end) as $dir_disp |
  (.vcs.branch // "" | clean_str) as $vcs_branch |
  (.vcs.dirty // false) as $vcs_dirty |

  # Modes & Activity
  (.cycle_mode // "" | clean_str) as $cycle_mode |
  (.vim.mode // "" | clean_str) as $vim_mode |
  (.sandbox.enabled // false) as $sandbox |
  (if (.subagents | type) == "array" then ([.subagents[] | select(.status == "running")] | length) else 0 end) as $sub_run |
  (if (.subagents | type) == "array" then (.subagents | length) else 0 end) as $sub_tot |
  (.task_count // 0) as $tasks |
  (.artifact_count // 0) as $artifacts |
  (.pending_input_count // 0) as $pending |

  # Context window
  (.context_window.used_percentage // -1) as $ctx_pct |
  (.context_window.context_window_size // 0) as $ctx_size |
  (if ($ctx_pct >= 0 and $ctx_size > 0) then
     ((($ctx_pct / 100) * $ctx_size) | fmt_tokens) + "/" + ($ctx_size | fmt_tokens)
   else "" end) as $ctx_toks |

  # Quotas: Gemini (5h & 1w) and 3rd-Party (5h & 1w)
  (pick_pool_quota(.quota; "gem"; "5h"; $model_lower)) as $g5 |
  (pick_pool_quota(.quota; "gem"; "1w"; $model_lower)) as $gw |
  (pick_pool_quota(.quota; "3p";  "5h"; $model_lower)) as $p5 |
  (pick_pool_quota(.quota; "3p";  "1w"; $model_lower)) as $pw |

  # Terminal width
  (.terminal_width // 100) as $cols |

  [
    $state,
    $model_name,
    $effort,
    $active_pool,
    $dir_disp,
    $vcs_branch,
    ($vcs_dirty | tostring),
    $cycle_mode,
    $vim_mode,
    ($sandbox | tostring),
    ($sub_run | tostring),
    ($sub_tot | tostring),
    ($tasks | tostring),
    ($artifacts | tostring),
    ($pending | tostring),
    ($ctx_pct | tostring),
    $ctx_toks,
    (pct_or_neg($g5) | tostring),
    rst_or_empty($g5),
    (pct_or_neg($gw) | tostring),
    rst_or_empty($gw),
    (pct_or_neg($p5) | tostring),
    rst_or_empty($p5),
    (pct_or_neg($pw) | tostring),
    rst_or_empty($pw),
    ($cols | tostring)
  ] | join("\n")
' 2>/dev/null)" || PARSED=""

if [ -z "$PARSED" ]; then
  printf "%b● READY%b\n" "${C_GREEN}${BOLD}" "${R}"
  exit 0
fi

# Read fields line-by-line (Bash 3.2 safe, preserves empty lines)
{
  read -r STATE
  read -r MODEL_NAME
  read -r EFFORT
  read -r ACTIVE_POOL
  read -r DIR_DISP
  read -r VCS_BRANCH
  read -r VCS_DIRTY
  read -r CYCLE_MODE
  read -r VIM_MODE
  read -r SANDBOX
  read -r SUB_RUN
  read -r SUB_TOT
  read -r TASKS
  read -r ARTIFACTS
  read -r PENDING
  read -r CTX_PCT
  read -r CTX_TOKS
  read -r G5_PCT
  read -r G5_RST
  read -r GW_PCT
  read -r GW_RST
  read -r P5_PCT
  read -r P5_RST
  read -r PW_PCT
  read -r PW_RST
  read -r COLS
} <<< "$PARSED"

COLS="${COLS:-100}"
COLS="${COLS%%.*}"

# ─── Helper: Smooth Horizontal Gauge Bar ─────────────────────────────────────
make_bar() {
  local pct="$1"
  local width="$2"
  local color="$3"
  local units=$(( pct * width * 2 / 100 ))
  local full=$(( units / 2 ))
  local half=$(( units % 2 ))
  local filled=""
  local empty=""
  local i=0

  while [ "$i" -lt "$full" ]; do
    filled="${filled}━"
    i=$(( i + 1 ))
  done
  if [ "$half" -eq 1 ] && [ "$i" -lt "$width" ]; then
    filled="${filled}╸"
    i=$(( i + 1 ))
  fi
  while [ "$i" -lt "$width" ]; do
    empty="${empty}─"
    i=$(( i + 1 ))
  done

  printf "%b%s%b%s%b" "$color" "$filled" "$C_TRACK" "$empty" "$R"
}

# ─── Helper: Quota Color (based on remaining %) ──────────────────────────────
quota_color() {
  local pct="$1"
  if [ "$pct" -le 15 ]; then
    printf "%s" "$C_RED"
  elif [ "$pct" -le 40 ]; then
    printf "%s" "$C_YELLOW"
  else
    printf "%s" "$C_GREEN"
  fi
}

# ─── 1. Agent State Badge ────────────────────────────────────────────────────
case "$STATE" in
  idle)           STATE_STR="${C_GREEN}${BOLD}● READY${R}" ; STATE_SHORT="${C_GREEN}●${R}" ;;
  working)        STATE_STR="${C_CYAN}${BOLD}◈ WORKING${R}" ; STATE_SHORT="${C_CYAN}◈${R}" ;;
  tool_use)       STATE_STR="${C_PURPLE}${BOLD}⚙ TOOL${R}" ; STATE_SHORT="${C_PURPLE}⚙${R}" ;;
  reviewing)      STATE_STR="${C_YELLOW}${BOLD}◉ REVIEW${R}" ; STATE_SHORT="${C_YELLOW}◉${R}" ;;
  confirm)        STATE_STR="${C_ORANGE}${BOLD}▲ CONFIRM${R}" ; STATE_SHORT="${C_ORANGE}▲${R}" ;;
  authenticating) STATE_STR="${C_BLUE}${BOLD}◌ AUTH${R}" ; STATE_SHORT="${C_BLUE}◌${R}" ;;
  initializing)   STATE_STR="${C_BLUE}${BOLD}◌ INIT${R}" ; STATE_SHORT="${C_BLUE}◌${R}" ;;
  error)          STATE_STR="${C_RED}${BOLD}✖ ERROR${R}" ; STATE_SHORT="${C_RED}✖${R}" ;;
  *)              STATE_STR="${C_TEXT}${BOLD}● ${STATE}${R}" ; STATE_SHORT="${C_TEXT}●${R}" ;;
esac

# ─── 2. Model & Effort ───────────────────────────────────────────────────────
MODEL_STR=""
if [ -n "$MODEL_NAME" ]; then
  if [ "$ACTIVE_POOL" = "3p" ]; then
    MODEL_STR="${C_ORANGE}${BOLD}✦ ${MODEL_NAME}${R}"
  else
    MODEL_STR="${C_PURPLE}${BOLD}✦ ${MODEL_NAME}${R}"
  fi
fi

EFFORT_STR=""
if [ -n "$EFFORT" ]; then
  case "$EFFORT" in
    low)    EFFORT_STR="${C_CYAN}◇ low${R}" ;;
    medium) EFFORT_STR="${C_BLUE}◈ med${R}" ;;
    high)   EFFORT_STR="${C_YELLOW}${BOLD}◆ high${R}" ;;
    xhigh)  EFFORT_STR="${C_ORANGE}${BOLD}◆ xhigh${R}" ;;
    max)    EFFORT_STR="${C_RED}${BOLD}★ max${R}" ;;
    *)      EFFORT_STR="${C_TEXT}◆ ${EFFORT}${R}" ;;
  esac
fi

if [ -n "$MODEL_STR" ] && [ -n "$EFFORT_STR" ]; then
  MODEL_EFFORT="${MODEL_STR} ${C_DOT}·${R} ${EFFORT_STR}"
elif [ -n "$MODEL_STR" ]; then
  MODEL_EFFORT="${MODEL_STR}"
elif [ -n "$EFFORT_STR" ]; then
  MODEL_EFFORT="${EFFORT_STR}"
else
  MODEL_EFFORT="${C_MUTED}no model${R}"
fi

# ─── 3. Workspace & VCS ──────────────────────────────────────────────────────
LOC_STR=""
if [ -n "$DIR_DISP" ]; then
  LOC_STR="${C_BLUE}${DIR_DISP}${R}"
fi
if [ -n "$VCS_BRANCH" ]; then
  if [ "$VCS_DIRTY" = "true" ]; then
    VCS_FMT="${C_YELLOW}⎇ ${VCS_BRANCH}*${R}"
  else
    VCS_FMT="${C_CYAN}⎇ ${VCS_BRANCH}${R}"
  fi
  if [ -n "$LOC_STR" ]; then
    LOC_STR="${LOC_STR} ${VCS_FMT}"
  else
    LOC_STR="${VCS_FMT}"
  fi
fi

# ─── 4. Mode & Activity Badges (only shown when active) ──────────────────────
BADGES=""
add_badge() {
  if [ -n "$BADGES" ]; then
    BADGES="${BADGES} ${C_DOT}·${R} $1"
  else
    BADGES="$1"
  fi
}

if [ -n "$VIM_MODE" ]; then
  add_badge "${C_CYAN}${BOLD}${VIM_MODE}${R}"
fi
if [ -n "$CYCLE_MODE" ]; then
  case "$CYCLE_MODE" in
    plan)         add_badge "${C_YELLOW}${BOLD}plan${R}" ;;
    auto)         add_badge "${C_ORANGE}${BOLD}auto${R}" ;;
    accept-edits) add_badge "${C_GREEN}accept-edits${R}" ;;
    *)            add_badge "${C_TEXT}${CYCLE_MODE}${R}" ;;
  esac
fi
if [ "$SANDBOX" = "true" ]; then
  add_badge "${C_GREEN}sandbox${R}"
fi
if [ "${SUB_RUN:-0}" -gt 0 ]; then
  add_badge "${C_CYAN}${SUB_RUN} sub${R}"
elif [ "${SUB_TOT:-0}" -gt 0 ]; then
  add_badge "${C_MUTED}${SUB_TOT} sub${R}"
fi
if [ "${TASKS:-0}" -gt 0 ]; then
  add_badge "${C_BLUE}${TASKS} task${R}"
fi
if [ "${ARTIFACTS:-0}" -gt 0 ]; then
  add_badge "${C_MUTED}${ARTIFACTS} art${R}"
fi
if [ "${PENDING:-0}" -gt 0 ]; then
  add_badge "${C_YELLOW}${PENDING} queued${R}"
fi

# ─── 5. Context Window Meter ─────────────────────────────────────────────────
CTX_BAR_W=8
SHOW_TOKS=1
if [ "$COLS" -lt 108 ]; then
  CTX_BAR_W=6
  SHOW_TOKS=0
fi

if [ "$CTX_PCT" = "-1" ] || [ -z "$CTX_PCT" ]; then
  CTX_STR="${C_MUTED}ctx${R} ${C_TRACK}—${R}"
  CTX_COMPACT="${C_MUTED}ctx${R} ${C_TRACK}—${R}"
else
  CTX_INT="$(printf '%.0f' "$CTX_PCT" 2>/dev/null || echo 0)"
  [ "$CTX_INT" -lt 0 ] && CTX_INT=0
  [ "$CTX_INT" -gt 100 ] && CTX_INT=100

  if [ "$CTX_INT" -ge 85 ]; then
    CTX_COL="$C_RED"
  elif [ "$CTX_INT" -ge 60 ]; then
    CTX_COL="$C_YELLOW"
  else
    CTX_COL="$C_CYAN"
  fi

  CTX_BAR="$(make_bar "$CTX_INT" "$CTX_BAR_W" "$CTX_COL")"
  CTX_STR="${C_MUTED}ctx${R} ${CTX_BAR} ${CTX_COL}${BOLD}${CTX_INT}%${R}"
  if [ "$SHOW_TOKS" -eq 1 ] && [ -n "$CTX_TOKS" ]; then
    CTX_STR="${CTX_STR} ${C_MUTED}(${CTX_TOKS})${R}"
  fi
  CTX_COMPACT="${C_MUTED}ctx${R} ${CTX_COL}${BOLD}${CTX_INT}%${R}"
fi

# ─── 6. Quota Formatter (pipe-free) ──────────────────────────────────────────
# Usage: fmt_quota <label> <pct> <rst> <bar_w> <show_rst>
fmt_quota() {
  local label="$1"
  local pct="$2"
  local rst="$3"
  local bar_w="$4"
  local show_rst="$5"

  if [ "$pct" = "-1" ] || [ -z "$pct" ]; then
    printf "%b%s%b %b—%b" "$C_MUTED" "$label" "$R" "$C_TRACK" "$R"
    return
  fi

  local col
  col="$(quota_color "$pct")"
  local rst_str=""
  if [ "$show_rst" -eq 1 ] && [ -n "$rst" ]; then
    rst_str=" ${C_MUTED}↻${rst}${R}"
  fi

  if [ "$bar_w" -gt 0 ]; then
    local bar
    bar="$(make_bar "$pct" "$bar_w" "$col")"
    printf "%b%s%b %s %b%b%d%%%b%b" "$C_MUTED" "$label" "$R" "$bar" "$col" "$BOLD" "$pct" "$R" "$rst_str"
  else
    printf "%b%s%b %b%b%d%%%b%b" "$C_MUTED" "$label" "$R" "$col" "$BOLD" "$pct" "$R" "$rst_str"
  fi
}

# Pool labels (highlight active model family)
if [ "$ACTIVE_POOL" = "3p" ]; then
  GEM_TAG="${C_MUTED}◦ gem${R}"
  TP_TAG="${C_ORANGE}${BOLD}✦ 3p${R}"
else
  GEM_TAG="${C_PURPLE}${BOLD}✦ gem${R}"
  TP_TAG="${C_MUTED}◦ 3p${R}"
fi

# ─── 7. Render Clean 2-Line Pipe-Free Layout ─────────────────────────────────
GAP="   "
DOT=" ${C_DOT}·${R} "

if [ "$COLS" -ge 108 ]; then
  # Wide (>= 108): bars on both ctx and all four quota meters
  ROW1="${STATE_STR}${GAP}${MODEL_EFFORT}"
  [ -n "$LOC_STR" ] && ROW1="${ROW1}${GAP}${LOC_STR}"
  ROW1="${ROW1}${GAP}${CTX_STR}"
  [ -n "$BADGES" ] && ROW1="${ROW1}${GAP}${BADGES}"

  G5="$(fmt_quota "5h" "$G5_PCT" "$G5_RST" 6 1)"
  GW="$(fmt_quota "1w" "$GW_PCT" "$GW_RST" 6 1)"
  P5="$(fmt_quota "5h" "$P5_PCT" "$P5_RST" 6 1)"
  PW="$(fmt_quota "1w" "$PW_PCT" "$PW_RST" 6 1)"

  ROW2="${GEM_TAG}  ${G5}${DOT}${GW}    ${TP_TAG}  ${P5}${DOT}${PW}"
elif [ "$COLS" -ge 80 ]; then
  # Medium (80–107): bar on ctx, clean numeric + reset on quotas
  ROW1="${STATE_STR}${GAP}${MODEL_EFFORT}"
  [ -n "$LOC_STR" ] && ROW1="${ROW1}${GAP}${LOC_STR}"
  ROW1="${ROW1}${GAP}${CTX_STR}"
  [ -n "$BADGES" ] && ROW1="${ROW1}${GAP}${BADGES}"

  G5="$(fmt_quota "5h" "$G5_PCT" "$G5_RST" 0 1)"
  GW="$(fmt_quota "1w" "$GW_PCT" "$GW_RST" 0 1)"
  P5="$(fmt_quota "5h" "$P5_PCT" "$P5_RST" 0 1)"
  PW="$(fmt_quota "1w" "$PW_PCT" "$PW_RST" 0 1)"

  ROW2="${GEM_TAG}  ${G5}${DOT}${GW}    ${TP_TAG}  ${P5}${DOT}${PW}"
else
  # Narrow (< 80): compact 2-line layout
  ROW1="${STATE_SHORT} ${MODEL_EFFORT}${GAP}${CTX_COMPACT}"

  G5="$(fmt_quota "5h" "$G5_PCT" "$G5_RST" 0 0)"
  GW="$(fmt_quota "1w" "$GW_PCT" "$GW_RST" 0 0)"
  P5="$(fmt_quota "5h" "$P5_PCT" "$P5_RST" 0 0)"
  PW="$(fmt_quota "1w" "$PW_PCT" "$PW_RST" 0 0)"

  ROW2="${GEM_TAG} ${G5}${DOT}${GW}${GAP}${TP_TAG} ${P5}${DOT}${PW}"
fi

printf "%b\n%b\n" "$ROW1" "$ROW2"
