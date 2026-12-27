// Meta Evolution & Interactive Draft Lab (charts.html)

initNav("charts");
configureChartDefaults();

const YEAR_COLORS = { 2024: "#1E90FF", 2025: "#0AC8B9", 2026: "#C89B3C" };
const charts = {};
let trends = null;
let metaInsights = null;
let allChampions = [];
let selectedChamp = null; // { champion_id, champion_name, primary_class, damage_type }
let synergyRows = [];
let matchupRows = [];
let labTicket = 0;

function drawChart(id, config) {
  if (!window.Chart) {
    message("Chart.js did not load (check your internet connection). Tables & Draft Lab still work.", true);
    return;
  }
  charts[id]?.destroy();
  charts[id] = new Chart($("#" + id), config);
}

const baseOpts = (extra = {}) => ({
  maintainAspectRatio: false,
  plugins: {
    legend: { display: true, position: "bottom", labels: { boxWidth: 12, padding: 14 } },
    ...(extra.plugins || {}),
  },
  datasets: { bar: { borderRadius: 5, borderWidth: 1, borderColor: "rgba(9, 20, 40, 0.8)" } },
  scales: {
    ...(extra.scales || {}),
    x: { grid: { display: false }, ...(extra.scales?.x || {}) },
    y: { grid: { color: "rgba(200, 155, 60, 0.12)" }, ...(extra.scales?.y || {}) },
  },
  ...Object.fromEntries(Object.entries(extra).filter(([k]) => !["plugins", "scales"].includes(k))),
});

function renderDiversityCards() {
  const divs = metaInsights?.diversity || [];
  $("#diversity-cards").replaceChildren(
    ...divs.map((d) =>
      el("div", { className: "kpi-card", style: { gap: "6px" } },
        el("div", { className: "edition-head" },
          el("span", { className: "edition-title", textContent: `Worlds ${d.year}` }),
          draftModeBadge(d.draft_mode)),
        el("div", { className: "team-card-stats" },
          el("div", { className: "mini-stat" },
            el("strong", { style: { color: "var(--hex)" }, textContent: String(d.unique_champs_tournament) }),
            el("span", { textContent: "Unique Champs" })),
          el("div", { className: "mini-stat" },
            el("strong", { style: { color: "var(--gold-bright)" }, textContent: String(d.avg_unique_champs_bo3_bo5 ?? "–") }),
            el("span", { textContent: "Avg / Bo3–5" })),
          el("div", { className: "mini-stat" },
            el("strong", { className: d.total_intra_series_repeats === 0 ? "val-good" : "val-low", textContent: String(d.total_intra_series_repeats) }),
            el("span", { textContent: "Series Repeats" }))),
        el("div", { className: "note", textContent: `Patch ${d.patch_version} · ${d.completed_games} games · Repeat rate ${d.repeat_pick_rate_pct ?? 0}%` })))
  );
}

function drawSideBias() {
  const rows = metaInsights?.side_bias || [];
  drawChart("side-bias", {
    type: "bar",
    data: {
      labels: rows.map((r) => `${r.year} ${r.stage_name}`),
      datasets: [
        { label: "Blue Side WR %", backgroundColor: "#1E90FF", data: rows.map((r) => r.blue_win_rate_pct) },
        { label: "Red Side WR %", backgroundColor: "#E84057", data: rows.map((r) => r.red_win_rate_pct) },
      ],
    },
    options: baseOpts({
      scales: { y: { beginAtZero: true, max: 100, ticks: { callback: (v) => v + "%" } } },
    }),
  });
}

function drawDelta() {
  if (!trends) return;
  const from = +$("#from").value;
  const to = +$("#to").value;
  const data = trends.champions
    .map((c) => {
      const a = c.years.find((y) => y.year === from);
      const b = c.years.find((y) => y.year === to);
      return a && b && a.picks >= 5 && b.picks >= 5
        ? { id: c.champion_id, name: c.champion_name, value: +(b.win_rate_pct - a.win_rate_pct).toFixed(2) }
        : null;
    })
    .filter(Boolean)
    .sort((a, b) => b.value - a.value);

  drawChart("delta", {
    type: "bar",
    data: {
      labels: data.map((d) => d.name),
      datasets: [{
        label: `${to} minus ${from} (pp)`,
        data: data.map((d) => d.value),
        backgroundColor: data.map((d) => (d.value >= 0 ? "#0AC8B9" : "#E84057")),
      }],
    },
    options: baseOpts({
      indexAxis: "y",
      plugins: { legend: { display: false } },
      onClick: (_, elements) => {
        if (elements.length) openChampionModal(data[elements[0].index].id);
      },
    }),
  });
}

