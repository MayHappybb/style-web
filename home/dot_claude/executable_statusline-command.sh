#!/bin/bash
# Claude Code statusLine script
# Shows: path | model (effort) | context remaining%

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

# --- Assemble parts ---
parts=""

# Path
parts="${cwd}"

# Model
if [ -n "$model_name" ]; then
    if [ -n "$effort" ]; then
        parts="${parts} | ${model_name} (${effort})"
    else
        parts="${parts} | ${model_name}"
    fi
fi

# Context
if [ -n "$ctx_remaining" ]; then
    ctx_int=$(printf "%.0f" "$ctx_remaining")
    parts="${parts} | ctx: ${ctx_int}% rem"
fi

printf "%s" "$parts"
