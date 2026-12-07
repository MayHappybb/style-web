#!/usr/bin/env node
/**
 * Zero-dependency static site builder for style-web.
 * Reads live, non-secret config files from ../home/ and compiles:
 *   - web/dist/index.html (with embedded config data)
 *   - web/dist/styles.css & web/dist/app.js
 *   - web/dist/raw/... (plain public config files for curl / agents)
 *   - web/dist/manifest.json (machine-readable config catalog)
 *   - web/dist/llms.txt (coding-agent friendly bootstrap guide)
 *
 * Security invariant: NEVER reads or exposes home/.secrets/* or any *.age file.
 */

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");
const HOME_DIR = path.join(REPO_ROOT, "home");
const SRC_DIR = path.join(__dirname, "src");
const DIST_DIR = path.join(__dirname, "dist");
const RAW_DIR = path.join(DIST_DIR, "raw");

const GITHUB_USER = process.env.GITHUB_REPOSITORY_OWNER || "MayHappybb";
const REPO_NAME = (process.env.GITHUB_REPOSITORY || `${GITHUB_USER}/style-web`).split("/")[1];
const SITE_URL = `https://${GITHUB_USER.toLowerCase()}.github.io/${REPO_NAME}`;

function readHome(relPath) {
  if (relPath.includes(".secrets") || relPath.endsWith(".age")) {
    throw new Error(`Refusing to read secret file: ${relPath}`);
  }
  return fs.readFileSync(path.join(HOME_DIR, relPath), "utf8");
}

function ensureDir(dir) {
  fs.mkdirSync(dir, { recursive: true });
}

