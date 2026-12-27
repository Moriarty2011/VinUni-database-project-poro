// Hextech Admin Operations Console: CRUD with visual badges, Broadcast Draft Room, and JSON Audit Viewer

initNav("admin");

const ROLES = ["TOP", "JNG", "MID", "BOT", "SUP"];
const ref = (resource, id, label) => ({ resource, id, label });
const tournament = ref("tournaments", "tournament_id", (r) => r.name);
const team = ref("teams", "team_id", (r) => `${r.team_tag} — ${r.team_name}`);

const ENTITIES = {
  tournaments: { pk: ["tournament_id"], fields: { name: "text", year: "number", host_region: "text", patch_version: "text", draft_mode: ["STANDARD", "FEARLESS"] } },
  stages: { pk: ["stage_id"], fields: { tournament_id: tournament, stage_name: ["Play-In", "Swiss", "Knockout"], format: "text" } },
  teams: { pk: ["team_id"], fields: { team_name: "text", team_tag: "text", region: "text" } },
  players: { pk: ["player_id"], fields: { ign: "text", real_name: "text", nationality: "text", primary_role: ROLES } },
  rosters: {
    pk: ["tournament_id", "team_id", "player_id"],
    fields: {
      tournament_id: tournament,
      team_id: team,
      player_id: ref("players", "player_id", (r) => `${r.ign} (#${r.player_id})`),
      assigned_role: ROLES,
      is_starter: ["1", "0"],
    },
  },
  champions: { pk: ["champion_id"], fields: { champion_name: "text", primary_class: "text", damage_type: ["AD", "AP", "MIXED", "TRUE"], release_patch: "text" } },
  series: {
    pk: ["series_id"],
    fields: {
      stage_id: ref("stages", "stage_id", (r) => `${r.tournament} · ${r.stage_name}`),
      series_round: "text",
      team1_id: team,
      team2_id: team,
      best_of: ["1", "3", "5"],
      scheduled_date: "date",
    },
  },
  games: { pk: ["game_id"], noAdd: true, fields: { duration_sec: "number", played_at: "datetime-local" } },
};

let current = "tournaments";
let page = 1;
let sort = "";
let order = "asc";

async function all(resource) {
  const out = [];
  for (let p = 1; ; p++) {
    const d = await api(`/api/${resource}?limit=500&page=${p}`);
    out.push(...d.rows);
    if (out.length >= d.total || !d.rows.length) return out;
  }
}

const CELL_RENDERERS = {
  team_tag: (v, r) => teamChip(v, r.team_name || "", r.region || "", "xs"),
  team1: (v) => teamChip(v, "", "", "xs"),
  team2: (v) => teamChip(v, "", "", "xs"),
  blue: (v) => teamChip(v, "", "", "xs"),
  red: (v) => teamChip(v, "", "", "xs"),
  winner: (v) => (v ? teamChip(v, "", "", "xs") : "–"),
  champion_name: (v) => champChip(v, "", "xs"),
  region: (v) => regionBadge(v),
  draft_mode: (v) => draftModeBadge(v),
  damage_type: (v) => damageBadge(v),
  primary_role: (v) => roleBadge(v),
  assigned_role: (v) => roleBadge(v),
  status: (v) => el("span", { className: `status-pill status-${String(v || "").toLowerCase()}`, textContent: v }),
  is_starter: (v) => el("span", { className: v ? "status-pill status-completed" : "status-pill status-scheduled", textContent: v ? "Starter" : "Sub" }),
  duration_sec: (v) => `${formatDuration(v)} (${v}s)`,
};

async function load() {
  $("#crud-title").textContent = `Manage ${title(current)}`;
  const q = new URLSearchParams({ q: $("#search").elements.q.value, page, sort, order, limit: 25 });
  const data = await api(`/api/${current}?${q}`);
  table($("#rows"), data.rows, {
    sortCol: sort,
    sortDir: order,
    render: CELL_RENDERERS,
    onSort: (col) => {
      order = sort === col && order === "asc" ? "desc" : "asc";
      sort = col;
      page = 1;
      load();
    },
    actions: (row) => [
      el("button", { type: "button", className: "hex-btn", textContent: "Edit", onclick: () => edit(row) }),
      el("button", { type: "button", className: "danger", textContent: "Delete", onclick: () => remove(row) }),
    ],
  });
  const pages = Math.max(1, Math.ceil(data.total / data.limit));
  $("#pages").textContent = `Page ${page} of ${pages} · ${formatNumber(data.total)} rows`;
  $("#prev").disabled = page <= 1;
  $("#next").disabled = page >= pages;
}

