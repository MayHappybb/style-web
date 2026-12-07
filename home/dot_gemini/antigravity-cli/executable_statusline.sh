#!/usr/bin/env python3
"""Beautified Antigravity CLI status line script (no vertical bar separators)."""

from __future__ import annotations

from collections import defaultdict
import json
import os
import re
import sys

# Standard ANSI palette (works cleanly with Tokyo Night and any terminal theme)
RESET = "\033[0m"
BOLD = "\033[1m"
DIM = "\033[2m"
ITALIC = "\033[3m"

RED = "\033[31m"
GREEN = "\033[32m"
YELLOW = "\033[33m"
BLUE = "\033[34m"
MAGENTA = "\033[35m"
CYAN = "\033[36m"
WHITE = "\033[37m"
GRAY = "\033[90m"
BRIGHT_RED = "\033[91m"
BRIGHT_GREEN = "\033[92m"
BRIGHT_YELLOW = "\033[93m"
BRIGHT_BLUE = "\033[94m"
BRIGHT_MAGENTA = "\033[95m"
BRIGHT_CYAN = "\033[96m"
BRIGHT_WHITE = "\033[97m"

ANSI_RE = re.compile(r"\033\[[0-9;]*m")


def visible_len(s: str) -> int:
    return len(ANSI_RE.sub("", s))


def fmt_tokens(n: int) -> str:
    if n >= 1_000_000:
        return f"{n / 1_000_000:.1f}M"
    if n >= 1_000:
        return f"{n / 1_000:.0f}k"
    return str(n)


def fmt_duration(seconds: int | float) -> str:
    sec = int(seconds)
    if sec <= 0:
        return "now"
    days, rem = divmod(sec, 86400)
    hours, rem = divmod(rem, 3600)
    mins, _ = divmod(rem, 60)
    if days > 0:
        return f"{days}d{hours}h" if hours else f"{days}d"
    if hours > 0:
        return f"{hours}h{mins:02d}m" if mins else f"{hours}h"
    return f"{mins}m"


def short_path(path: str) -> str:
    if not path:
        return ""
    home = os.path.expanduser("~")
    if path == home:
        return "~"
    if path.startswith(home + "/"):
        path = "~" + path[len(home):]
    parts = path.split("/")
    if len(parts) > 4:
        return "/".join([parts[0], "…", *parts[-2:]])
    return path


def color_for_pct(pct: float, higher_is_better: bool = False) -> str:
    if higher_is_better:
        if pct >= 50:
            return BRIGHT_GREEN
        if pct >= 20:
            return BRIGHT_YELLOW
        return BRIGHT_RED
    if pct < 60:
        return BRIGHT_GREEN
    if pct < 85:
        return BRIGHT_YELLOW
    return BRIGHT_RED


def make_bar(pct: float, width: int = 10) -> str:
    pct = max(0.0, min(100.0, pct))
    filled = int(round(pct / 100.0 * width))
    empty = width - filled
    c = color_for_pct(pct, higher_is_better=False)
    return f"{c}{'━' * filled}{GRAY}{'─' * empty}{RESET}"


def parse_quota_bucket(bucket_id: str) -> tuple[str, str, int]:
    """Return (group_name, window_label, window_sort_order) without mixing models."""
    raw = bucket_id.strip()
    low = raw.lower()

    window_label = ""
    window_order = 3
    patterns = [
        (r"(?:^|[-_/ ])(5[-_ ]?h(?:ou)?rs?|5h|hourly)(?=$|[-_/ ])", "5h", 0),
        (r"(?:^|[-_/ ])(daily|1d|24h|day)(?=$|[-_/ ])", "1d", 1),
        (r"(?:^|[-_/ ])(weekly|week|7d|wk)(?=$|[-_/ ])", "wk", 2),
    ]

    cleaned = low
    for pat, label, order in patterns:
        if re.search(pat, cleaned):
            window_label = label
            window_order = order
            cleaned = re.sub(pat, " ", cleaned)
            break

    # Clean group name while keeping distinct model families intact (e.g., argon vs gemini vs claude)
    tokens = [t for t in re.split(r"[-_/ ]+", cleaned) if t]
    if len(tokens) > 1 and tokens[0] == "gemini":
        tokens = tokens[1:]
    group_name = "-".join(tokens) if tokens else raw

    return group_name, window_label, window_order


def format_state(state: str) -> str:
    mapping = {
        "idle": f"{BRIGHT_GREEN}●{RESET}",
        "thinking": f"{BRIGHT_YELLOW}◆{RESET}",
        "working": f"{BRIGHT_CYAN}◉{RESET}",
        "tool_use": f"{BRIGHT_MAGENTA}◈{RESET}",
        "reviewing": f"{BRIGHT_YELLOW}◎{RESET}",
        "error": f"{BRIGHT_RED}✖{RESET}",
    }
    return mapping.get(state, f"{GRAY}○{RESET}")


