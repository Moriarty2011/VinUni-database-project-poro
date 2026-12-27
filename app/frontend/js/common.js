// Shared helpers. All data is written with textContent, so database text can never run as HTML.
async function api(url, method = "GET", body) {
  const res = await fetch(url, {
    method,
    headers: method === "GET" ? {} : { "Content-Type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({ error: res.statusText }));
  if (!res.ok) throw new Error(data.error);
  return data;
}
const $ = (s) => document.querySelector(s);
function el(tag, props = {}, ...children) {
  const node = Object.assign(document.createElement(tag), props);
  node.append(...children.filter((c) => c !== null && c !== undefined));
  return node;
}
function message(text, isError = false) {
  const box = $("#msg");
  box.textContent = text;
  box.className = "msg" + (isError ? " error" : "");
  if (text) box.scrollIntoView({ block: "nearest" });
}
window.addEventListener("unhandledrejection", (e) => message(e.reason.message, true));
const title = (k) => k.replace(/_pct$/, " %").replaceAll("_", " ");
const fill = (select, items, value, label, blank) => {
  select.replaceChildren(...(blank === undefined ? [] : [new Option(blank, "")]),
    ...items.map((i) => new Option(label(i), value(i))));
};

// Sortable table. options: onRow(row), actions(row) -> nodes, onSort(column), hide: [columns]
function table(target, rows, options = {}) {
  if (!rows.length) return target.replaceChildren(el("p", { className: "note", textContent: "No rows match these filters." }));
  const cols = Object.keys(rows[0]).filter((c) => !(options.hide || []).includes(c));
  const sortBy = (col) => {
    if (options.onSort) return options.onSort(col);
    const dir = target.sorted === col ? -1 : 1;
    target.sorted = dir === 1 ? col : null;
    const sorted = [...rows].sort((a, b) =>
      dir * (typeof a[col] === "number" && typeof b[col] === "number"
        ? a[col] - b[col] : String(a[col] ?? "").localeCompare(String(b[col] ?? ""))));
    draw(sorted);
  };
  function draw(data) {
    const head = el("tr", {}, ...cols.map((c) => el("th", { textContent: title(c), onclick: () => sortBy(c) })),
      options.actions ? el("th") : null);
    const body = data.map((row) => {
      const tr = el("tr", {}, ...cols.map((c) => el("td", { textContent: row[c] ?? "–" })),
        options.actions ? el("td", {}, ...options.actions(row)) : null);
      if (options.onRow) { tr.className = "click"; tr.onclick = () => options.onRow(row); }
      return tr;
    });
    target.replaceChildren(el("table", {}, el("thead", {}, head), el("tbody", {}, ...body)));
  }
  draw(rows);
}

function downloadCsv(name, rows) {
  if (!rows?.length) return;
  // Prefix formula-like text so a spreadsheet does not execute it.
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

api("/api/me").then((me) => { const a = $("#login-link"); if (a && me.username) a.textContent = `Admin (${me.username})`; });