const keyOf = (row) => ENTITIES[current].pk.map((k) => row[k]).join(":");

async function edit(row) {
  const cfg = ENTITIES[current];
  const name = current;
  const inputs = [];

  for (const [field, type] of Object.entries(cfg.fields)) {
    if (row && cfg.pk.includes(field)) continue;
    let input;
    if (Array.isArray(type)) {
      input = el("select", { name: field });
      fill(input, type, (v) => v, (v) => (field === "is_starter" ? (v === "1" ? "Yes (Starter)" : "No (Substitute)") : v));
    } else if (typeof type === "object") {
      input = el("select", { name: field, required: true });
      fill(input, await all(type.resource), (r) => r[type.id], type.label, "Choose…");
    } else {
      input = el("input", { name: field, type });
      if (type === "datetime-local") input.step = 1;
    }
    if (row) {
      input.value = String(row[field] ?? "").replace(type === "datetime-local" ? " " : "", type === "datetime-local" ? "T" : "");
    }
    inputs.push(el("label", {}, title(field), input));
  }
  if (name !== current) return;

  const modalForm = el("form", { className: "bar", style: { flexDirection: "column", alignItems: "stretch", gap: "12px" } },
    el("div", { className: "modal-two-col" }, ...inputs),
    el("div", { style: { display: "flex", gap: "10px", justifyContent: "flex-end", marginTop: "6px" } },
      el("button", { type: "button", textContent: "Cancel", onclick: closeModal }),
      el("button", { className: "primary", textContent: row ? "Save Changes" : `Create ${title(name).replace(/s$/, "")}` })));

  modalForm.onsubmit = async (e) => {
    e.preventDefault();
    try {
      const body = Object.fromEntries(new FormData(modalForm));
      await api(row ? `/api/${name}/${keyOf(row)}` : `/api/${name}`, row ? "PUT" : "POST", body);
      closeModal();
      message("Saved successfully.");
      load();
    } catch (err) {
      message(err.message, true);
    }
  };

  openModal(
    el("div", {},
      el("div", { className: "eyebrow", textContent: `worlds_admin · ${title(name)}` }),
      el("h2", { style: { margin: "2px 0 0" }, textContent: row ? `Edit Record #${keyOf(row)}` : `Create New ${title(name).replace(/s$/, "")}` })),
    modalForm
  );
}

async function remove(row) {
  if (!confirm(`Delete this ${current} record (${keyOf(row)})?`)) return;
  try {
    await api(`/api/${current}/${keyOf(row)}`, "DELETE");
    message("Record deleted.");
    load();
  } catch (err) {
    message(err.message, true);
  }
}

// ---------- Broadcast Draft Room (Record Match) ----------
let entry = null;

async function loadSeriesList() {
  const open = (await all("series")).filter((s) => ["SCHEDULED", "IN_PROGRESS"].includes(s.status));
  fill(
    $("#series"),
    open,
    (s) => s.series_id,
    (s) => `#${s.series_id} · ${s.year} ${s.series_round}: ${s.team1} vs ${s.team2} (Bo${s.best_of})`,
    open.length ? "Choose an unfinished series…" : "No unfinished series — create one under Series"
  );
  $("#game").hidden = true;
  $("#status-form").hidden = true;
  $("#series-banner").hidden = true;
  $("#fearless-lock-tray").hidden = true;
}