def main() -> None:
    try:
        data = json.load(sys.stdin)
    except Exception:
        return

    cols = int(data.get("terminal_width") or 100)
    dot = f" {GRAY}·{RESET} "
    gap = "   "

    # ── Line 1: State, Model, Mode, Path, Git branch ─────────────────────────
    line1_parts: list[str] = []

    state = data.get("agent_state") or "idle"
    state_icon = format_state(state)

    model_info = data.get("model") or {}
    model_name = model_info.get("display_name") or model_info.get("id") or ""
    if model_name:
        line1_parts.append(f"{state_icon} {BRIGHT_CYAN}{BOLD}{model_name}{RESET}")
    else:
        line1_parts.append(state_icon)

    cycle_mode = data.get("cycle_mode")
    if cycle_mode:
        mode_colors = {
            "auto": BRIGHT_GREEN,
            "plan": BRIGHT_MAGENTA,
            "accept-edits": BRIGHT_YELLOW,
        }
        mc = mode_colors.get(cycle_mode, MAGENTA)
        line1_parts.append(f"{mc}{cycle_mode}{RESET}")

    ws = data.get("workspace") or {}
    cur_dir = ws.get("current_dir") or data.get("cwd") or ""
    if cur_dir:
        line1_parts.append(f"{BRIGHT_BLUE}{short_path(cur_dir)}{RESET}")

    vcs = data.get("vcs") or {}
    branch = vcs.get("branch")
    if branch:
        dirty = f"{BRIGHT_YELLOW}*{RESET}" if vcs.get("dirty") else ""
        line1_parts.append(f"{MAGENTA}⎇ {branch}{dirty}{RESET}")

    # Extras on line 1 (sandbox / tasks / running subagents)
    if (data.get("sandbox") or {}).get("enabled"):
        line1_parts.append(f"{YELLOW}sandbox{RESET}")
    task_count = data.get("task_count") or 0
    if task_count > 0:
        line1_parts.append(f"{GRAY}tasks {BRIGHT_WHITE}{task_count}{RESET}")
    running_subs = sum(1 for s in (data.get("subagents") or []) if s.get("status") == "running")
    if running_subs > 0:
        line1_parts.append(f"{GRAY}agents {BRIGHT_WHITE}{running_subs}{RESET}")

    line1 = dot.join(line1_parts)

    # ── Line 2: Context bar + Grouped Usage Limits ───────────────────────────
    ctx = data.get("context_window") or {}
    ctx_size = ctx.get("context_window_size") or 0
    used_pct = ctx.get("used_percentage")
    total_tok = (ctx.get("total_input_tokens") or 0) + (ctx.get("total_output_tokens") or 0)

    ctx_str = ""
    if ctx_size > 0 and used_pct is not None:
        c = color_for_pct(used_pct, higher_is_better=False)
        bar = make_bar(used_pct, width=10)
        ctx_str = (
            f"{GRAY}ctx{RESET} {bar} {c}{BOLD}{used_pct:.1f}%{RESET} "
            f"{GRAY}({fmt_tokens(total_tok)}/{fmt_tokens(ctx_size)}){RESET}"
        )
    elif ctx_size > 0:
        ctx_str = f"{GRAY}ctx {fmt_tokens(ctx_size)}{RESET}"

    # Group quotas cleanly by model family, preserving order: active model first, then alphabetical;
    # within each group: 5h -> 1d -> wk -> other (tie-break by reset_in_seconds ascending).
    quota = data.get("quota") or {}
    grouped: dict[str, list[tuple[int, float, str, str]]] = defaultdict(list)

    for bucket_id, info in quota.items():
        if not isinstance(info, dict) or info.get("disabled"):
            continue
        rem_frac = info.get("remaining_fraction")
        rem_amt = info.get("remaining_amount")
        reset_sec = info.get("reset_in_seconds")

        if rem_frac is not None:
            pct = rem_frac * 100.0
            c = color_for_pct(pct, higher_is_better=True)
            val_str = f"{c}{BOLD}{pct:.0f}%{RESET}"
        elif rem_amt is not None:
            val_str = f"{BRIGHT_GREEN}{BOLD}{rem_amt}{RESET}"
        else:
            continue

        group_name, win_label, win_order = parse_quota_bucket(bucket_id)
        reset_str = f" {GRAY}({fmt_duration(reset_sec)}){RESET}" if reset_sec is not None else ""
        item_str = f"{GRAY}{win_label}{RESET} {val_str}{reset_str}" if win_label else f"{val_str}{reset_str}"
        sort_reset = float(reset_sec) if reset_sec is not None else float("inf")
        grouped[group_name].append((win_order, sort_reset, bucket_id, item_str))

    model_low = model_name.lower()

    def group_sort_key(group_name: str) -> tuple[int, str]:
        # Active model's matching group appears first
        tokens = [t for t in re.split(r"[-_/ ]+", group_name.lower()) if t]
        if tokens and any(t in model_low for t in tokens):
            return (0, group_name)
        return (1, group_name)

    quota_group_strs: list[str] = []
    for group_name in sorted(grouped.keys(), key=group_sort_key):
        entries = sorted(grouped[group_name], key=lambda x: (x[0], x[1], x[2]))
        joined_entries = f" {GRAY}/{RESET} ".join(e[3] for e in entries)
        is_active = group_sort_key(group_name)[0] == 0
        g_color = BRIGHT_WHITE if is_active else GRAY
        quota_group_strs.append(f"{g_color}{group_name}{RESET} {joined_entries}")

    quota_str = gap.join(quota_group_strs)

    # Assemble lines cleanly without wrapping mid-group
    lines = [line1]
    if ctx_str and quota_str:
        combined = f"  {ctx_str}{gap}{quota_str}"
        if visible_len(combined) <= cols:
            lines.append(combined)
        else:
            lines.append(f"  {ctx_str}")
            lines.append(f"  {quota_str}")
    elif ctx_str:
        lines.append(f"  {ctx_str}")
    elif quota_str:
        lines.append(f"  {quota_str}")

    print("\n".join(lines))


if __name__ == "__main__":
    main()
