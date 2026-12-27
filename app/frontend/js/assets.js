// League of Legends visual assets: Team Logos, Riot Data Dragon Champion Portraits,
// Role SVGs, Regional styling, and Meta Tier helpers. All DOM nodes are XSS-safe.

const DDRAGON_VER = "16.24.1";

const CHAMP_ID_OVERRIDES = {
  "bel'veth": "Belveth",
  "cho'gath": "Chogath",
  "dr. mundo": "DrMundo",
  "jarvan iv": "JarvanIV",
  "k'sante": "KSante",
  "kai'sa": "Kaisa",
  "kha'zix": "Khazix",
  "kog'maw": "KogMaw",
  "leblanc": "Leblanc",
  "lee sin": "LeeSin",
  "miss fortune": "MissFortune",
  "nunu & willump": "Nunu",
  "rek'sai": "RekSai",
  "renata glasc": "Renata",
  "tahm kench": "TahmKench",
  "twisted fate": "TwistedFate",
  "vel'koz": "Velkoz",
  "wukong": "MonkeyKing",
  "xin zhao": "XinZhao",
};

const KNOWN_TEAM_LOGOS = new Set([
  "100", "AL", "BLG", "C9", "CFO", "DK", "FLY", "FNC", "FUR", "G2", "GAM",
  "GEN", "HLE", "IG", "KC", "KT", "LNG", "LOS", "LYON", "MDK", "MKOI",
  "MVK", "MVKE", "PNG", "PSG", "R7", "SHG", "T1", "TES", "TL", "TSW",
  "VKS", "WBG",
]);

const REGION_META = {
  LCK:   { color: "#38bdf8", bg: "rgba(56, 189, 248, 0.14)", label: "LCK" },
  LPL:   { color: "#f43f5e", bg: "rgba(244, 63, 94, 0.14)",  label: "LPL" },
  LEC:   { color: "#2dd4bf", bg: "rgba(45, 212, 191, 0.14)", label: "LEC" },
  LCS:   { color: "#60a5fa", bg: "rgba(96, 165, 250, 0.14)", label: "LCS" },
  VCS:   { color: "#fbbf24", bg: "rgba(251, 191, 36, 0.16)", label: "VCS" },
  LCP:   { color: "#c084fc", bg: "rgba(192, 132, 252, 0.15)", label: "LCP" },
  PCS:   { color: "#a78bfa", bg: "rgba(167, 139, 250, 0.15)", label: "PCS" },
  CBLOL: { color: "#4ade80", bg: "rgba(74, 222, 128, 0.14)", label: "CBLOL" },
  LLA:   { color: "#fb923c", bg: "rgba(251, 146, 60, 0.15)", label: "LLA" },
};

const ROLE_ORDER = ["TOP", "JNG", "MID", "BOT", "SUP"];

const ROLE_LABELS = {
  TOP: "Top",
  JNG: "Jungle",
  MID: "Mid",
  BOT: "Bot",
  SUP: "Support",
};

// Clean geometric lane/role SVG paths (24x24 viewBox)
const ROLE_SVG_PATHS = {
  TOP: '<path d="M4 4h11l-3 3H7v5l-3 3V4z" fill="currentColor"/><path d="M20 20H9l3-3h5v-5l3-3v11z" fill="currentColor" opacity=".28"/><rect x="10.5" y="10.5" width="3" height="3" fill="currentColor" opacity=".45"/>',
  JNG: '<path d="M12 3c-2.5 3.6-4.2 6.8-4.2 9.8 0 2.5 1.4 4.5 3.2 5.7-.4-2.1.1-4.3 1-6.2.9 1.9 1.4 4.1 1 6.2 1.8-1.2 3.2-3.2 3.2-5.7C16.2 9.8 14.5 6.6 12 3z" fill="currentColor"/><path d="M5.5 9.5c-.7 3.5.7 7.1 3.7 9.4-1.3-2.5-1.6-5.2-.9-7.8l-2.8-1.6zm13 0l-2.8 1.6c.7 2.6.4 5.3-.9 7.8 3-2.3 4.4-5.9 3.7-9.4z" fill="currentColor" opacity=".55"/>',
  MID: '<path d="M4 17.5L17.5 4H20v2.5L6.5 20H4v-2.5z" fill="currentColor"/><path d="M4 4h7L8 7H7v1L4 11V4zm16 16h-7l3-3h1v-1l3-3v7z" fill="currentColor" opacity=".32"/>',
  BOT: '<path d="M20 20H9l3-3h5v-5l3-3v11z" fill="currentColor"/><path d="M4 4h11l-3 3H7v5l-3 3V4z" fill="currentColor" opacity=".28"/><rect x="10.5" y="10.5" width="3" height="3" fill="currentColor" opacity=".45"/>',
  SUP: '<path d="M12 3l3.2 3.2L12 9.4 8.8 6.2 12 3zm-8.5 6.2h6.2l-1.8 4.2-4.4-4.2zm17 0l-4.4 4.2-1.8-4.2h6.2zM9.8 11.2h4.4L12 21l-2.2-9.8z" fill="currentColor"/>',
};