async function chooseSeries() {
  const id = $("#series").value;
  $("#game").hidden = $("#status-form").hidden = $("#series-banner").hidden = $("#fearless-lock-tray").hidden = true;
  if (!id) return;

  entry = await api(`/api/series/${id}/entry`);
  const s = entry.series;
  const teams = [
    { id: s.team1_id, tag: s.team1 },
    { id: s.team2_id, tag: s.team2 },
  ];
  const f = $("#game").elements;
  $("#game").reset();
  fill(f.blue_team_id, teams, (t) => t.id, (t) => t.tag);
  fill(f.winner_id, teams, (t) => t.id, (t) => t.tag, "None (Remake)");
  fill($("#walk-winner"), teams, (t) => t.id, (t) => t.tag);
  f.game_number.value = entry.next_game_number;
  f.duration_sec.value = 1860;

  // Broadcast Series Header Banner with Logos
  const banner = $("#series-banner");
  banner.hidden = false;
  banner.replaceChildren(
    el("div", { className: "lobby-banner", style: { marginBottom: "14px" } },
      el("div", { className: "lobby-side" },
        teamLogoNode(s.team1, "", "", "md"),
        el("strong", { style: { fontFamily: "var(--font-display)", fontSize: "16px" }, textContent: s.team1 })),
      el("div", { className: "lobby-score-center" },
        el("div", { style: { display: "flex", gap: "8px", justifyContent: "center", alignItems: "center", marginBottom: "4px" } },
          draftModeBadge(entry.draft_mode),
          el("span", { className: `status-pill status-${String(s.status || "").toLowerCase()}`, textContent: s.status })),
        el("div", { className: "note", textContent: `${s.year} · ${s.stage_name} · ${s.series_round} (Bo${s.best_of}) · Game ${entry.next_game_number}` })),
      el("div", { className: "lobby-side right" },
        teamLogoNode(s.team2, "", "", "md"),
        el("strong", { style: { fontFamily: "var(--font-display)", fontSize: "16px" }, textContent: s.team2 })))
  );

  // Live Fearless Lockout Tray (keeps locked champions selectable with warning tag so admin can demo MySQL SIGNAL 1644!)
  const tray = $("#fearless-lock-tray");
  if (entry.draft_mode === "FEARLESS" && entry.used_champions.length) {
    tray.hidden = false;
    tray.replaceChildren(
      el("span", { className: "mode-pill mode-fearless", textContent: `FEARLESS LOCKED (${entry.used_champions.length})` }),
      ...entry.used_champions.map((name) =>
        el("span", { className: "fearless-chip" },
          champAvatar(name, "xs", true),
          el("span", { textContent: name }))),
      el("span", { className: "note", style: { marginLeft: "auto" }, textContent: "Selecting a locked champion triggers MySQL Fearless Draft rejection." })
    );
  } else {
    tray.hidden = true;
  }

  $("#game").hidden = false;
  $("#status-form").hidden = false;
  buildDraft();
}

