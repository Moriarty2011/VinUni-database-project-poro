// Worlds Hub (index.html): Hero KPIs, Edition Switcher, Visual Tier List, Team Cards & Player Radar Comparison

initNav("index");

const form = $("#filters");
let tab = "champions";
let rows = [];
let latest = 0;
let teamViewMode = "cards";
const compareMap = new Map(); // player_id -> { player_id, ign, team_tag }

const NOTES = {
  champions: "Completed games only · Click any champion row to inspect yearly trends, top pros, duo synergies, and lane counters.",
  teams: "Series & game records across Worlds · Click any team card or row to open its full Team Hub (roster, signature picks, and match series).",
  players: "Completed games only · Click a player for a 5-Axis Radar Scouting Report, or pick any 2 players to compare head-to-head.",
};

const currentFilters = () => Object.fromEntries([...new FormData(form)].filter(([, v]) => v));
const params = () => new URLSearchParams(currentFilters());

function renderLanePills() {
  const container = $("#lane-pills");
  const cur = form.elements.position.value;
  const lanes = ["", ...ROLE_ORDER];
  container.replaceChildren(
    ...lanes.map((lane) => {
      const btn = el("button", {
        type: "button",
        className: "lane-btn" + (cur === lane ? " active" : ""),
        onclick: () => {
          form.elements.position.value = lane;
          renderLanePills();
          refresh();
        },
      });
      if (lane && ROLE_SVG_PATHS[lane]) btn.append(svgEl(ROLE_SVG_PATHS[lane], "role-ico"));
      btn.append(document.createTextNode(lane ? ROLE_LABELS[lane] : "All Lanes"));
      return btn;
    })
  );
}

function syncEditionHighlight() {
  const yr = form.elements.year.value;
  $$("#edition-grid .edition-card").forEach((card) => {
    card.classList.toggle("active", (card.dataset.year || "") === yr);
  });
}

async function loadOverview() {
  const data = await api("/api/stats/overview");
  const t = data.totals;
  const kpis = [
    { val: formatNumber(t.completed_games), label: "Completed Games" },
    { val: formatNumber(t.total_series), label: "Match Series" },
    { val: formatNumber(t.unique_champions), label: "Champions Picked" },
    { val: formatNumber(t.total_teams), label: "Worlds Teams" },
    { val: formatNumber(t.total_players), label: "Pro Players" },
  ];
  $("#kpi-strip").replaceChildren(
    ...kpis.map((k) =>
      el("div", { className: "kpi-card" },
        el("span", { className: "kpi-val", textContent: k.val }),
        el("span", { className: "kpi-label", textContent: k.label })))
  );

  // Edition switcher cards ("All Worlds" + 2024, 2025, 2026)
  const allCard = el("button", {
    type: "button",
    className: "edition-card active",
    dataset: { year: "" },
    onclick: () => {
      form.elements.year.value = "";
      form.elements.patch.value = "";
      syncEditionHighlight();
      refresh();
    },
  },
    el("div", { className: "edition-head" },
      el("span", { className: "edition-title", textContent: "All Worlds (2024–2026)" }),
      el("span", { className: "mode-pill mode-standard", textContent: "3 EDITIONS" })),
    el("div", { className: "edition-meta" },
      el("span", { textContent: `${t.completed_games} Games` }),
      el("span", { textContent: `${t.total_series} Series` }),
      el("span", { textContent: `${t.unique_champions} Champions` })),
    el("div", { className: "edition-winner" },
      el("span", { className: "crown-tag", textContent: "Combined Dataset" }),
      el("span", { className: "muted", textContent: "Click an edition to filter" })));

  const edCards = data.editions.map((e) =>
    el("button", {
      type: "button",
      className: "edition-card",
      dataset: { year: String(e.year) },
      onclick: () => {
        form.elements.year.value = String(e.year);
        form.elements.patch.value = "";
        syncEditionHighlight();
        refresh();
      },
    },
      el("div", { className: "edition-head" },
        el("span", { className: "edition-title", textContent: e.name }),
        draftModeBadge(e.draft_mode)),
      el("div", { className: "edition-meta" },
        el("span", { textContent: `Patch ${e.patch_version}` }),
        el("span", { textContent: `${e.completed_games} Games` }),
        el("span", { textContent: `${e.unique_champions} Champs` }),
        el("span", { textContent: `${e.host_region}` })),
      e.champion_team
        ? el("div", { className: "edition-winner" },
            teamLogoNode(e.champion_team.team_tag, e.champion_team.team_name, e.champion_team.region, "xs"),
            el("span", { className: "crown-tag", textContent: "Champion:" }),
            el("strong", { style: { color: "var(--gold-bright)" }, textContent: e.champion_team.team_name }))
        : el("div", { className: "edition-winner" }, el("span", { className: "muted", textContent: "In progress" })))
  );

  $("#edition-grid").replaceChildren(allCard, ...edCards);
}