function ddragonChampId(name) {
  if (!name) return "";
  const lower = String(name).trim().toLowerCase();
  if (CHAMP_ID_OVERRIDES[lower]) return CHAMP_ID_OVERRIDES[lower];
  return String(name).replace(/[^A-Za-z0-9]/g, "");
}

function champIconUrl(name) {
  const id = ddragonChampId(name);
  return id ? `https://ddragon.leagueoflegends.com/cdn/${DDRAGON_VER}/img/champion/${id}.png` : "";
}

function champSplashUrl(name) {
  const id = ddragonChampId(name);
  return id ? `https://ddragon.leagueoflegends.com/cdn/img/champion/splash/${id}_0.jpg` : "";
}

function teamLogoUrl(tag) {
  const clean = String(tag || "").trim().toUpperCase();
  if (KNOWN_TEAM_LOGOS.has(clean)) {
    return `assets/logos/${encodeURIComponent(clean)}.png`;
  }
  return null;
}

function svgEl(markup, className = "ico", viewBox = "0 0 24 24") {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", viewBox);
  svg.setAttribute("aria-hidden", "true");
  if (className) svg.setAttribute("class", className);
  // Only static trusted SVG icon paths defined in this file are inserted.
  svg.innerHTML = markup;
  return svg;
}

function poroCrestSvg(className = "brand-crest") {
  return svgEl(`
    <polygon points="12,1.5 21.5,7 21.5,17 12,22.5 2.5,17 2.5,7" fill="rgba(200,155,60,0.12)" stroke="#C89B3C" stroke-width="1.3"/>
    <path d="M7.2 9.2c-.8-1.5-.3-3 1-3.4.9-.3 1.7.4 2 1.2m6.6 2.2c.8-1.5.3-3-1-3.4-.9-.3-1.7.4-2 1.2" stroke="#F0E6D2" stroke-width="1.3" stroke-linecap="round" fill="none"/>
    <ellipse cx="12" cy="13.2" rx="5.2" ry="4.4" fill="#F0E6D2"/>
    <circle cx="10.1" cy="12.5" r=".95" fill="#0A1428"/>
    <circle cx="13.9" cy="12.5" r=".95" fill="#0A1428"/>
    <path d="M10.7 14.5c.4.8 2.2.8 2.6 0 .2 1.2-.5 2.3-1.3 2.3s-1.5-1.1-1.3-2.3z" fill="#E84057"/>
    <path d="M9.6 5.2L12 3.3l2.4 1.9-.9 1.6h-3l-.9-1.6z" fill="#C89B3C"/>
  `, className);
}

function roleBadge(role, showLabel = true) {
  const r = String(role || "").toUpperCase();
  const wrap = document.createElement("span");
  wrap.className = `role-pill role-${r.toLowerCase()}`;
  if (ROLE_SVG_PATHS[r]) {
    wrap.append(svgEl(ROLE_SVG_PATHS[r], "role-ico"));
  }
  if (showLabel) {
    const t = document.createElement("span");
    t.textContent = r;
    wrap.append(t);
  }
  wrap.title = ROLE_LABELS[r] || r;
  return wrap;
}

function regionBadge(region) {
  const r = String(region || "INT").toUpperCase();
  const meta = REGION_META[r] || { color: "#c89b3c", bg: "rgba(200,155,60,0.14)", label: r };
  const span = document.createElement("span");
  span.className = "region-pill";
  span.style.color = meta.color;
  span.style.background = meta.bg;
  span.style.borderColor = meta.color + "55";
  span.textContent = meta.label;
  return span;
}

function draftModeBadge(mode) {
  const m = String(mode || "STANDARD").toUpperCase();
  const span = document.createElement("span");
  span.className = `mode-pill mode-${m.toLowerCase()}`;
  span.textContent = m === "FEARLESS" ? "FEARLESS DRAFT" : "STANDARD DRAFT";
  return span;
}

function damageBadge(type) {
  const d = String(type || "").toUpperCase();
  if (!d) return document.createTextNode("");
  const span = document.createElement("span");
  span.className = `dmg-pill dmg-${d.toLowerCase()}`;
  span.textContent = d;
  return span;
}

function teamLogoNode(tag, name = "", region = "", size = "sm") {
  const wrap = document.createElement("span");
  wrap.className = `team-logo team-logo-${size}`;
  wrap.title = name ? `${name} (${tag})` : tag;

  const fallback = () => {
    wrap.replaceChildren();
    const meta = REGION_META[String(region || "").toUpperCase()] || { color: "#C89B3C" };
    const shield = document.createElement("span");
    shield.className = "team-crest-fallback";
    shield.style.borderColor = meta.color;
    shield.style.color = meta.color;
    shield.textContent = String(tag || "?").slice(0, 4);
    wrap.append(shield);
  };

  const url = teamLogoUrl(tag);
  if (!url) {
    fallback();
    return wrap;
  }

  const img = document.createElement("img");
  img.src = url;
  img.alt = name || tag || "Team logo";
  img.loading = "lazy";
  img.decoding = "async";
  img.onerror = fallback;
  wrap.append(img);
  return wrap;
}

