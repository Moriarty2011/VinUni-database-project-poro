// Shared Hextech interactive modals:
// - openChampionModal(championId, filters)
// - openTeamModal(teamId, year)
// - openPlayerModal(playerIds, filters)   [1 player Scouting Card or 2-player Radar Comparison]
// - openSeriesModal(seriesId)             [Broadcast Post-Match Lobby with 10 bans, 5v5 box scores & Fearless locks]

let _radarChart = null;

async function openChampionModal(championId, filters = {}) {
  const p = new URLSearchParams();
  for (const k of ["year", "stage", "patch"]) if (filters[k]) p.set(k, filters[k]);
  const data = await api(`/api/stats/champions/${championId}?${p}`);
  const c = data.champion;

  const titleNode = [
    champAvatar(c.champion_name, "lg"),
    el("div", {},
      el("div", { className: "eyebrow", textContent: "Champion Analytics Profile" }),
      el("h2", { style: { margin: "2px 0 4px" }, textContent: c.champion_name }),
      el("div", { style: { display: "flex", gap: "6px", flexWrap: "wrap", alignItems: "center" } },
        el("span", { className: "role-pill", textContent: c.primary_class }),
        damageBadge(c.damage_type),
        ...data.by_lane.map((l) => roleBadge(l.position)))),
  ];

  // Yearly trajectory cards
  const yearCards = el("div", { className: "edition-grid" },
    ...data.by_year.map((y) =>
      el("div", { className: "kpi-card" },
        el("div", { className: "edition-head" },
          el("strong", { style: { color: "var(--gold-bright)", fontFamily: "var(--font-display)" }, textContent: `Worlds ${y.year}` }),
          draftModeBadge(y.draft_mode)),
        el("div", { className: "edition-meta" },
          el("span", { textContent: `Patch ${y.patch_version}` }),
          el("span", { textContent: `${y.games_picked} Picks · ${y.bans} Bans` })),
        wrBar(y.win_rate_pct, y.wins, y.games_picked),
        el("div", { className: "edition-meta", style: { marginTop: "4px" } },
          el("span", { textContent: `Presence ${y.presence_pct}%` }),
          el("span", { textContent: `KDA ${y.kda_ratio}` }),
          el("span", { textContent: `DPM ${y.avg_damage_per_min}` })))));

  // Top Players table
  const playersBox = el("div");
  table(playersBox, data.top_players, {
    columns: ["ign", "team_tag", "position", "games_picked", "win_rate_pct", "kda_ratio", "avg_damage_per_min"],
    labels: { ign: "Player", team_tag: "Team", position: "Lane", games_picked: "Games", win_rate_pct: "Win Rate", kda_ratio: "KDA", avg_damage_per_min: "DPM" },
    render: {
      ign: (v) => el("strong", { style: { color: "var(--gold-bright)" }, textContent: v }),
      team_tag: (v, r) => teamChip(v, r.team_name, "", "xs"),
      position: (v) => roleBadge(v),
      win_rate_pct: (v, r) => wrBar(v, r.wins, r.games_picked),
    },
    onRow: (r) => openPlayerModal([r.player_id], filters),
    emptyText: "No player records for this filter.",
  });

  // Synergies & Matchups side-by-side
  const synList = el("div", {},
    el("h3", { textContent: "Best Teammate Synergies" }),
    ...(data.synergies.length
      ? data.synergies.map((s) =>
          el("div", { className: "rec-card", onclick: () => openChampionModal(s.partner_id, filters) },
            champChip(s.partner_name, `${s.games_together} games · KDA ${s.combined_kda_ratio}`, "sm"),
            wrBar(s.win_rate_pct, s.wins, s.games_together)))
      : [el("p", { className: "note", textContent: "Need at least 2 shared games for synergy data." })]));

  const muList = el("div", {},
    el("h3", { textContent: "Notable Lane Matchups" }),
    ...(data.matchups.length
      ? data.matchups.map((m) =>
          el("div", { className: "rec-card", onclick: () => openChampionModal(m.opponent_champ_id, filters) },
            el("div", { style: { display: "flex", alignItems: "center", gap: "8px" } },
              roleBadge(m.position, false),
              champChip(m.opponent_champ_name, `${m.games_played} games · Gold ${m.avg_gold_diff >= 0 ? "+" : ""}${m.avg_gold_diff}`, "sm")),
            wrBar(m.win_rate_pct, m.wins, m.games_played)))
      : [el("p", { className: "note", textContent: "Need at least 2 direct lane games for matchup data." })]));

  openModal(titleNode, [
    el("div", {}, el("h3", { textContent: "Cross-Year Worlds Trajectory" }), yearCards),
    el("div", {}, el("h3", { textContent: "Top Pro Specialists (Click a player to scout)" }), el("div", { className: "scroll" }, playersBox)),
    el("div", { className: "modal-two-col" }, synList, muList),
  ], "modal-wide");
}