function updateCompareDock() {
  const dock = $("#compare-dock");
  dock.hidden = tab !== "players" || compareMap.size === 0;
  const slots = $("#compare-slots");
  slots.replaceChildren(
    ...[...compareMap.values()].map((p) =>
      el("span", { className: "compare-slot" },
        teamLogoNode(p.team_tag, "", "", "xs"),
        el("strong", { textContent: p.ign }),
        el("button", {
          type: "button",
          style: { padding: "0 5px", border: 0, background: "transparent", color: "var(--muted)" },
          textContent: "✕",
          onclick: () => {
            compareMap.delete(p.player_id);
            updateCompareDock();
            renderBoard();
          },
        })))
  );
  const go = $("#compare-go");
  go.disabled = compareMap.size < 2;
  go.textContent = compareMap.size === 2 ? "Compare Radar (2/2)" : `Select 1 more (${compareMap.size}/2)`;
}

function toggleCompare(row) {
  if (compareMap.has(row.player_id)) {
    compareMap.delete(row.player_id);
  } else {
    if (compareMap.size >= 2) {
      const firstKey = compareMap.keys().next().value;
      compareMap.delete(firstKey);
    }
    compareMap.set(row.player_id, { player_id: row.player_id, ign: row.ign, team_tag: row.team_tag });
  }
  updateCompareDock();
  renderBoard();
}

function filteredRows() {
  const q = ($("#quick-search").value || "").trim().toLowerCase();
  if (!q) return rows;
  return rows.filter((r) =>
    Object.values(r).some((v) => v != null && String(v).toLowerCase().includes(q))
  );
}

function renderTeamCards(data) {
  const grid = $("#team-cards");
  if (!data.length) {
    grid.replaceChildren(
      el("div", { className: "empty-state", style: { gridColumn: "1/-1" } },
        el("p", { className: "empty-title", textContent: "No teams match these filters." }))
    );
    return;
  }
  grid.replaceChildren(
    ...data.map((r) => {
      const bPct = r.blue_games ? Math.round((100 * r.blue_wins) / r.blue_games) : 0;
      const rPct = r.red_games ? Math.round((100 * r.red_wins) / r.red_games) : 0;
      const sum = Math.max(1, bPct + rPct);
      return el("article", { className: "team-card", onclick: () => openTeamModal(r.team_id, r.year) },
        el("div", { className: "team-card-head" },
          teamLogoNode(r.team_tag, r.team_name, r.region, "md"),
          el("div", { className: "team-card-title" },
            el("strong", { textContent: r.team_name }),
            el("div", { className: "team-card-meta" },
              regionBadge(r.region),
              el("span", { textContent: `${r.team_tag} · Worlds ${r.year}` })))),
        el("div", { className: "team-card-stats" },
          el("div", { className: "mini-stat" },
            el("strong", { textContent: `${r.series_wins}-${r.series_losses}` }),
            el("span", { textContent: "Series W-L" })),
          el("div", { className: "mini-stat" },
            el("strong", { textContent: `${r.game_wins}-${r.game_losses}` }),
            el("span", { textContent: "Game W-L" })),
          el("div", { className: "mini-stat" },
            el("strong", { className: (r.game_win_rate_pct || 0) >= 55 ? "val-high" : (r.game_win_rate_pct || 0) >= 50 ? "val-good" : "val-low", textContent: `${r.game_win_rate_pct ?? 0}%` }),
            el("span", { textContent: "Win Rate" }))),
        el("div", { className: "side-split" },
          el("div", { className: "side-split-labels" },
            el("span", { className: "side-blue-txt", textContent: `Blue ${r.blue_wins}-${r.blue_games - r.blue_wins} (${bPct}%)` }),
            el("span", { className: "side-red-txt", textContent: `Red ${r.red_wins}-${r.red_games - r.red_wins} (${rPct}%)` })),
          el("div", { className: "side-split-bar" },
            el("div", { className: "b", style: { width: `${(100 * bPct) / sum}%` } }),
            el("div", { className: "r", style: { width: `${(100 * rPct) / sum}%` } }))));
    })
  );
}