async function loadTrends() {
  trends = await api(`/api/stats/trends?top=${$("#top").value}`);
  const years = trends.editions.map((e) => e.year);

  drawChart("presence", {
    type: "bar",
    data: {
      labels: trends.champions.map((c) => c.champion_name),
      datasets: years.map((year, i) => ({
        label: `Worlds ${year}`,
        backgroundColor: YEAR_COLORS[year] || "#a78bfa",
        data: trends.champions.map((c) => c.years[i].presence_pct),
      })),
    },
    options: baseOpts({
      scales: { y: { beginAtZero: true, max: 100, ticks: { callback: (v) => v + "%" } } },
      onClick: (_, elements) => {
        if (elements.length) openChampionModal(trends.champions[elements[0].index].champion_id);
      },
    }),
  });

  const divByYear = Object.fromEntries((metaInsights?.diversity || []).map((d) => [d.year, d]));
  drawChart("duration", {
    type: "bar",
    data: {
      labels: trends.editions.map((e) => `${e.year} (${e.patch_version})`),
      datasets: [
        {
          label: "Avg Game Length (min)",
          backgroundColor: "#C89B3C",
          maxBarThickness: 54,
          yAxisID: "y",
          data: trends.editions.map((e) => e.avg_duration_min),
        },
        {
          type: "line",
          label: "Unique Champions Picked",
          borderColor: "#0AC8B9",
          backgroundColor: "rgba(10, 200, 185, 0.25)",
          borderWidth: 2.5,
          pointRadius: 5,
          yAxisID: "y1",
          data: trends.editions.map((e) => divByYear[e.year]?.unique_champs_tournament ?? null),
        },
      ],
    },
    options: baseOpts({
      scales: {
        y: { beginAtZero: true, position: "left", title: { display: true, text: "Minutes" } },
        y1: { beginAtZero: true, position: "right", grid: { drawOnChartArea: false }, title: { display: true, text: "Unique Champs" } },
      },
    }),
  });

  const flat = trends.champions.flatMap((c) =>
    c.years.map((y) => ({ champion_id: c.champion_id, champion: c.champion_name, ...y }))
  );
  table($("#trend-table"), flat, {
    hide: ["champion_id"],
    labels: { champion: "Champion", year: "Year", picks: "Picks", bans: "Bans", presence_pct: "Presence", win_rate_pct: "Win Rate" },
    render: {
      champion: (v) => champChip(v, "", "xs"),
      presence_pct: (v, r) => presenceBar(v, r.picks, r.bans),
      win_rate_pct: (v) => (v == null ? "–" : wrBar(v)),
    },
    onRow: (r) => openChampionModal(r.champion_id, { year: r.year }),
  });

  drawDelta();
}

// ---------- Interactive Draft Companion ----------
function renderPicker() {
  const q = ($("#picker-search").value || "").trim().toLowerCase();
  const list = q ? allChampions.filter((c) => c.champion_name.toLowerCase().includes(q)) : allChampions;
  $("#champ-picker").replaceChildren(
    ...list.map((c) => {
      const active = selectedChamp && selectedChamp.champion_id === c.champion_id;
      return el("button", {
        type: "button",
        className: "picker-tile" + (active ? " active" : ""),
        title: `${c.champion_name} (${c.primary_class} · ${c.damage_type})`,
        onclick: () => {
          selectedChamp = active ? null : c;
          renderPicker();
          refreshDraftLab();
        },
      },
        champAvatar(c.champion_name, "sm"),
        el("span", { textContent: c.champion_name }));
    })
  );
}