async function openTeamModal(teamId, year = "") {
  const p = new URLSearchParams();
  if (year) p.set("year", year);
  const data = await api(`/api/stats/teams/${teamId}?${p}`);
  const t = data.team;

  const titleNode = [
    teamLogoNode(t.team_tag, t.team_name, t.region, "lg"),
    el("div", {},
      el("div", { className: "eyebrow", textContent: "Worlds Team Hub" }),
      el("h2", { style: { margin: "2px 0 4px" }, textContent: `${t.team_name} (${t.team_tag})` }),
      el("div", { style: { display: "flex", gap: "8px", alignItems: "center" } },
        regionBadge(t.region),
        el("span", { className: "note", textContent: `${data.standings.length} Worlds appearance${data.standings.length === 1 ? "" : "s"}` }))),
  ];

  // Standings cards per year with Blue/Red split
  const standingCards = el("div", { className: "edition-grid" },
    ...data.standings.map((s) => {
      const bPct = s.blue_games ? Math.round((100 * s.blue_wins) / s.blue_games) : 0;
      const rPct = s.red_games ? Math.round((100 * s.red_wins) / s.red_games) : 0;
      const totalSide = Math.max(1, bPct + rPct);
      return el("div", { className: "kpi-card", style: { gap: "8px" } },
        el("div", { className: "edition-head" },
          el("strong", { style: { fontFamily: "var(--font-display)", color: "var(--gold-bright)" }, textContent: `Worlds ${s.year}` }),
          el("span", { className: "note", textContent: `Avg ${s.avg_game_duration_min}m` })),
        el("div", { className: "team-card-stats" },
          el("div", { className: "mini-stat" }, el("strong", { textContent: `${s.series_wins}-${s.series_losses}` }), el("span", { textContent: "Series" })),
          el("div", { className: "mini-stat" }, el("strong", { textContent: `${s.game_wins}-${s.game_losses}` }), el("span", { textContent: "Games" })),
          el("div", { className: "mini-stat" }, el("strong", { className: (s.game_win_rate_pct || 0) >= 50 ? "val-good" : "val-low", textContent: `${s.game_win_rate_pct ?? 0}%` }), el("span", { textContent: "Game WR" }))),
        el("div", { className: "side-split" },
          el("div", { className: "side-split-labels" },
            el("span", { className: "side-blue-txt", textContent: `Blue ${s.blue_wins}-${s.blue_games - s.blue_wins} (${bPct}%)` }),
            el("span", { className: "side-red-txt", textContent: `Red ${s.red_wins}-${s.red_games - s.red_wins} (${rPct}%)` })),
          el("div", { className: "side-split-bar" },
            el("div", { className: "b", style: { width: `${(100 * bPct) / totalSide}%` } }),
            el("div", { className: "r", style: { width: `${(100 * rPct) / totalSide}%` } }))));
    }));

  // Official Roster table
  const rosterBox = el("div");
  table(rosterBox, data.rosters, {
    columns: ["year", "assigned_role", "ign", "is_starter", "games_played", "kda_ratio", "avg_dpm"],
    labels: { year: "Year", assigned_role: "Role", ign: "Player", is_starter: "Slot", games_played: "Games", kda_ratio: "KDA", avg_dpm: "DPM" },
    render: {
      assigned_role: (v) => roleBadge(v),
      ign: (v, r) => el("span", {}, el("strong", { style: { color: "var(--gold-bright)" }, textContent: v }),
        r.nationality ? el("small", { className: "muted", textContent: ` · ${r.nationality}` }) : null),
      is_starter: (v) => el("span", { className: v ? "status-pill status-completed" : "status-pill status-scheduled", textContent: v ? "Starter" : "Sub" }),
    },
    onRow: (r) => openPlayerModal([r.player_id], { year: r.year }),
    emptyText: "No roster entries recorded.",
  });

  // Signature Champions
  const sigGrid = el("div", { className: "rec-columns" },
    ...data.top_champions.map((c) =>
      el("div", { className: "rec-card", onclick: () => openChampionModal(c.champion_id, year ? { year } : {}) },
        el("div", { style: { display: "flex", alignItems: "center", gap: "8px" } },
          champChip(c.champion_name, `${c.position} · ${c.games_picked}G · KDA ${c.kda_ratio}`, "sm")),
        wrBar(c.win_rate_pct, c.wins, c.games_picked))));

  // Match Series History
  const seriesBox = el("div");
  table(seriesBox, data.series, {
    columns: ["year", "stage_name", "series_round", "matchup", "score", "status", "scheduled_date"],
    labels: { year: "Year", stage_name: "Stage", series_round: "Round", matchup: "Matchup", score: "Score", status: "Status", scheduled_date: "Date" },
    render: {
      matchup: (_, r) => {
        const oppIsT2 = r.team1_id === t.team_id;
        const oppTag = oppIsT2 ? r.team2_tag : r.team1_tag;
        const oppName = oppIsT2 ? r.team2_name : r.team1_name;
        return el("span", { style: { display: "inline-flex", alignItems: "center", gap: "7px" } },
          el("span", { className: "muted", textContent: "vs" }),
          teamChip(oppTag, oppName, "", "xs", true));
      },
      score: (_, r) => {
        const won = r.winner_id === t.team_id;
        const myW = r.team1_id === t.team_id ? r.team1_wins : r.team2_wins;
        const oppW = r.team1_id === t.team_id ? r.team2_wins : r.team1_wins;
        return el("strong", {
          className: r.winner_id ? (won ? "val-good" : "val-low") : "muted",
          textContent: `${won ? "W" : r.winner_id ? "L" : "–"}  ${myW}–${oppW}`,
        });
      },
      status: (v) => el("span", { className: `status-pill status-${String(v || "").toLowerCase()}`, textContent: v }),
    },
    onRow: (r) => openSeriesModal(r.series_id),
    emptyText: "No series found for this team.",
  });

  openModal(titleNode, [
    el("div", {}, el("h3", { textContent: "Worlds Standings & Side Performance" }), standingCards),
    el("div", {}, el("h3", { textContent: "Official Worlds Roster (Click a player to scout)" }), el("div", { className: "scroll" }, rosterBox)),
    data.top_champions.length ? el("div", {}, el("h3", { textContent: "Signature Champions" }), sigGrid) : null,
    el("div", {}, el("h3", { textContent: "Match Series History (Click any series for Draft & Box Score)" }), el("div", { className: "scroll" }, seriesBox)),
  ], "modal-wide");
}

