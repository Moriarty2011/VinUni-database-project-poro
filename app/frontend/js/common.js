// Shared helpers, Hextech navigation, native <dialog> modal manager, and XSS-safe sortable tables.
// All database text is inserted via textContent so database values can never execute as HTML.

async function api(url, method = "GET", body) {
  const res = await fetch(url, {
    method,
    headers: method === "GET" ? {} : { "Content-Type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({ error: res.statusText }));
  if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
  return data;
}

const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];

function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(props || {})) {
    if (v === undefined || v === null) continue;
    if (k === "dataset") Object.assign(node.dataset, v);
    else if (k === "style" && typeof v === "object") Object.assign(node.style, v);
    else if (k.startsWith("on") && typeof v === "function") node[k] = v;
    else if (k in node) node[k] = v;
    else node.setAttribute(k, v);
  }
  for (const c of children.flat()) {
    if (c !== null && c !== undefined && c !== false) node.append(c);
  }
  return node;
}

function message(text, isError = false) {
  const box = $("#msg");
  if (!box) return;
  box.textContent = text || "";
  box.className = "msg" + (isError ? " error" : "");
  if (text) box.scrollIntoView({ block: "nearest", behavior: "smooth" });
}

window.addEventListener("unhandledrejection", (e) => {
  if (e.reason?.message) message(e.reason.message, true);
});

const title = (k) =>
  String(k)
    .replace(/_pct$/, " %")
    .replace(/_min$/, " (min)")
    .replace(/^avg_/, "Avg ")
    .replaceAll("_", " ")
    .replace(/\b\w/g, (m) => m.toUpperCase());

const fill = (select, items, value, label, blank) => {
  if (!select) return;
  select.replaceChildren(
    ...(blank === undefined ? [] : [new Option(blank, "")]),
    ...items.map((i) => new Option(label(i), value(i)))
  );
};

// Sortable table with custom renderers.
// options: { onRow(row), actions(row) -> Node[], onSort(col), hide: string[], columns: string[],
//            labels: { col: string }, render: { col: (val, row) => Node|string }, emptyText: string,
//            sortCol, sortDir }
function table(target, rows, options = {}) {
  if (!target) return;
  if (!rows || !rows.length) {
    target.replaceChildren(
      el("div", { className: "empty-state" },
        el("p", { className: "empty-title", textContent: options.emptyText || "No records match the current filters." }),
        el("p", { className: "note", textContent: "Try widening the tournament year, stage, or search filters." }))
    );
    return;
  }

  const hidden = new Set(options.hide || []);
  const cols = (options.columns || Object.keys(rows[0])).filter((c) => !hidden.has(c));

  let activeCol = options.sortCol || target.dataset.sortCol || null;
  let activeDir = options.sortDir || target.dataset.sortDir || "desc";

  const sortBy = (col) => {
    if (options.onSort) return options.onSort(col);
    const dir = activeCol === col && activeDir === "desc" ? "asc" : "desc";
    activeCol = col;
    activeDir = dir;
    target.dataset.sortCol = col;
    target.dataset.sortDir = dir;
    const mult = dir === "asc" ? 1 : -1;
    const sorted = [...rows].sort((a, b) => {
      const av = a[col], bv = b[col];
      if (av == null && bv == null) return 0;
      if (av == null) return 1;
      if (bv == null) return -1;
      if (typeof av === "number" && typeof bv === "number") return mult * (av - bv);
      return mult * String(av).localeCompare(String(bv), undefined, { numeric: true });
    });
    draw(sorted);
  };

  function draw(data) {
    const headCells = cols.map((c) => {
      const label = (options.labels && options.labels[c]) || title(c);
      const isSorted = activeCol === c;
      const th = el("th", {
        className: isSorted ? `sorted sorted-${activeDir}` : "",
        onclick: () => sortBy(c),
      }, el("span", { textContent: label }),
         el("span", { className: "sort-arrow", textContent: isSorted ? (activeDir === "asc" ? " ▲" : " ▼") : "" }));
      return th;
    });
    if (options.actions) headCells.push(el("th", { textContent: "Actions", className: "no-sort" }));

    const bodyRows = data.map((row) => {
      const cells = cols.map((c) => {
        const renderer = options.render && options.render[c];
        const td = el("td");
        if (renderer) {
          const out = renderer(row[c], row);
          if (out instanceof Node) td.append(out);
          else td.textContent = out ?? "–";
        } else {
          td.textContent = row[c] ?? "–";
        }
        return td;
      });
      if (options.actions) {
        cells.push(el("td", { className: "actions-cell" }, ...options.actions(row)));
      }
      const tr = el("tr", {}, ...cells);
      if (options.onRow) {
        tr.className = "click";
        tr.tabIndex = 0;
        tr.onclick = (e) => {
          if (e.target.closest("button, a, input, select, label")) return;
          options.onRow(row);
        };
        tr.onkeydown = (e) => {
          if (e.key === "Enter" || e.key === " ") {
            e.preventDefault();
            options.onRow(row);
          }
        };
      }
      return tr;
    });

    target.replaceChildren(
      el("table", { className: "hex-table" },
        el("thead", {}, el("tr", {}, ...headCells)),
        el("tbody", {}, ...bodyRows))
    );
  }
  draw(rows);
}

