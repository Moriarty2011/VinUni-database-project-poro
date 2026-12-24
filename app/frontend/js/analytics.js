const form = $("#filters");
let tab = "champions", rows = [], latest = 0;
const NOTES = {
  champions: "Completed games only. Presence = picks + bans ÷ games (bans have no lane).",
  teams: "Series and game records. Champion and lane filters do not apply. Click a team to see its players.",
  players: "Completed games only. Click a player for a per-champion breakdown.",
};
const params = () => new URLSearchParams([...new FormData(form)].filter(([, v]) => v));

async function refresh() {
  const ticket = ++latest;
  $("#note").textContent = NOTES[tab];
  $("#detail").hidden = true;
  const data = await api(`/api/stats/${tab}?${params()}`);
  if (ticket !== latest) return; // a newer filter change is already loading
  message("");
  rows = data.rows;
  table($("#board"), rows, {
    hide: ["player_id", "team_id"],
    onRow: tab === "players" ? showPlayer : tab === "teams" ? showTeam : null,
  });
}
function selectTab(name) {
  tab = name;
  document.querySelectorAll("#tabs button").forEach((b) => b.classList.toggle("active", b.dataset.tab === name));
  refresh();
}
async function showPlayer(row) {
  const p = new URLSearchParams([...params()].filter(([k]) => ["year", "stage", "patch"].includes(k)));
  const data = await api(`/api/stats/players/${row.player_id}?${p}`);
  $("#detail").hidden = false;
  $("#detail-title").textContent = [data.player.ign, data.player.primary_role, data.player.nationality].filter(Boolean).join(" · ");
  table($("#detail-body"), data.rows);
  $("#detail").scrollIntoView({ behavior: "smooth" });
}
function showTeam(row) {
  form.elements.team.value = row.team_id;
  selectTab("players");
}

(async () => {
  const o = await api("/api/stats/options");
  const f = form.elements;
  fill(f.year, o.tournaments, (t) => t.year, (t) => t.year, "All");
  fill(f.patch, o.tournaments, (t) => t.patch_version, (t) => t.patch_version, "All");
  fill(f.stage, o.stages, (s) => s, (s) => s, "All");
  fill(f.position, o.positions, (s) => s, (s) => s, "All");
  fill(f.team, o.teams, (t) => t.team_id, (t) => t.team_tag, "All");
  fill(f.champion, o.champions, (c) => c.champion_id, (c) => c.champion_name, "All");
  form.onchange = refresh;
  form.onreset = () => setTimeout(refresh);
  $("#tabs").onclick = (e) => e.target.dataset.tab && selectTab(e.target.dataset.tab);
  $("#csv").onclick = () => downloadCsv(`${tab}.csv`, rows);
  refresh();
})();