async function openPlayerModal(playerIds, filters = {}) {
  const ids = [...new Set(playerIds.filter(Boolean))].slice(0, 2);
  if (!ids.length) return;

  const p = new URLSearchParams();
  for (const k of ["year", "stage", "patch"]) if (filters[k]) p.set(k, filters[k]);
  const profiles = await Promise.all(ids.map((id) => api(`/api/stats/players/${id}?${p}`)));
  const isCompare = profiles.length === 2;

  const titleNode = isCompare
    ? [
        el("div", {},
          el("div", { className: "eyebrow", textContent: "Head-to-Head Player Comparison" }),
          el("h2", { style: { margin: "2px 0 0" }, textContent: `${profiles[0].player.ign}  vs  ${profiles[1].player.ign}` })),
      ]
    : [
        profiles[0].summary?.team_tag ? teamLogoNode(profiles[0].summary.team_tag, profiles[0].summary.team_name, "", "lg") : null,
        el("div", {},
          el("div", { className: "eyebrow", textContent: "Pro Player Scouting Report" }),
          el("h2", { style: { margin: "2px 0 4px" }, textContent: profiles[0].player.ign }),
          el("div", { style: { display: "flex", gap: "8px", flexWrap: "wrap", alignItems: "center" } },
            roleBadge(profiles[0].player.primary_role),
            profiles[0].summary?.team_tag ? el("span", { className: "note", textContent: profiles[0].summary.team_name || profiles[0].summary.team_tag }) : null,
            profiles[0].player.real_name ? el("span", { className: "note", textContent: profiles[0].player.real_name }) : null,
            profiles[0].player.nationality ? el("span", { className: "note", textContent: profiles[0].player.nationality }) : null)),
      ];

  // Stat summary strip(s)
  const statStrip = el("div", { className: isCompare ? "modal-two-col" : "" },
    ...profiles.map((prof, idx) => {
      const s = prof.summary;
      if (!s) return el("div", { className: "kpi-card", textContent: `${prof.player.ign}: No completed games under these filters.` });
      const accent = idx === 0 ? "var(--hex)" : "var(--gold)";
      return el("div", { className: "kpi-card", style: { borderTop: `3px solid ${accent}`, gap: "8px" } },
        el("div", { className: "edition-head" },
          el("span", { style: { display: "inline-flex", alignItems: "center", gap: "8px" } },
            teamLogoNode(s.team_tag, s.team_name, "", "xs"),
            el("strong", { style: { color: "var(--gold-bright)", fontFamily: "var(--font-display)" }, textContent: prof.player.ign }),
            roleBadge(prof.player.primary_role)),
          el("span", { className: "note", textContent: `${s.games_picked} games · ${s.win_rate_pct}% WR` })),
        el("div", { className: "team-card-stats", style: { gridTemplateColumns: "repeat(4, 1fr)" } },
          el("div", { className: "mini-stat" }, el("strong", { textContent: String(s.kda_ratio) }), el("span", { textContent: "KDA" })),
          el("div", { className: "mini-stat" }, el("strong", { textContent: String(s.avg_damage_per_min) }), el("span", { textContent: "DPM" })),
          el("div", { className: "mini-stat" }, el("strong", { textContent: String(s.avg_cs_per_min) }), el("span", { textContent: "CS/Min" })),
          el("div", { className: "mini-stat" }, el("strong", { textContent: String(s.avg_vision_per_min) }), el("span", { textContent: "Vis/Min" }))));
    }));

  // 5-Axis Role-Normalized Radar Chart
  const radarCanvas = el("canvas", { id: "player-radar-canvas" });
  const radarBox = el("div", { className: "hex-panel", style: { marginBottom: 0 } },
    el("div", { className: "section-head" },
      el("h3", { style: { margin: 0 }, textContent: "5-Axis Performance Radar (Normalized to Role Benchmark)" }),
      el("span", { className: "note", textContent: "100 = Role Peak · Dashed = Role Avg" })),
    el("div", { className: "chart-radar" }, radarCanvas));

  // Champion pool tables (use compact columns in side-by-side 2-player compare mode to avoid clipping)
  const pools = el("div", { className: isCompare ? "modal-two-col" : "" },
    ...profiles.map((prof) => {
      const box = el("div");
      table(box, prof.rows, {
        columns: isCompare
          ? ["champion_name", "games_picked", "win_rate_pct", "kda_ratio", "avg_damage_per_min"]
          : ["year", "champion_name", "games_picked", "win_rate_pct", "kda_ratio", "avg_damage_per_min", "avg_cs_per_min"],
        labels: { year: "Year", champion_name: "Champion", games_picked: "G", win_rate_pct: "Win Rate", kda_ratio: "KDA", avg_damage_per_min: "DPM", avg_cs_per_min: "CS/m" },
        render: {
          champion_name: (v, r) => champChip(v, isCompare ? `${r.year}` : r.primary_class, "xs"),
          win_rate_pct: (v, r) => wrBar(v, r.wins, r.games_picked),
        },
        onRow: (r) => openChampionModal(r.champion_id, filters),
        emptyText: "No champion picks under these filters.",
      });
      return el("div", { style: { minWidth: 0 } },
        el("h3", { textContent: `${prof.player.ign}'s Champion Pool` }),
        el("div", { className: "scroll" }, box));
    }));

  openModal(titleNode, [statStrip, radarBox, pools], "modal-wide");

  // Render Chart.js Radar after dialog is open in DOM
  if (window.Chart && profiles.some((pr) => pr.summary)) {
    configureChartDefaults();
    _radarChart?.destroy();
    const norm = (val, maxVal) => Math.min(100, Math.round((100 * (Number(val) || 0)) / Math.max(Number(maxVal) || 1, 0.01)));
    const datasets = [];
    const palette = [
      { border: "#0AC8B9", bg: "rgba(10, 200, 185, 0.24)" },
      { border: "#C89B3C", bg: "rgba(200, 155, 60, 0.24)" },
    ];
    profiles.forEach((prof, idx) => {
      const s = prof.summary;
      const b = prof.role_benchmark || {};
      if (!s) return;
      datasets.push({
        label: prof.player.ign,
        data: [
          norm(s.kda_ratio, b.max_kda || 10),
          norm(s.avg_damage_per_min, b.max_dpm || 800),
          norm(s.avg_cs_per_min, b.max_cspm || 10),
          norm(s.avg_vision_per_min, b.max_vspm || 3.5),
          Math.min(100, Number(s.win_rate_pct) || 0),
        ],
        borderColor: palette[idx].border,
        backgroundColor: palette[idx].bg,
        borderWidth: 2,
        pointRadius: 3,
        pointBackgroundColor: palette[idx].border,
      });
    });
    const refBench = profiles[0].role_benchmark;
    if (refBench && refBench.avg_kda) {
      datasets.push({
        label: `${profiles[0].player.primary_role} Role Avg`,
        data: [
          norm(refBench.avg_kda, refBench.max_kda || 10),
          norm(refBench.avg_dpm, refBench.max_dpm || 800),
          norm(refBench.avg_cspm, refBench.max_cspm || 10),
          norm(refBench.avg_vspm, refBench.max_vspm || 3.5),
          50,
        ],
        borderColor: "rgba(240, 230, 210, 0.45)",
        backgroundColor: "transparent",
        borderDash: [5, 5],
        borderWidth: 1.5,
        pointRadius: 0,
      });
    }
    _radarChart = new Chart(radarCanvas, {
      type: "radar",
      data: {
        labels: ["KDA", "Damage/Min", "CS/Min", "Vision/Min", "Win Rate %"],
        datasets,
      },
      options: {
        maintainAspectRatio: false,
        scales: {
          r: {
            min: 0,
            max: 100,
            ticks: { display: false, stepSize: 25 },
            grid: { color: "rgba(200, 155, 60, 0.18)" },
            angleLines: { color: "rgba(200, 155, 60, 0.18)" },
            pointLabels: { color: "#F0E6D2", font: { size: 12, weight: "600" } },
          },
        },
        plugins: { legend: { position: "bottom" } },
      },
    });
  }
}

