const COLORS = { 2024: "#2a78d6", 2025: "#1baf7a", 2026: "#eda100" }; // colour follows the year
const charts = {};
let trends, synergyRows = [], matchupRows = [];

function draw(id, config) {
  if (!window.Chart) return message("Chart.js did not load (check your internet connection). The tables still work.", true);
  charts[id]?.destroy();
  charts[id] = new Chart($("#" + id), config);
}
const base = (extra = {}) => ({
  maintainAspectRatio: false,
  plugins: { legend: { display: true, position: "bottom" } },
  datasets: { bar: { borderRadius: 4, borderWidth: 1, borderColor: "#fcfcfb" } },
  ...extra,
});

function drawDelta() {
  const [from, to] = [+$("#from").value, +$("#to").value];
  const data = trends.champions.map((c) => {
    const a = c.years.find((y) => y.year === from), b = c.years.find((y) => y.year === to);
    return a.picks >= 5 && b.picks >= 5 ? { name: c.champion_name, value: +(b.win_rate_pct - a.win_rate_pct).toFixed(2) } : null;
  }).filter(Boolean);
  draw("delta", {
    type: "bar",
    data: { labels: data.map((d) => d.name), datasets: [{ label: `${to} minus ${from}`, data: data.map((d) => d.value),
      backgroundColor: data.map((d) => (d.value >= 0 ? "#2a78d6" : "#e34948")) }] },
    options: base({ indexAxis: "y", plugins: { legend: { display: false } } }),
  });
}

async function loadTrends() {
  trends = await api(`/api/stats/trends?top=${$("#top").value}`);
  const years = trends.editions.map((e) => e.year);
  draw("presence", {
    type: "bar",
    data: { labels: trends.champions.map((c) => c.champion_name),
      datasets: years.map((year, i) => ({ label: String(year), backgroundColor: COLORS[year] || "#4a3aa7",
        data: trends.champions.map((c) => c.years[i].presence_pct) })) },
    options: base({ scales: { y: { beginAtZero: true } } }),
  });
  draw("duration", {
    type: "bar",
    data: { labels: trends.editions.map((e) => `${e.year} (patch ${e.patch_version})`),
      datasets: [{ label: "Minutes", backgroundColor: "#2a78d6", maxBarThickness: 60,
        data: trends.editions.map((e) => e.avg_duration_min) }] },
    options: base({ plugins: { legend: { display: false } }, scales: { y: { beginAtZero: true } } }),
  });
  table($("#trend-table"), trends.champions.flatMap((c) => c.years.map((y) => ({ champion: c.champion_name, ...y }))));
  drawDelta();
}

function bindExplorer(formId, url, target, store) {
  const form = $(formId);
  let latest = 0;
  const load = async () => {
    form.querySelector("output").textContent = form.elements.min_games.value;
    const ticket = ++latest;
    const p = new URLSearchParams([...new FormData(form)].filter(([, v]) => v));
    const { rows } = await api(`${url}?${p}`);
    if (ticket !== latest) return;
    store(rows);
    table($(target), rows);
  };
  form.oninput = load;
  load();
}

(async () => {
  const o = await api("/api/stats/options");
  const years = o.tournaments.map((t) => t.year);
  for (const id of ["#synergy-form", "#matchup-form"]) {
    const f = $(id).elements;
    fill(f.year, years, (y) => y, (y) => y, "All");
    fill(f.champion, o.champions, (c) => c.champion_id, (c) => c.champion_name, "All");
  }
  fill($("#matchup-form").elements.position, o.positions, (s) => s, (s) => s, "All");
  fill($("#from"), years, (y) => y, (y) => y);
  fill($("#to"), years, (y) => y, (y) => y);
  $("#from").value = years[0];
  $("#to").value = years.at(-1);
  $("#from").onchange = $("#to").onchange = drawDelta;
  $("#top").onchange = loadTrends;
  $("#synergy-csv").onclick = () => downloadCsv("synergy.csv", synergyRows);
  $("#matchup-csv").onclick = () => downloadCsv("matchups.csv", matchupRows);
  bindExplorer("#synergy-form", "/api/stats/synergy", "#synergy", (r) => (synergyRows = r));
  bindExplorer("#matchup-form", "/api/stats/matchups", "#matchups", (r) => (matchupRows = r));
  await loadTrends();
})();
