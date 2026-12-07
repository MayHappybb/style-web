(function () {
  const data = window.__STYLE_WEB_DATA__;
  if (!data) return;

  const $ = (id) => document.getElementById(id);
  const esc = (s) =>
    String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);

  const slug = `${data.githubUser}/${data.repoName}`;
  $("repo-name").textContent = data.repoName;
  $("repo-link").href = `https://github.com/${slug}`;
  $("install-cmd").textContent = `sh -c "$(curl -fsLS get.chezmoi.io)" -- init --apply ${slug}`;
  $("updated").textContent = `Updated ${new Date(data.generatedAt).toLocaleDateString()}`;

  // ── Previews ──────────────────────────────────────────────────────────────
  const c = (cls, text) => `<span class="${cls}">${text}</span>`;
  const dot = c("dim", " · ");
  const cwd = c("blue", "~/coding/style-web");

  // agy statusline (two lines, mirrors statusline.sh)
  $("agy-preview").innerHTML =
    `<div>${c("cyan", "◉")} ${c("cyan b", esc(data.agy.model))}${dot}${c("green", "auto")}${dot}${cwd}${dot}${c("magenta", "⎇ main" + c("yellow", "*"))}</div>` +
    `<div>  ${c("dim", "ctx")} ${c("green", "━━━━")}${c("dim", "──────")} ${c("green b", "38.0%")} ${c("dim", "(380k/1.0M)")}` +
    `   carbon ${c("dim", "5h")} ${c("green b", "84%")} ${c("dim", "/ wk")} ${c("green b", "91%")}</div>`;

  // claude statusline
  $("claude-preview").innerHTML =
    `${cwd}${c("dim", " | ")}${c("cyan", "DeepSeek Flash")} ${c("magenta", "(max)")}${c("dim", " | ")}${c("green", "ctx: 72% rem")}`;

  // codex [tui].status_line
  const codexSeg = {
    "model-with-reasoning": c("cyan b", `${esc(data.codex.model)} (${esc(data.codex.reasoning)})`),
    "current-dir": cwd,
    "context-usage": c("green", "24% ctx"),
    "five-hour-limit": c("yellow", "5h 82%"),
    "weekly-limit": c("green", "wk 94%"),
    "context-window-size": c("dim", "256k win"),
    "used-tokens": c("magenta", "61.4k tok"),
  };
  $("codex-preview").innerHTML = data.codex.statusLine
    .map((s) => codexSeg[s] || esc(s))
    .join(dot);

  // tmux pane borders (colors parsed from tmux.conf; click a candidate or a pane)
  const stage = $("tmux-stage");
  const t = data.tmux;
  stage.style.setProperty("--active", t.activeHex);
  stage.style.setProperty("--inactive", t.inactiveHex);
  const panes = [...stage.querySelectorAll(".pane")];
  const renderPanes = () =>
    panes.forEach((p, i) => {
      p.querySelector(".pane-title").textContent =
        ` ${p.classList.contains("active") ? "ACTIVE " : ""}${i} ${p.dataset.cmd} `;
    });
  renderPanes();
  stage.addEventListener("click", (e) => {
    const pane = e.target.closest(".pane");
    if (!pane) return;
    panes.forEach((p) => p.classList.toggle("active", p === pane));
    renderPanes();
  });
  $("tmux-opts").innerHTML = t.candidates
    .map(
      (k) =>
        `<button type="button" class="swatch${k.active ? " on" : ""}" data-hex="${esc(k.hex)}" title="${esc(k.code)}">` +
        `<i style="background:${esc(k.hex)}"></i>${esc(k.label)}</button>`
    )
    .join("");
  $("tmux-opts").addEventListener("click", (e) => {
    const b = e.target.closest(".swatch");
    if (!b) return;
    stage.style.setProperty("--active", b.dataset.hex);
    $("tmux-opts").querySelectorAll(".swatch").forEach((x) => x.classList.toggle("on", x === b));
  });

  // vim (search highlight colors parsed from vimrc)
  const v = data.vim;
  const hl = (bg, fg, bold) =>
    `<span style="background:${esc(bg)};color:${esc(fg)}${bold ? ";font-weight:700" : ""}">config</span>`;
  const search = hl(v.searchBg, v.searchFg);
  const vimLines = [
    ["2", `${c("magenta", "def")} ${c("blue", "load_" + search)}(path: ${c("cyan", "str")}) -> ${c("cyan", "dict")}:`],
    ["1", `    ${c("dim", "# merge portable " + search + " without losing local state")}`],
    ["14", `    merged = merge(${hl(v.curSearchBg, v.curSearchFg, true)}, overrides)`, true],
    ["1", `    ${c("magenta", "return")} merged`],
  ];
  $("vim-preview").innerHTML =
    vimLines
      .map(([ln, html, cur]) => `<div class="vl${cur ? " cur" : ""}"><span class="ln">${ln}</span>${html}</div>`)
      .join("") +
    `<div class="vim-status"><span>/config</span><span>[3/3]  ts=${v.tabstop}  rnu  cul</span></div>`;

  // ── Files ─────────────────────────────────────────────────────────────────
  const groups = {};
  for (const f of data.files) (groups[f.tool] ||= []).push(f);

  $("files").innerHTML = Object.entries(groups)
    .map(
      ([tool, files]) => `
      <h3>${esc(tool)}</h3>
      ${files
        .map(
          (f) => `
        <details>
          <summary>
            <span class="path">${esc(f.targetPath)}</span>
            <span class="actions">
              <a href="./${esc(f.rawPath)}">raw</a>
              <button type="button" data-file="${esc(f.id)}">copy</button>
            </span>
          </summary>
          <pre>${esc(f.content)}</pre>
        </details>`
        )
        .join("")}`
    )
    .join("");

  async function copy(text, btn) {
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const ta = document.createElement("textarea");
      ta.value = text;
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      ta.remove();
    }
    const label = btn.textContent;
    btn.textContent = label === label.toLowerCase() ? "copied" : "Copied";
    setTimeout(() => (btn.textContent = label), 1200);
  }

  document.addEventListener("click", (e) => {
    const btn = e.target.closest("button");
    if (!btn) return;
    if (btn.dataset.copy) {
      copy($(btn.dataset.copy).textContent, btn);
    } else if (btn.dataset.file) {
      e.preventDefault(); // don't toggle the <details>
      const f = data.files.find((x) => x.id === btn.dataset.file);
      if (f) copy(f.content, btn);
    }
  });
})();