function buildDraft() {
  const s = entry.series;
  const f = $("#game").elements;
  const blue = +f.blue_team_id.value;
  const red = blue === s.team1_id ? s.team2_id : s.team1_id;
  const tag = (id) => (id === s.team1_id ? s.team1 : s.team2);
  const usedSet = new Set(entry.draft_mode === "FEARLESS" ? entry.used_champions : []);
  const champById = Object.fromEntries(entry.champions.map((c) => [String(c.champion_id), c.champion_name]));

  $("#red").value = tag(red);

  const championSelect = (blank, onPick) => {
    const sel = el("select");
    fill(
      sel,
      entry.champions,
      (c) => c.champion_id,
      (c) => (usedSet.has(c.champion_name) ? `${c.champion_name} [FEARLESS LOCKED]` : c.champion_name),
      blank
    );
    if (onPick) sel.onchange = () => onPick(champById[sel.value] || "");
    return sel;
  };

  const number = (key) => Object.assign(el("input", { type: "number", min: 0, value: 0 }), { name: key });
  const STATS = ["kills", "deaths", "assists", "gold_earned", "minion_kills", "monster_kills", "damage_to_champions", "vision_score"];

  $("#draft").replaceChildren(
    ...[blue, red].map((teamId, side) => {
      const roster = entry.roster.filter((r) => r.team_id === teamId);
      const sideName = side ? "red" : "blue";

      // Tournament Ban Order: Blue 1,3,5,8,10 | Red 2,4,6,7,9
      const bans = (side ? [2, 4, 6, 7, 9] : [1, 3, 5, 8, 10]).map((turn) => {
        const preview = el("span", { className: "champ-avatar champ-avatar-xs" });
        const sel = championSelect("No ban", (cname) => {
          preview.replaceChildren();
          if (cname) preview.replaceWith(Object.assign(champAvatar(cname, "xs", true), { dataset: { slot: turn } }));
        });
        sel.className = "ban";
        sel.dataset.turn = turn;
        sel.dataset.team = teamId;
        const slotHead = el("div", { className: "ban-slot-top" }, el("span", { textContent: `Ban #${turn}` }), preview);
        sel.onchange = () => {
          const cname = champById[sel.value];
          slotHead.replaceChildren(
            el("span", { textContent: `Ban #${turn}` }),
            cname ? champAvatar(cname, "xs", true) : el("span", { className: "muted", textContent: "–" })
          );
        };
        return el("div", { className: "ban-slot-box" }, slotHead, sel);
      });

      const picks = ROLES.map((role) => {
        const player = el("select", { name: "player_id" });
        fill(player, roster, (r) => r.player_id, (r) => `${r.ign}${r.is_starter ? "" : " (sub)"}`, "Player…");
        const starter = roster.find((r) => r.assigned_role === role && r.is_starter);
        if (starter) player.value = starter.player_id;

        const iconSlot = el("span", { style: { display: "inline-flex", alignItems: "center", gap: "6px" } });
        const champ = championSelect("Champion…");
        champ.name = "champion_id";
        champ.onchange = () => {
          const cname = champById[champ.value];
          iconSlot.replaceChildren(cname ? champAvatar(cname, "xs", usedSet.has(cname)) : null, champ);
        };
        iconSlot.append(champ);

        const tr = el("tr", { className: "pick", dataset: { team: teamId, role } },
          el("td", {}, roleBadge(role, false)),
          el("td", {}, player),
          el("td", {}, iconSlot),
          ...STATS.map((k) => el("td", {}, number(k)))
        );
        return tr;
      });

      const head = el("tr", {},
        ...["Role", "Player", "Champion", "K", "D", "A", "Gold", "Minions", "Monsters", "Damage", "Vision"].map((h) =>
          el("th", { textContent: h, className: "no-sort" })
        )
      );

      return el("div", { className: `draft-side-panel side-${sideName}` },
        el("div", { className: "draft-side-header" },
          el("span", { style: { display: "inline-flex", alignItems: "center", gap: "10px" } },
            teamLogoNode(tag(teamId), "", "", "sm"),
            el("h3", { style: { margin: 0, color: side ? "#fb7185" : "#60a5fa" }, textContent: `${side ? "RED SIDE" : "BLUE SIDE"} · ${tag(teamId)}` })),
          el("span", { className: "note", textContent: `${roster.length} roster players` })),
        el("div", { className: "draft-bans-grid" }, ...bans),
        el("div", { className: "scroll" }, el("table", { className: "hex-table" }, el("thead", {}, head), el("tbody", {}, ...picks))));
    })
  );
}

function collectGame() {
  const s = entry.series;
  const form = $("#game");
  const f = form.elements;
  const blue = +f.blue_team_id.value;
  const stats = [...form.querySelectorAll("tr.pick")]
    .map((tr) => {
      const values = Object.fromEntries(
        [...tr.querySelectorAll("input,select")].map((i) => [i.name, i.value === "" ? null : +i.value])
      );
      return { ...values, team_id: +tr.dataset.team, position: tr.dataset.role };
    })
    .filter((p) => p.player_id && p.champion_id);
  const bans = [...form.querySelectorAll("select.ban")]
    .filter((b) => b.value)
    .map((b) => ({ ban_turn: +b.dataset.turn, team_id: +b.dataset.team, champion_id: +b.value }));

  return {
    series_id: s.series_id,
    game_number: +f.game_number.value,
    blue_team_id: blue,
    red_team_id: blue === s.team1_id ? s.team2_id : s.team1_id,
    status: f.status.value,
    winner_id: f.status.value === "REMAKE" ? null : +f.winner_id.value || null,
    duration_sec: +f.duration_sec.value,
    played_at: f.played_at.value.replace("T", " ") || null,
    bans,
    stats,
  };
}