async function openSeriesModal(seriesId) {
  const data = await api(`/api/stats/series/${seriesId}`);
  const s = data.series;
  const games = data.games || [];

  const titleNode = [
    el("div", {},
      el("div", { className: "eyebrow", textContent: `${s.tournament_name} · ${s.stage_name} · ${s.series_round} (Bo${s.best_of})` }),
      el("h2", { style: { margin: "2px 0 4px" }, textContent: `${s.team1_name} vs ${s.team2_name}` }),
      el("div", { style: { display: "flex", gap: "8px", flexWrap: "wrap", alignItems: "center" } },
        draftModeBadge(s.draft_mode),
        el("span", { className: "note", textContent: `Patch ${s.patch_version} · ${s.scheduled_date}` }),
        el("span", { className: `status-pill status-${String(s.status || "").toLowerCase()}`, textContent: s.status }))),
  ];

  // Broadcast Scoreboard Banner
  const banner = el("div", { className: "lobby-banner" },
    el("div", { className: "lobby-side", style: { cursor: "pointer" }, onclick: () => openTeamModal(s.team1_id, s.year) },
      teamLogoNode(s.team1_tag, s.team1_name, s.team1_region, "lg"),
      el("div", {},
        el("strong", { style: { fontFamily: "var(--font-display)", fontSize: "16px", color: s.winner_id === s.team1_id ? "var(--gold-bright)" : "var(--ink)" }, textContent: s.team1_name }),
        el("div", { style: { display: "flex", gap: "6px", marginTop: "3px" } },
          regionBadge(s.team1_region),
          s.winner_id === s.team1_id ? el("span", { className: "crown-tag", textContent: "★ SERIES WINNER" }) : null))),
    el("div", { className: "lobby-score-center" },
      el("div", { className: "lobby-big-score", textContent: `${s.team1_wins} — ${s.team2_wins}` }),
      el("div", { className: "note", textContent: `Best of ${s.best_of}` })),
    el("div", { className: "lobby-side right", style: { cursor: "pointer" }, onclick: () => openTeamModal(s.team2_id, s.year) },
      teamLogoNode(s.team2_tag, s.team2_name, s.team2_region, "lg"),
      el("div", {},
        el("strong", { style: { fontFamily: "var(--font-display)", fontSize: "16px", color: s.winner_id === s.team2_id ? "var(--gold-bright)" : "var(--ink)" }, textContent: s.team2_name }),
        el("div", { style: { display: "flex", gap: "6px", marginTop: "3px", justifyContent: "flex-end" } },
          s.winner_id === s.team2_id ? el("span", { className: "crown-tag", textContent: "★ SERIES WINNER" }) : null,
          regionBadge(s.team2_region)))));

  const gameTabs = el("div", { className: "tabs", style: { marginBottom: 0 } });
  const gameStage = el("div", { style: { display: "flex", flexDirection: "column", gap: "14px" } });

  function renderGame(idx) {
    $$("button", gameTabs).forEach((b, i) => b.classList.toggle("active", i === idx));
    const g = games[idx];
    if (!g) {
      gameStage.replaceChildren(el("p", { className: "note", textContent: "No individual game records logged for this series (e.g., Scheduled / Walkover)." }));
      return;
    }

    const blueBans = g.bans.filter((b) => b.team_id === g.blue_team_id);
    const redBans = g.bans.filter((b) => b.team_id === g.red_team_id);
    const bluePlayers = g.players.filter((p) => p.team_id === g.blue_team_id);
    const redPlayers = g.players.filter((p) => p.team_id === g.red_team_id);
    const maxDmg = Math.max(1, ...g.players.map((p) => Number(p.damage_to_champions) || 0));

    // Fearless Lockout Tray (for Game 2+ in FEARLESS series)
    const fearlessNode = (g.fearless_locked && g.fearless_locked.length)
      ? el("div", { className: "fearless-tray" },
          el("span", { className: "mode-pill mode-fearless", textContent: `FEARLESS LOCKED (${g.fearless_locked.length})` }),
          ...g.fearless_locked.map((ch) =>
            el("span", { className: "fearless-chip", title: `${ch.champion_name} locked from earlier game` },
              champAvatar(ch.champion_name, "xs", true),
              el("span", { textContent: ch.champion_name }))))
      : null;

    // 10-Ban Draft Strip
    const bansBar = el("div", { className: "draft-bans-bar" },
      el("div", { className: "bans-side blue" },
        el("span", { className: "side-blue-txt", textContent: `BLUE BANS (${g.blue_tag})` }),
        ...(blueBans.length ? blueBans.map((b) => champAvatar(b.champion_name, "sm", true)) : [el("span", { className: "note", textContent: "None" })])),
      el("div", { className: "bans-side red" },
        ...(redBans.length ? redBans.map((b) => champAvatar(b.champion_name, "sm", true)) : [el("span", { className: "note", textContent: "None" })]),
        el("span", { className: "side-red-txt", textContent: `RED BANS (${g.red_tag})` })));

    // Side Box Score Builder
    const buildSideBox = (side, teamId, tag, name, rows) => {
      const won = g.winner_id === teamId;
      const totKills = rows.reduce((a, r) => a + (Number(r.kills) || 0), 0);
      const totDeaths = rows.reduce((a, r) => a + (Number(r.deaths) || 0), 0);
      const totAssists = rows.reduce((a, r) => a + (Number(r.assists) || 0), 0);
      const totGold = rows.reduce((a, r) => a + (Number(r.gold_earned) || 0), 0);

      const tblWrap = el("div", { className: "scroll", style: { border: 0, borderRadius: 0 } });
      table(tblWrap, rows, {
        columns: ["position", "champion_name", "ign", "kda", "cs", "gold_earned", "damage_to_champions", "vision_score"],
        labels: { position: "Role", champion_name: "Champion", ign: "Player", kda: "K / D / A", cs: "CS", gold_earned: "Gold", damage_to_champions: "Damage", vision_score: "Vision" },
        render: {
          position: (v) => roleBadge(v, false),
          champion_name: (v, r) => el("span", { style: { cursor: "pointer" }, onclick: () => openChampionModal(r.champion_id, { year: s.year }) }, champChip(v, "", "sm")),
          ign: (v, r) => el("strong", { style: { cursor: "pointer", color: "var(--gold-bright)" }, textContent: v, onclick: () => openPlayerModal([r.player_id], { year: s.year }) }),
          kda: (_, r) => {
            const kda = ((r.kills + r.assists) / Math.max(r.deaths, 1)).toFixed(2);
            return el("span", {},
              el("strong", { textContent: `${r.kills}/${r.deaths}/${r.assists}` }),
              el("small", { className: "muted", textContent: ` (${kda})` }));
          },
          cs: (_, r) => String((Number(r.minion_kills) || 0) + (Number(r.monster_kills) || 0)),
          gold_earned: (v) => `${(Number(v) / 1000).toFixed(1)}k`,
          damage_to_champions: (v) => el("div", { className: "dmg-bar-cell" },
            el("span", { textContent: formatNumber(v) }),
            el("div", { className: "dmg-track" },
              el("div", { className: side === "blue" ? "dmg-fill-blue" : "dmg-fill-red", style: { width: `${Math.round((100 * (Number(v) || 0)) / maxDmg)}%` } }))),
        },
        emptyText: "No player stats recorded for this game.",
      });

      return el("div", { className: "boxscore-side" },
        el("div", { className: `boxscore-head ${side}` },
          el("span", { style: { display: "inline-flex", alignItems: "center", gap: "8px" } },
            teamLogoNode(tag, name, "", "sm"),
            el("span", { textContent: `${side.toUpperCase()} SIDE · ${name}` }),
            el("span", { className: won ? "status-pill status-completed" : "status-pill status-cancelled", textContent: g.status === "REMAKE" ? "REMAKE" : won ? "VICTORY" : "DEFEAT" })),
          el("span", { className: "note", style: { color: "var(--ink-soft)" }, textContent: `${totKills}/${totDeaths}/${totAssists}  ·  ${(totGold / 1000).toFixed(1)}k Gold` })),
        tblWrap);
    };

    const metaRow = el("div", { style: { display: "flex", justifyContent: "space-between", flexWrap: "wrap", gap: "10px", alignItems: "center" } },
      el("span", { className: "note", textContent: `Game ${g.game_number} · Duration ${formatDuration(g.duration_sec)} · Played ${g.played_at || "N/A"}` }),
      el("span", { className: `status-pill status-${String(g.status || "").toLowerCase()}`, textContent: g.status }));

    gameStage.replaceChildren(
      metaRow,
      fearlessNode,
      bansBar,
      buildSideBox("blue", g.blue_team_id, g.blue_tag, g.blue_name, bluePlayers),
      buildSideBox("red", g.red_team_id, g.red_tag, g.red_name, redPlayers)
    );
  }

  games.forEach((g, idx) => {
    const label = g.winner_tag
      ? `Game ${g.game_number} · ${g.winner_tag} (${formatDuration(g.duration_sec)})`
      : `Game ${g.game_number} (${g.status})`;
    gameTabs.append(el("button", { type: "button", textContent: label, onclick: () => renderGame(idx) }));
  });

  openModal(titleNode, [banner, games.length ? gameTabs : null, gameStage], "modal-wide");
  renderGame(0);
}