async function refreshDraftLab() {
  const form = $("#lab-controls");
  const f = form.elements;
  $("#min-games-out").textContent = f.min_games.value;
  const ticket = ++labTicket;

  // Update selected champion callout banner
  const banner = $("#lab-selected-banner");
  if (selectedChamp) {
    banner.hidden = false;
    banner.replaceChildren(
      el("div", { style: { display: "flex", alignItems: "center", gap: "10px" } },
        champAvatar(selectedChamp.champion_name, "sm"),
        el("div", {},
          el("strong", { style: { color: "var(--gold-bright)" }, textContent: `Drafting around ${selectedChamp.champion_name}` }),
          el("div", { className: "note", textContent: `${selectedChamp.primary_class} · Showing best teammate synergies & direct lane matchups` }))),
      el("div", { style: { display: "flex", gap: "8px" } },
        el("button", { type: "button", className: "hex-btn", textContent: "Full Profile", onclick: () => openChampionModal(selectedChamp.champion_id, f.year.value ? { year: f.year.value } : {}) }),
        el("button", { type: "button", textContent: "Clear", onclick: () => { selectedChamp = null; renderPicker(); refreshDraftLab(); } }))
    );
  } else {
    banner.hidden = true;
  }

  const synP = new URLSearchParams();
  if (f.year.value) synP.set("year", f.year.value);
  if (f.pair.value) synP.set("pair", f.pair.value);
  if (selectedChamp) synP.set("champion", selectedChamp.champion_id);
  synP.set("min_games", f.min_games.value);

  const muP = new URLSearchParams();
  if (f.year.value) muP.set("year", f.year.value);
  if (f.position.value) muP.set("position", f.position.value);
  if (selectedChamp) muP.set("champion", selectedChamp.champion_id);
  muP.set("min_games", f.min_games.value);

  const [synData, muData] = await Promise.all([
    api(`/api/stats/synergy?${synP}`),
    api(`/api/stats/matchups?${muP}`),
  ]);
  if (ticket !== labTicket) return;

  synergyRows = synData.rows;
  matchupRows = muData.rows;

  const synBox = $("#synergy-cards");
  if (!synergyRows.length) {
    synBox.replaceChildren(el("p", { className: "note", textContent: "No teammate duos meet this minimum game threshold. Try lowering Min Games or switching Synergy Pair to 'Any Two Teammates'." }));
  } else {
    synBox.replaceChildren(
      ...synergyRows.slice(0, 10).map((r) =>
        el("div", {
          className: "rec-card",
          onclick: () => openChampionModal(selectedChamp && r.champ1_id === selectedChamp.champion_id ? r.champ2_id : r.champ1_id, f.year.value ? { year: f.year.value } : {}),
        },
          el("div", { style: { display: "flex", alignItems: "center", gap: "8px", minWidth: 0 } },
            champAvatar(r.champ1_name, "sm"),
            el("span", { style: { color: "var(--gold)", fontWeight: 700 }, textContent: "+" }),
            champAvatar(r.champ2_name, "sm"),
            el("div", { className: "entity-label" },
              el("strong", { textContent: `${r.champ1_name} + ${r.champ2_name}` }),
              el("small", { textContent: `Worlds ${r.year} · ${r.games_together}G · Duo KDA ${r.combined_kda_ratio}` }))),
          wrBar(r.win_rate_pct, r.wins, r.games_together)))
    );
  }

  const muBox = $("#matchup-cards");
  if (!matchupRows.length) {
    muBox.replaceChildren(el("p", { className: "note", textContent: "No lane matchups meet this minimum game threshold. Try lowering Min Games or setting Lane to All." }));
  } else {
    muBox.replaceChildren(
      ...matchupRows.slice(0, 10).map((r) => {
        const gDiff = Number(r.avg_gold_diff) || 0;
        return el("div", {
          className: "rec-card",
          onclick: () => openChampionModal(r.opponent_champ_id, f.year.value ? { year: f.year.value } : {}),
        },
          el("div", { style: { display: "flex", alignItems: "center", gap: "8px", minWidth: 0 } },
            roleBadge(r.position, false),
            champAvatar(r.champ_name, "sm"),
            el("span", { className: "muted", textContent: "vs" }),
            champAvatar(r.opponent_champ_name, "sm"),
            el("div", { className: "entity-label" },
              el("strong", { textContent: `${r.champ_name} vs ${r.opponent_champ_name}` }),
              el("small", { textContent: `Worlds ${r.year} · Gold ${gDiff >= 0 ? "+" : ""}${gDiff} · CS ${r.avg_cs_diff >= 0 ? "+" : ""}${r.avg_cs_diff}` }))),
          wrBar(r.win_rate_pct, r.wins, r.games_played));
      })
    );
  }
}

(async () => {
  const [o, insights] = await Promise.all([api("/api/stats/options"), api("/api/stats/meta-insights")]);
  metaInsights = insights;
  allChampions = o.champions;
  const years = o.tournaments.map((t) => t.year);

  const f = $("#lab-controls").elements;
  fill(f.year, years, (y) => y, (y) => `Worlds ${y}`, "All Years");
  fill(f.position, o.positions, (s) => s, (s) => ROLE_LABELS[s] || s, "All Lanes");
  fill($("#from"), years, (y) => y, (y) => `Worlds ${y}`);
  fill($("#to"), years, (y) => y, (y) => `Worlds ${y}`);
  $("#from").value = years[0];
  $("#to").value = years.at(-1);

  $("#from").onchange = $("#to").onchange = drawDelta;
  $("#top").onchange = loadTrends;
  $("#picker-search").oninput = renderPicker;
  $("#picker-clear").onclick = () => {
    selectedChamp = null;
    $("#picker-search").value = "";
    renderPicker();
    refreshDraftLab();
  };
  $("#lab-controls").oninput = refreshDraftLab;
  $("#synergy-csv").onclick = () => downloadCsv("poro_worlds_synergy.csv", synergyRows);
  $("#matchup-csv").onclick = () => downloadCsv("poro_worlds_matchups.csv", matchupRows);

  renderDiversityCards();
  drawSideBias();
  renderPicker();
  await Promise.all([loadTrends(), refreshDraftLab()]);
})();