function teamChip(tag, name = "", region = "", size = "sm", showFullName = false) {
  const chip = document.createElement("span");
  chip.className = "entity-chip team-chip";
  chip.append(teamLogoNode(tag, name, region, size));
  const text = document.createElement("span");
  text.className = "entity-label";
  const strong = document.createElement("strong");
  strong.textContent = showFullName && name ? name : tag;
  text.append(strong);
  if (showFullName && name && tag) {
    const sub = document.createElement("small");
    sub.textContent = tag;
    text.append(sub);
  }
  chip.append(text);
  return chip;
}

function champAvatar(name, size = "sm", banned = false) {
  const wrap = document.createElement("span");
  wrap.className = `champ-avatar champ-avatar-${size}${banned ? " is-banned" : ""}`;
  wrap.title = name || "";

  const fallback = () => {
    wrap.replaceChildren();
    const fb = document.createElement("span");
    fb.className = "champ-fallback";
    fb.textContent = String(name || "?").slice(0, 2).toUpperCase();
    wrap.append(fb);
  };

  const url = champIconUrl(name);
  if (!url) {
    fallback();
    return wrap;
  }

  const img = document.createElement("img");
  img.src = url;
  img.alt = name || "Champion";
  img.loading = "lazy";
  img.decoding = "async";
  img.onerror = fallback;
  wrap.append(img);
  return wrap;
}

function champChip(name, subtext = "", size = "sm") {
  const chip = document.createElement("span");
  chip.className = "entity-chip champ-chip";
  chip.append(champAvatar(name, size));
  const text = document.createElement("span");
  text.className = "entity-label";
  const strong = document.createElement("strong");
  strong.textContent = name;
  text.append(strong);
  if (subtext) {
    const sub = document.createElement("small");
    sub.textContent = subtext;
    text.append(sub);
  }
  chip.append(text);
  return chip;
}

function computeTier(winRate, presencePct, gamesPicked) {
  const wr = Number(winRate) || 0;
  const pr = Number(presencePct) || 0;
  const gp = Number(gamesPicked) || 0;
  const score = pr * 0.62 + (wr - 40) * 0.85 + Math.min(gp, 25) * 0.8;
  if (pr >= 55 && wr >= 52) return "S+";
  if (score >= 46 || (pr >= 45 && wr >= 48)) return "S";
  if (score >= 30) return "A";
  if (score >= 16) return "B";
  return "C";
}

function tierBadge(tier) {
  const t = String(tier || "B");
  const cls = t === "S+" ? "splus" : t.toLowerCase();
  const span = document.createElement("span");
  span.className = `tier-badge tier-${cls}`;
  span.textContent = t;
  return span;
}

function wrBar(pct, wins, total) {
  const val = pct == null ? null : Number(pct);
  const wrap = document.createElement("div");
  wrap.className = "metric-bar";
  const top = document.createElement("div");
  top.className = "metric-bar-head";
  const num = document.createElement("span");
  num.className = val == null ? "muted" : val >= 55 ? "val-high" : val >= 50 ? "val-good" : val < 45 ? "val-low" : "";
  num.textContent = val == null ? "–" : `${val.toFixed(1)}%`;
  top.append(num);
  if (wins != null && total != null) {
    const rec = document.createElement("small");
    rec.className = "muted";
    rec.textContent = `${wins}W-${Math.max(0, total - wins)}L`;
    top.append(rec);
  }
  const track = document.createElement("div");
  track.className = "bar-track";
  const fill = document.createElement("div");
  fill.className = `bar-fill ${val >= 55 ? "fill-gold" : val >= 50 ? "fill-hex" : val < 45 ? "fill-red" : "fill-blue"}`;
  fill.style.width = `${Math.max(0, Math.min(100, val || 0))}%`;
  track.append(fill);
  wrap.append(top, track);
  return wrap;
}

function presenceBar(pct, picks, bans) {
  const val = Number(pct) || 0;
  const wrap = document.createElement("div");
  wrap.className = "metric-bar";
  const top = document.createElement("div");
  top.className = "metric-bar-head";
  const num = document.createElement("span");
  num.className = val >= 60 ? "val-high" : "";
  num.textContent = `${val.toFixed(1)}%`;
  top.append(num);
  if (picks != null && bans != null) {
    const pb = document.createElement("small");
    pb.className = "muted";
    pb.textContent = `${picks}P / ${bans}B`;
    top.append(pb);
  }
  const track = document.createElement("div");
  track.className = "bar-track";
  const fill = document.createElement("div");
  fill.className = `bar-fill ${val >= 65 ? "fill-gold" : "fill-hex"}`;
  fill.style.width = `${Math.max(0, Math.min(100, val))}%`;
  track.append(fill);
  wrap.append(top, track);
  return wrap;
}

function formatDuration(sec) {
  if (sec == null || isNaN(sec)) return "–";
  const s = Math.max(0, Math.round(Number(sec)));
  const m = Math.floor(s / 60);
  const rem = s % 60;
  return `${m}:${String(rem).padStart(2, "0")}`;
}

function formatNumber(n) {
  if (n == null || isNaN(n)) return "–";
  return Number(n).toLocaleString("en-US");
}