// ---------- Formatted Audit Log ----------
async function loadAudit() {
  const q = new URLSearchParams([...new FormData($("#audit-form"))].filter(([, v]) => v));
  const rows = (await api(`/api/audit?${q}`)).rows;
  table($("#audit-rows"), rows, {
    labels: { log_id: "ID", changed_at: "Timestamp", table_name: "Table", record_id: "Record", action_type: "Action", changed_by: "Admin", details: "Change Snapshot" },
    render: {
      action_type: (v) => {
        const cls = v === "INSERT" ? "status-completed" : v === "UPDATE" ? "status-scheduled" : "status-cancelled";
        return el("span", { className: `status-pill ${cls}`, textContent: v });
      },
      details: (v) => {
        if (!v) return "–";
        try {
          const obj = typeof v === "string" ? JSON.parse(v) : v;
          return el("div", { className: "json-chips" },
            ...Object.entries(obj).map(([k, val]) =>
              el("span", { className: "json-chip" },
                el("b", { textContent: k + ":" }),
                el("span", { textContent: String(val ?? "null") })))
          );
        } catch {
          return String(v);
        }
      },
    },
  });
}

function show(name) {
  message("");
  $$("#tabs button").forEach((b) => b.classList.toggle("active", b.dataset.tab === name));
  $("#crud").hidden = !ENTITIES[name];
  $("#record").hidden = name !== "record";
  $("#audit").hidden = name !== "audit";
  if (ENTITIES[name]) {
    current = name;
    page = 1;
    sort = "";
    order = "asc";
    $("#search").reset();
    $("#add").hidden = !!ENTITIES[name].noAdd;
    load();
  } else if (name === "record") {
    loadSeriesList();
  } else {
    loadAudit();
  }
}

(async () => {
  if (!(await api("/api/me")).username) return (location.href = "login.html");
  const tabs = [...Object.keys(ENTITIES), "record", "audit"];
  $("#tabs").replaceChildren(
    ...tabs.map((t) =>
      el("button", {
        type: "button",
        dataset: { tab: t },
        textContent: t === "record" ? "Record Match" : t === "audit" ? "Audit Log" : title(t),
        onclick: () => show(t),
      })
    )
  );
  $("#logout").onclick = async () => {
    await api("/api/logout", "POST", {});
    location.href = "index.html";
  };
  $("#search").onsubmit = (e) => {
    e.preventDefault();
    page = 1;
    load();
  };
  $("#add").onclick = () => edit(null);
  $("#prev").onclick = () => { page--; load(); };
  $("#next").onclick = () => { page++; load(); };
  $("#series").onchange = chooseSeries;
  $("#game").elements.blue_team_id.onchange = buildDraft;
  $("#game").onsubmit = async (e) => {
    e.preventDefault();
    try {
      const result = await api("/api/games/record", "POST", collectGame());
      await loadSeriesList();
      if (result.series_status === "IN_PROGRESS") {
        $("#series").value = result.series_id;
        await chooseSeries();
      }
      message(`Game saved! Series score ${result.team1_wins}–${result.team2_wins} (${result.series_status}).`);
    } catch (err) {
      message(err.message, true);
    }
  };
  $("#set-status").onclick = async () => {
    const status = $("#new-status").value;
    if (!confirm(`Set this series to ${status}?`)) return;
    try {
      await api(`/api/series/${$("#series").value}/status`, "POST", {
        status,
        winner_id: status === "WALKOVER" ? +$("#walk-winner").value : null,
      });
      await loadSeriesList();
      message(`Series status updated to ${status}.`);
    } catch (err) {
      message(err.message, true);
    }
  };
  $("#audit-form").onsubmit = (e) => {
    e.preventDefault();
    loadAudit();
  };
  show("tournaments");
})();