function renderBoard() {
  const data = filteredRows();
  const showCards = tab === "teams" && teamViewMode === "cards";
  $("#team-view-toggle").hidden = tab !== "teams";
  $("#board").hidden = showCards;
  $("#team-cards").hidden = !showCards;
  updateCompareDock();

  if (showCards) {
    renderTeamCards(data);
    return;
  }

  if (tab === "champions") {
    const enriched = data.map((r) => ({
      ...r,
      tier: computeTier(r.win_rate_pct, r.presence_pct, r.games_picked),
    }));
    table($("#board"), enriched, {
      columns: ["year", "tier", "champion_name", "position", "damage_type", "presence_pct", "win_rate_pct", "kda_ratio", "avg_damage_per_min", "avg_cs_per_min", "avg_gold_per_min"],
      labels: {
        year: "Year", tier: "Tier", champion_name: "Champion", position: "Lane", damage_type: "Type",
        presence_pct: "P/B Presence", win_rate_pct: "Win Rate", kda_ratio: "KDA",
        avg_damage_per_min: "DPM", avg_cs_per_min: "CS/m", avg_gold_per_min: "GPM",
      },
      render: {
        tier: (v) => tierBadge(v),
        champion_name: (v, r) => champChip(v, r.primary_class, "sm"),
        position: (v) => roleBadge(v),
        damage_type: (v) => damageBadge(v),
        presence_pct: (v, r) => presenceBar(v, r.games_picked, r.bans),
        win_rate_pct: (v, r) => wrBar(v, r.wins, r.games_picked),
        kda_ratio: (v) => el("strong", { className: v >= 4 ? "val-high" : v >= 3 ? "val-good" : "", textContent: String(v) }),
      },
      onRow: (r) => openChampionModal(r.champion_id, currentFilters()),
    });
  } else if (tab === "teams") {
    table($("#board"), data, {
      columns: ["year", "team_tag", "region", "series_wins", "series_win_rate_pct", "game_wins", "game_win_rate_pct", "blue_wins", "red_wins", "avg_game_duration_min"],
      labels: {
        year: "Year", team_tag: "Team", region: "Region", series_wins: "Series W-L",
        series_win_rate_pct: "Series WR", game_wins: "Games W-L", game_win_rate_pct: "Game WR",
        blue_wins: "Blue Side", red_wins: "Red Side", avg_game_duration_min: "Avg Length",
      },
      render: {
        team_tag: (v, r) => teamChip(v, r.team_name, r.region, "sm", true),
        region: (v) => regionBadge(v),
        series_wins: (_, r) => `${r.series_wins}–${r.series_losses}`,
        series_win_rate_pct: (v, r) => wrBar(v, r.series_wins, r.series_wins + r.series_losses),
        game_wins: (_, r) => `${r.game_wins}–${r.game_losses}`,
        game_win_rate_pct: (v, r) => wrBar(v, r.game_wins, r.game_wins + r.game_losses),
        blue_wins: (_, r) => el("span", { className: "side-blue-txt", textContent: `${r.blue_wins}-${r.blue_games - r.blue_wins}` }),
        red_wins: (_, r) => el("span", { className: "side-red-txt", textContent: `${r.red_wins}-${r.red_games - r.red_wins}` }),
        avg_game_duration_min: (v) => `${v}m`,
      },
      onRow: (r) => openTeamModal(r.team_id, r.year),
    });
  } else {
    table($("#board"), data, {
      columns: ["year", "ign", "team_tag", "position", "games_picked", "win_rate_pct", "kda_ratio", "avg_damage_per_min", "avg_cs_per_min", "avg_vision_per_min"],
      labels: {
        year: "Year", ign: "Player", team_tag: "Team", position: "Lane",
        games_picked: "Games", win_rate_pct: "Win Rate", kda_ratio: "KDA",
        avg_damage_per_min: "DPM", avg_cs_per_min: "CS/m", avg_vision_per_min: "Vis/m",
      },
      render: {
        ign: (v) => el("strong", { style: { color: "var(--gold-bright)" }, textContent: v }),
        team_tag: (v, r) => el("span", { style: { cursor: "pointer" }, onclick: (e) => { e.stopPropagation(); openTeamModal(r.team_id, r.year); } },
          teamChip(v, r.team_name, r.region, "xs")),
        position: (v) => roleBadge(v),
        win_rate_pct: (v, r) => wrBar(v, r.wins, r.games_picked),
        kda_ratio: (v) => el("strong", { className: v >= 5 ? "val-high" : v >= 3.5 ? "val-good" : "", textContent: String(v) }),
      },
      actions: (r) => {
        const picked = compareMap.has(r.player_id);
        return [
          el("button", {
            type: "button",
            className: picked ? "hex-btn active" : "hex-btn",
            textContent: picked ? "✓ Selected" : "+ Compare",
            onclick: () => toggleCompare(r),
          }),
        ];
      },
      onRow: (r) => openPlayerModal([r.player_id], currentFilters()),
    });
  }
}