function escapeHtml(str) {
  return String(str)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function xterm256ToHex(n) {
  const base16 = [
    "#15161e", "#f7768e", "#9ece6a", "#e0af68",
    "#7aa2f7", "#bb9af7", "#7dcfff", "#a9b1d6",
    "#414868", "#f7768e", "#9ece6a", "#e0af68",
    "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5",
  ];
  if (n < 16) return base16[n] || "#c0caf5";
  if (n >= 232) {
    const g = 8 + (n - 232) * 10;
    return `rgb(${g},${g},${g})`;
  }
  const idx = n - 16;
  const levels = [0, 95, 135, 175, 215, 255];
  const r = levels[Math.floor(idx / 36) % 6];
  const g = levels[Math.floor(idx / 6) % 6];
  const b = levels[idx % 6];
  return `rgb(${r},${g},${b})`;
}

/**
 * Convert terminal ANSI SGR escape sequences (16-color, 256-color, TrueColor, bold/dim/italic)
 * into clean HTML <span> markup so real statusline script output renders 1:1 in the browser.
 */
function ansiToHtml(ansiStr) {
  const stdFg = {
    30: "#414868", 31: "#f7768e", 32: "#9ece6a", 33: "#e0af68",
    34: "#7aa2f7", 35: "#bb9af7", 36: "#7dcfff", 37: "#c0caf5",
    90: "#565f89", 91: "#f7768e", 92: "#9ece6a", 93: "#e0af68",
    94: "#7aa2f7", 95: "#bb9af7", 96: "#7dcfff", 97: "#e2e8ff",
  };
  const state = { fg: null, bg: null, bold: false, dim: false, italic: false, underline: false };

  const renderChunk = (text) => {
    if (!text) return "";
    const styles = [];
    if (state.fg) styles.push(`color:${state.fg}`);
    if (state.bg) styles.push(`background:${state.bg}`);
    if (state.bold) styles.push("font-weight:700");
    if (state.dim) styles.push("opacity:0.65");
    if (state.italic) styles.push("font-style:italic");
    if (state.underline) styles.push("text-decoration:underline");
    const safe = escapeHtml(text);
    return styles.length ? `<span style="${styles.join(";")}">${safe}</span>` : safe;
  };

  const re = /\x1b\[([0-9;]*)m/g;
  let html = "";
  let lastIdx = 0;
  let match;

  while ((match = re.exec(ansiStr)) !== null) {
    html += renderChunk(ansiStr.slice(lastIdx, match.index));
    lastIdx = re.lastIndex;
    const codes = (match[1] === "" ? "0" : match[1]).split(";").map(Number);
    for (let i = 0; i < codes.length; i++) {
      const c = codes[i];
      if (c === 0) {
        state.fg = state.bg = null;
        state.bold = state.dim = state.italic = state.underline = false;
      } else if (c === 1) state.bold = true;
      else if (c === 2) state.dim = true;
      else if (c === 3) state.italic = true;
      else if (c === 4) state.underline = true;
      else if (c === 22) { state.bold = false; state.dim = false; }
      else if (c === 39) state.fg = null;
      else if (c === 49) state.bg = null;
      else if (stdFg[c]) state.fg = stdFg[c];
      else if ((c === 38 || c === 48) && codes[i + 1] === 5 && codes[i + 2] !== undefined) {
        const col = xterm256ToHex(codes[i + 2]);
        if (c === 38) state.fg = col; else state.bg = col;
        i += 2;
      } else if ((c === 38 || c === 48) && codes[i + 1] === 2 && codes[i + 4] !== undefined) {
        const col = `rgb(${codes[i + 2]},${codes[i + 3]},${codes[i + 4]})`;
        if (c === 38) state.fg = col; else state.bg = col;
        i += 4;
      }
    }
  }
  html += renderChunk(ansiStr.slice(lastIdx));
  return html;
}

function renderLiveStatuslines(agyModel) {
  const tmpHome = fs.mkdtempSync(path.join(os.tmpdir(), "style-web-preview-"));
  const result = { agyHtml: "", claudeHtml: "" };
  try {
    // Prepare isolated fake Claude balance cache so the script never hits the network or reads real tokens
    const claudeDir = path.join(tmpHome, ".claude");
    ensureDir(claudeDir);
    fs.writeFileSync(
      path.join(claudeDir, ".deepseek-balance.cache"),
      `${Math.floor(Date.now() / 1000)}\n¥42.80\n`,
      "utf8"
    );

    const env = {
      ...process.env,
      HOME: tmpHome,
      ANTHROPIC_AUTH_TOKEN: "",
      DEEPSEEK_API_KEY: "",
    };

    // 1. Run real Claude statusline script
    const claudeScript = path.join(HOME_DIR, "dot_claude/executable_statusline-command.sh");
    const claudePayload = JSON.stringify({
      workspace: { current_dir: path.join(tmpHome, "coding/style-web") },
      model: { display_name: "DeepSeek Flash" },
      effort: { level: "max" },
      context_window: { remaining_percentage: 72 },
    });
    try {
      const claudeOut = execFileSync("bash", [claudeScript], {
        input: claudePayload,
        env,
        encoding: "utf8",
        timeout: 5000,
      }).replace(/\n+$/, "");
      result.claudeHtml = ansiToHtml(claudeOut);
    } catch (err) {
      console.warn("Warning: failed to execute Claude statusline script for preview:", err.message);
    }

    // 2. Run real Antigravity CLI statusline script
    const agyScript = path.join(HOME_DIR, "dot_gemini/antigravity-cli/executable_statusline.sh");
    const agyPayload = JSON.stringify({
      agent_state: "working",
      model: { display_name: agyModel || "Gemini 4 Carbon (High)", id: "gemini-4-carbon" },
      workspace: { current_dir: path.join(tmpHome, "coding/style-web") },
      vcs: { branch: "main", dirty: true },
      cycle_mode: "auto",
      terminal_width: 130,
      context_window: { used_percentage: 38.0, context_window_size: 1000000 },
      quota: {
        "gemini-5h": { remaining_fraction: 0.84, reset_in_seconds: 11520 },
        "gemini-weekly": { remaining_fraction: 0.91, reset_in_seconds: 439200 },
        "3p-5h": { remaining_fraction: 0.76, reset_in_seconds: 8280 },
        "3p-weekly": { remaining_fraction: 0.88, reset_in_seconds: 352800 },
      },
    });
    try {
      const agyOut = execFileSync("bash", [agyScript], {
        input: agyPayload,
        env,
        encoding: "utf8",
        timeout: 5000,
      }).replace(/\n+$/, "");
      result.agyHtml = agyOut
        .split("\n")
        .map((line) => `<div>${ansiToHtml(line)}</div>`)
        .join("");
    } catch (err) {
      console.warn("Warning: failed to execute AGY statusline script for preview:", err.message);
    }
  } finally {
    fs.rmSync(tmpHome, { recursive: true, force: true });
  }
  return result;
}

function parseVimHighlights(vimrc) {
  const getHex = (group, attr, fallback) => {
    const line = vimrc
      .split("\n")
      .find((l) => new RegExp(`^\\s*hi(?:ghlight)?\\s+${group}\\b`).test(l));
    if (!line) return fallback;
    const m = line.match(new RegExp(`${attr}=(#[0-9a-fA-F]{6})`));
    return m ? m[1] : fallback;
  };
  return {
    relativenumber: /^\s*set\s+relativenumber\b/m.test(vimrc),
    cursorline: /^\s*set\s+cursorline\b/m.test(vimrc),
    tabstop: Number((vimrc.match(/^\s*set\s+tabstop=(\d+)/m) || [])[1] || 4),
    searchBg: getHex("Search", "guibg", "#000080"),
    searchFg: getHex("Search", "guifg", "#ffffff"),
    curSearchBg: getHex("CurSearch", "guibg", "#ff0000"),
    curSearchFg: getHex("CurSearch", "guifg", "#ffff00"),
  };
}

function parseTmuxConfig(tmux) {
  const xtermPalette = {
    colour238: "#444444",
    colour81: "#5fd7ff",
    colour75: "#5fafff",
    colour114: "#87d787",
    colour180: "#d7af87",
  };
  const activeMatch = tmux.match(/^\s*set-option\s+-g\s+pane-active-border-style\s+"fg=([^"]+)"/m);
  const inactiveMatch = tmux.match(/^\s*set-option\s+-g\s+pane-border-style\s+"fg=([^"]+)"/m);

  const candidates = [];
  for (const line of tmux.split("\n")) {
    const m = line.match(/pane-active-border-style\s+"fg=(colour\d+)"(?:\s*#\s*(.*))?/);
    if (m) {
      const code = m[1];
      candidates.push({
        code,
        label: (m[2] || code).trim(),
        hex: xtermPalette[code] || "#5fd7ff",
        active: !line.trim().startsWith("#"),
      });
    }
  }

  const activeCode = activeMatch ? activeMatch[1] : "colour81";
  const inactiveCode = inactiveMatch ? inactiveMatch[1] : "colour238";
  return {
    activeCode,
    activeHex: xtermPalette[activeCode] || "#5fd7ff",
    inactiveCode,
    inactiveHex: xtermPalette[inactiveCode] || "#444444",
    candidates,
  };
}

function parseCodexPortable(modifyScript) {
  const getVal = (key, fallback) => {
    const m = modifyScript.match(new RegExp(`"${key}":\\s*'([^']+)'`));
    return m ? m[1].replace(/^"|"$/g, "") : fallback;
  };
  const statusMatch = modifyScript.match(/"status_line":\s*'(\[[^\]]+\])'/);
  let statusLine = [];
  if (statusMatch) {
    try {
      statusLine = JSON.parse(statusMatch[1]);
    } catch {
      statusLine = [];
    }
  }
  const model = getVal("model", "gpt-6.2-astra");
  const reasoning = getVal("model_reasoning_effort", "high");
  const personality = getVal("personality", "pragmatic");
  const networkAccess = getVal("network_access", "true") === "true";

  const portableToml = [
    `model = "${model}"`,
    `model_reasoning_effort = "${reasoning}"`,
    `personality = "${personality}"`,
    ``,
    `[tui]`,
    `status_line = ${JSON.stringify(statusLine)}`,
    ``,
    `[sandbox_workspace_write]`,
    `network_access = ${networkAccess}`,
    ``,
  ].join("\n");

  return { model, reasoning, personality, networkAccess, statusLine, portableToml };
}

function parseClaudePortable() {
  const portableJson = {
    env: {
      ANTHROPIC_AUTH_TOKEN: "<age-encrypted in home/.secrets/claude.json.age>",
      ANTHROPIC_BASE_URL: "<age-encrypted in home/.secrets/claude.json.age>",
      ANTHROPIC_MODEL: "<age-encrypted in home/.secrets/claude.json.age>",
    },
    enabledPlugins: {
      "obsidian@obsidian-skills": true,
      "skill-creator@claude-plugins-official": true,
    },
    extraKnownMarketplaces: {
      "obsidian-skills": {
        source: {
          source: "github",
          repo: "kepano/obsidian-skills",
        },
      },
    },
    skipWebFetchPreflight: true,
    skipDangerousModePermissionPrompt: true,
    statusLine: {
      type: "command",
      command: "$HOME/.claude/statusline-command.sh",
    },
  };
  return JSON.stringify(portableJson, null, 2) + "\n";
}

function parseAgyPortable(modifyScript) {
  const scheme = (modifyScript.match(/"colorScheme":\s*"([^"]+)"/) || [])[1] || "tokyo night";
  const model = (modifyScript.match(/"model":\s*"([^"]+)"/) || [])[1] || "Gemini 4 Carbon (High)";
  const portableJson = {
    colorScheme: scheme,
    model,
    statusLine: {
      type: "command",
      command: "~/.gemini/antigravity-cli/statusline.sh",
    },
  };
  return {
    colorScheme: scheme,
    model,
    portableJson: JSON.stringify(portableJson, null, 2) + "\n",
  };
}

function main() {
  fs.rmSync(DIST_DIR, { recursive: true, force: true });
  ensureDir(DIST_DIR);
  ensureDir(RAW_DIR);

  const vimrc = readHome("dot_vimrc");
  const tmuxConf = readHome("dot_tmux.conf");
  const gitconfigTmpl = readHome("dot_gitconfig.tmpl");
  const claudeMd = readHome("dot_claude/CLAUDE.md");
  const claudeStatusline = readHome("dot_claude/executable_statusline-command.sh");
  const codexModify = readHome("dot_codex/modify_private_config.toml.tmpl");
  const agyStatusline = readHome("dot_gemini/antigravity-cli/executable_statusline.sh");
  const agyModify = readHome("dot_gemini/antigravity-cli/modify_private_settings.json.tmpl");
  const agyKeybindings = readHome("dot_gemini/antigravity-cli/private_keybindings.json");

  const vimMeta = parseVimHighlights(vimrc);
  const tmuxMeta = parseTmuxConfig(tmuxConf);
  const codexMeta = parseCodexPortable(codexModify);
  const claudeSettingsPublic = parseClaudePortable();
  const agyMeta = parseAgyPortable(agyModify);

  const rawFiles = [
    {
      id: "vimrc",
      tool: "vim",
      title: "Vim Configuration",
      targetPath: "~/.vimrc",
      rawPath: "raw/vim/vimrc",
      language: "vim",
      syncMode: "exact",
      content: vimrc,
    },
    {
      id: "tmux",
      tool: "tmux",
      title: "tmux Configuration",
      targetPath: "~/.tmux.conf",
      rawPath: "raw/tmux/tmux.conf",
      language: "bash",
      syncMode: "exact",
      content: tmuxConf,
    },
    {
      id: "gitconfig",
      tool: "git",
      title: "Git Configuration (Template)",
      targetPath: "~/.gitconfig",
      rawPath: "raw/git/gitconfig.tmpl",
      language: "ini",
      syncMode: "template",
      content: gitconfigTmpl,
    },
    {
      id: "claude-statusline",
      tool: "claude",
      title: "Claude Code Statusline Script",
      targetPath: "~/.claude/statusline-command.sh",
      rawPath: "raw/claude/statusline-command.sh",
      language: "bash",
      syncMode: "exact (executable)",
      content: claudeStatusline,
    },
    {
      id: "claude-settings",
      tool: "claude",
      title: "Claude Code Settings (Sanitized Public View)",
      targetPath: "~/.claude/settings.json",
      rawPath: "raw/claude/settings.public.json",
      language: "json",
      syncMode: "merge + age-encrypted env",
      content: claudeSettingsPublic,
    },
    {
      id: "claude-md",
      tool: "claude",
      title: "Claude Global Instructions",
      targetPath: "~/.claude/CLAUDE.md",
      rawPath: "raw/claude/CLAUDE.md",
      language: "markdown",
      syncMode: "exact",
      content: claudeMd,
    },
    {
      id: "codex-config",
      tool: "codex",
      title: "Codex CLI Portable Config",
      targetPath: "~/.codex/config.toml",
      rawPath: "raw/codex/config.portable.toml",
      language: "toml",
      syncMode: "surgical merge (preserves local projects/mcp)",
      content: codexMeta.portableToml,
    },
    {
      id: "agy-statusline",
      tool: "agy",
      title: "Antigravity CLI Statusline Script",
      targetPath: "~/.gemini/antigravity-cli/statusline.sh",
      rawPath: "raw/agy/statusline.sh",
      language: "python",
      syncMode: "exact (executable)",
      content: agyStatusline,
    },
    {
      id: "agy-settings",
      tool: "agy",
      title: "Antigravity CLI Settings",
      targetPath: "~/.gemini/antigravity-cli/settings.json",
      rawPath: "raw/agy/settings.portable.json",
      language: "json",
      syncMode: "merge (preserves trustedWorkspaces)",
      content: agyMeta.portableJson,
    },
    {
      id: "agy-keybindings",
      tool: "agy",
      title: "Antigravity CLI Keybindings",
      targetPath: "~/.gemini/antigravity-cli/keybindings.json",
      rawPath: "raw/agy/keybindings.json",
      language: "json",
      syncMode: "exact",
      content: agyKeybindings,
    },
  ];

  // Emit raw files
  for (const item of rawFiles) {
    const outPath = path.join(DIST_DIR, item.rawPath);
    ensureDir(path.dirname(outPath));
    fs.writeFileSync(outPath, item.content, "utf8");
  }

  // Emit manifest.json
  const manifest = {
    schemaVersion: 1,
    generatedAt: new Date().toISOString(),
    repo: `${GITHUB_USER}/${REPO_NAME}`,
    siteUrl: SITE_URL,
    chezmoiBootstrap: `sh -c "$(curl -fsLS get.chezmoi.io)" -- init --apply ${GITHUB_USER}/${REPO_NAME}`,
    secretsNotice:
      "3rd-party API credentials (Claude env) are encrypted with age inside home/.secrets/claude.json.age and are never exposed in this static site.",
    files: rawFiles.map(({ content, ...meta }) => ({
      ...meta,
      rawUrl: `${SITE_URL}/${meta.rawPath}`,
      bytes: Buffer.byteLength(content, "utf8"),
    })),
  };
  fs.writeFileSync(path.join(DIST_DIR, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n", "utf8");

  // Emit llms.txt for coding agents
  const llmsTxt = [
    `# ${REPO_NAME} — Dotfiles & Coding Agent Style Catalog`,
    ``,
    `> Cross-platform dotfiles for macOS, Ubuntu VPS, and Windows WSL.`,
    `> Primary sync method: chezmoi + age encryption.`,
    ``,
    `## Recommended Full Sync (chezmoi)`,
    `\`\`\``,
    manifest.chezmoiBootstrap,
    `\`\`\``,
    `To also decrypt private Claude API credentials, copy your age identity file to ~/.config/chezmoi/key.txt (chmod 600) before running \`chezmoi init --apply\`.`,
    ``,
    `## Public Raw Config Files (for selective apply by a coding agent)`,
    ...manifest.files.map(
      (f) => `- **${f.title}** -> \`${f.targetPath}\` (${f.syncMode}): ${f.rawUrl}`
    ),
    ``,
    `## Machine-Readable Index`,
    `- Manifest JSON: ${SITE_URL}/manifest.json`,
    ``,
  ].join("\n");
  fs.writeFileSync(path.join(DIST_DIR, "llms.txt"), llmsTxt, "utf8");

  // Run real statusline scripts at build time so previews always match live configs 1:1
  const livePreviews = renderLiveStatuslines(agyMeta.model);

  // Build app bundle data
  const siteData = {
    githubUser: GITHUB_USER,
    repoName: REPO_NAME,
    siteUrl: SITE_URL,
    generatedAt: manifest.generatedAt,
    vim: vimMeta,
    tmux: tmuxMeta,
    codex: { model: codexMeta.model, reasoning: codexMeta.reasoning, statusLine: codexMeta.statusLine },
    agy: { colorScheme: agyMeta.colorScheme, model: agyMeta.model, previewHtml: livePreviews.agyHtml },
    claude: { previewHtml: livePreviews.claudeHtml },
    files: rawFiles,
  };

  // Copy static assets and emit data.js directly (with cache-busting query params)
  const bust = Date.now().toString(36);
  const dataJs = `window.__STYLE_WEB_DATA__ = ${JSON.stringify(siteData)};\n`;
  const indexHtml = fs
    .readFileSync(path.join(SRC_DIR, "index.html"), "utf8")
    .replace("./styles.css", `./styles.css?v=${bust}`)
    .replace("./data.js", `./data.js?v=${bust}`)
    .replace("./app.js", `./app.js?v=${bust}`);

  fs.writeFileSync(path.join(DIST_DIR, "data.js"), dataJs, "utf8");
  fs.writeFileSync(path.join(DIST_DIR, "index.html"), indexHtml, "utf8");
  fs.copyFileSync(path.join(SRC_DIR, "styles.css"), path.join(DIST_DIR, "styles.css"));
  fs.copyFileSync(path.join(SRC_DIR, "app.js"), path.join(DIST_DIR, "app.js"));
  fs.writeFileSync(path.join(DIST_DIR, ".nojekyll"), "", "utf8");

  console.log(`Built style-web -> ${DIST_DIR} (${rawFiles.length} public config files exported)`);
}

main();