function downloadCsv(name, rows) {
  if (!rows?.length) return;
  const cell = (v) => {
    let s = String(v ?? "");
    if (typeof v === "string" && /^[=+\-@]/.test(s)) s = "'" + s;
    return `"${s.replaceAll('"', '""')}"`;
  };
  const cols = Object.keys(rows[0]);
  const text = [cols.join(","), ...rows.map((r) => cols.map((c) => cell(r[c])).join(","))].join("\r\n");
  const a = el("a", { href: URL.createObjectURL(new Blob([text], { type: "text/csv" })), download: name });
  a.click();
  URL.revokeObjectURL(a.href);
}

// ---------- Shared Native <dialog> Modal Manager ----------
let _modalDialog = null;
function ensureModal() {
  if (_modalDialog) return _modalDialog;
  const closeBtn = el("button", {
    type: "button",
    className: "modal-close",
    "aria-label": "Close modal",
    textContent: "✕",
    onclick: () => _modalDialog.close(),
  });
  const header = el("div", { className: "modal-head" },
    el("div", { id: "hex-modal-title", className: "modal-title-wrap" }),
    closeBtn);
  const body = el("div", { id: "hex-modal-body", className: "modal-body" });
  const shell = el("div", { className: "modal-shell" }, header, body);
  _modalDialog = el("dialog", { id: "hex-modal", className: "hex-modal" }, shell);
  _modalDialog.addEventListener("click", (e) => {
    if (e.target === _modalDialog) _modalDialog.close();
  });
  document.body.append(_modalDialog);
  return _modalDialog;
}

function openModal(titleContent, bodyContent, extraClass = "") {
  const dlg = ensureModal();
  dlg.className = "hex-modal" + (extraClass ? " " + extraClass : "");
  const titleEl = $("#hex-modal-title", dlg);
  const bodyEl = $("#hex-modal-body", dlg);
  titleEl.replaceChildren(...(Array.isArray(titleContent) ? titleContent : [titleContent]));
  bodyEl.replaceChildren(...(Array.isArray(bodyContent) ? bodyContent : [bodyContent]));
  if (!dlg.open) dlg.showModal();
  bodyEl.scrollTop = 0;
  return dlg;
}

function closeModal() {
  if (_modalDialog && _modalDialog.open) _modalDialog.close();
}

// ---------- Consistent Hextech Broadcast Navigation ----------
function initNav(activePage) {
  const header = document.querySelector("header");
  if (!header) return;

  const links = [
    { id: "index",   href: "index.html",   label: "Worlds Hub" },
    { id: "matches", href: "matches.html", label: "Matches & Bracket" },
    { id: "charts",  href: "charts.html",  label: "Meta & Draft Lab" },
    { id: "admin",   href: "admin.html",   label: "Admin", domId: "login-link" },
  ];

  const brand = el("a", { href: "index.html", className: "brand" },
    typeof poroCrestSvg === "function" ? poroCrestSvg("brand-crest") : null,
    el("span", { className: "brand-text" },
      el("strong", { textContent: "PORO WORLDS" }),
      el("small", { textContent: "LoL Esports Analytics · 2024–2026" })));

  const nav = el("nav", { className: "main-nav", "aria-label": "Main navigation" },
    ...links.map((l) => {
      const a = el("a", {
        href: l.href,
        className: "nav-link" + (activePage === l.id ? " active" : ""),
        textContent: l.label,
      });
      if (l.domId) a.id = l.domId;
      return a;
    }));

  header.className = "site-header";
  header.replaceChildren(el("div", { className: "header-inner" }, brand, nav));

  api("/api/me")
    .then((me) => {
      const a = $("#login-link");
      if (a && me.username) {
        a.textContent = `Admin · ${me.username}`;
        a.classList.add("is-authed");
      }
    })
    .catch(() => {});
}

// Apply dark Hextech defaults to Chart.js whenever loaded
function configureChartDefaults() {
  if (!window.Chart) return;
  Chart.defaults.color = "#A09B8C";
  Chart.defaults.borderColor = "rgba(200, 155, 60, 0.14)";
  Chart.defaults.font.family = "'Inter', system-ui, -apple-system, sans-serif";
  Chart.defaults.plugins.tooltip.backgroundColor = "rgba(9, 20, 40, 0.96)";
  Chart.defaults.plugins.tooltip.titleColor = "#F0E6D2";
  Chart.defaults.plugins.tooltip.bodyColor = "#CDBE91";
  Chart.defaults.plugins.tooltip.borderColor = "rgba(200, 155, 60, 0.55)";
  Chart.defaults.plugins.tooltip.borderWidth = 1;
  Chart.defaults.plugins.tooltip.padding = 10;
  Chart.defaults.plugins.tooltip.cornerRadius = 6;
}