async function refresh() {
  const ticket = ++latest;
  $("#note").textContent = NOTES[tab];
  const data = await api(`/api/stats/${tab}?${params()}`);
  if (ticket !== latest) return;
  message("");
  rows = data.rows;
  renderBoard();
}

function selectTab(name) {
  tab = name;
  $$("#tabs button").forEach((b) => b.classList.toggle("active", b.dataset.tab === name));
  refresh();
}

(async () => {
  const [o] = await Promise.all([api("/api/stats/options"), loadOverview()]);
  const f = form.elements;
  fill(f.year, o.tournaments, (t) => t.year, (t) => `Worlds ${t.year} (${t.draft_mode})`, "All Years");
  fill(f.patch, o.tournaments, (t) => t.patch_version, (t) => `Patch ${t.patch_version}`, "All Patches");
  fill(f.stage, o.stages, (s) => s, (s) => s, "All Stages");
  fill(f.position, o.positions, (s) => s, (s) => ROLE_LABELS[s] || s, "All Lanes");
  fill(f.team, o.teams, (t) => t.team_id, (t) => `${t.team_tag} — ${t.team_name}`, "All Teams");
  fill(f.champion, o.champions, (c) => c.champion_id, (c) => c.champion_name, "All Champions");

  renderLanePills();

  form.onchange = () => {
    renderLanePills();
    syncEditionHighlight();
    refresh();
  };
  form.onreset = () => {
    $("#quick-search").value = "";
    setTimeout(() => {
      renderLanePills();
      syncEditionHighlight();
      refresh();
    });
  };
  $("#quick-search").oninput = renderBoard;
  $("#tabs").onclick = (e) => e.target.dataset.tab && selectTab(e.target.dataset.tab);
  $("#view-cards").onclick = () => {
    teamViewMode = "cards";
    $("#view-cards").classList.add("active");
    $("#view-table").classList.remove("active");
    renderBoard();
  };
  $("#view-table").onclick = () => {
    teamViewMode = "table";
    $("#view-table").classList.add("active");
    $("#view-cards").classList.remove("active");
    renderBoard();
  };
  $("#compare-go").onclick = () => openPlayerModal([...compareMap.keys()], currentFilters());
  $("#compare-clear").onclick = () => {
    compareMap.clear();
    updateCompareDock();
    renderBoard();
  };
  $("#csv").onclick = () => downloadCsv(`poro_worlds_${tab}.csv`, filteredRows());

  refresh();
})();
