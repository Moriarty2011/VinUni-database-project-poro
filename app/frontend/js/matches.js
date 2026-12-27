// Matches & Knockout Bracket Explorer (matches.html)

initNav("matches");

let allSeries = [];
let selectedStage = "";

function buildMatchCard(s, isFinal = false, roundLabel = null) {
  const t1Won = s.winner_id === s.team1_id;
  const t2Won = s.winner_id === s.team2_id;
  const decided = Boolean(s.winner_id);

  return el("article", {
    className: "match-card" + (isFinal ? " is-final" : ""),
    onclick: () => openSeriesModal(s.series_id),
  },
    el("div", { className: "match-card-meta" },
      el("span", { textContent: roundLabel || `${s.year} · ${s.series_round}` }),
      el("span", { style: { display: "inline-flex", gap: "6px", alignItems: "center" } },
        s.draft_mode === "FEARLESS" ? el("span", { className: "mode-pill mode-fearless", textContent: "FEARLESS" }) : null,
        el("span", { textContent: s.scheduled_date }))),
    el("div", { className: "match-team-row" + (t1Won ? " is-winner" : decided ? " is-loser" : "") },
      teamChip(s.team1_tag, s.team1_name, s.team1_region, "sm", true),
      el("span", { className: "match-score", textContent: String(s.team1_wins) })),
    el("div", { className: "match-team-row" + (t2Won ? " is-winner" : decided ? " is-loser" : "") },
      teamChip(s.team2_tag, s.team2_name, s.team2_region, "sm", true),
      el("span", { className: "match-score", textContent: String(s.team2_wins) })));
}

function renderBracket() {
  const year = $("#m-year").value;
  const section = $("#bracket-section");
  if (!year) {
    section.hidden = true;
    return;
  }

  const ko = allSeries
    .filter((s) => String(s.year) === year && s.stage_name === "Knockout")
    .sort((a, b) => String(a.scheduled_date).localeCompare(String(b.scheduled_date)) || (a.series_id - b.series_id));

  if (ko.length < 7) {
    section.hidden = !ko.length;
    $("#bracket-title").textContent = `Worlds ${year} Knockout Stage`;
    $("#bracket-meta").textContent = `${ko.length} Knockout series`;
    $("#bracket-grid").replaceChildren(...ko.map((s) => buildMatchCard(s)));
    return;
  }

  // Always map the final 7 Knockout Bo5s (4 Quarterfinals -> 2 Semifinals -> 1 Grand Final)
  const mainBracket = ko.slice(-7);
  section.hidden = false;
  const qf = mainBracket.slice(0, 4);
  const sf = mainBracket.slice(4, 6);
  const finalMatch = mainBracket[6];

  $("#bracket-title").textContent = `Worlds ${year} Knockout Bracket`;
  $("#bracket-meta").textContent = `Patch ${finalMatch.patch_version} · ${finalMatch.draft_mode} DRAFT · Click any match for full Draft & Box Score`;

  $("#bracket-grid").replaceChildren(
    el("div", { className: "bracket-col" },
      el("div", { className: "bracket-col-title", textContent: "Quarterfinals (Bo5)" }),
      ...qf.map((s, i) => buildMatchCard(s, false, `Quarterfinal ${i + 1} · ${s.scheduled_date}`))),
    el("div", { className: "bracket-col" },
      el("div", { className: "bracket-col-title", textContent: "Semifinals (Bo5)" }),
      ...sf.map((s, i) => buildMatchCard(s, false, `Semifinal ${i + 1} · ${s.scheduled_date}`))),
    el("div", { className: "bracket-col" },
      el("div", { className: "bracket-col-title", textContent: "★ Grand Final (Bo5) ★" }),
      buildMatchCard(finalMatch, true, `WORLDS ${year} GRAND FINAL`))
  );
}

function renderFeed() {
  const team = $("#m-team").value;
  const year = $("#m-year").value;
  const filtered = allSeries.filter((s) => {
    if (year && String(s.year) !== year) return false;
    if (selectedStage && s.stage_name !== selectedStage) return false;
    if (team && String(s.team1_id) !== team && String(s.team2_id) !== team) return false;
    return true;
  });

  $("#feed-count").textContent = `Showing ${filtered.length} series`;
  const grid = $("#match-feed");
  if (!filtered.length) {
    grid.replaceChildren(
      el("div", { className: "empty-state", style: { gridColumn: "1/-1" } },
        el("p", { className: "empty-title", textContent: "No match series match these filters." }))
    );
    return;
  }

  // Show most recent first in the feed
  const ordered = [...filtered].sort((a, b) => (b.year - a.year) || (b.series_id - a.series_id));
  grid.replaceChildren(...ordered.map((s) => buildMatchCard(s)));
}

async function loadMatches() {
  const [opts, data] = await Promise.all([api("/api/stats/options"), api("/api/stats/matches")]);
  allSeries = data.rows;
  const years = [...opts.tournaments].sort((a, b) => b.year - a.year);
  fill($("#m-year"), years, (t) => t.year, (t) => `Worlds ${t.year} (${t.draft_mode})`, "All Editions");
  fill($("#m-team"), opts.teams, (t) => t.team_id, (t) => `${t.team_tag} — ${t.team_name}`, "All Teams");

  // Default to the latest Worlds edition so the Knockout Bracket immediately shines!
  if (years.length) $("#m-year").value = String(years[0].year);

  $("#m-year").onchange = () => { renderBracket(); renderFeed(); };
  $("#m-team").onchange = renderFeed;
  $("#stage-tabs").onclick = (e) => {
    if (e.target.dataset.stage === undefined) return;
    selectedStage = e.target.dataset.stage;
    $$("#stage-tabs button").forEach((b) => b.classList.toggle("active", b.dataset.stage === selectedStage));
    renderFeed();
  };

  renderBracket();
  renderFeed();
}

loadMatches();
