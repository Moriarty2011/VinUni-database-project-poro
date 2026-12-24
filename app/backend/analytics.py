"""Read-only statistics. Public visitors run these as the public_viewer account."""
from collections import defaultdict

from flask import Blueprint, abort, jsonify, request

from db import connect, query

bp = Blueprint("analytics", __name__, url_prefix="/api/stats")

JOINS = ("JOIN Game g USING (game_id) JOIN Match_Series ms USING (series_id) "
         "JOIN Tournament_Stage ts USING (stage_id) JOIN Tournament t USING (tournament_id) ")
ROLE_PAIRS = {"JNG-MID": ("JNG", "MID"), "BOT-SUP": ("BOT", "SUP")}


def where_from(columns, base=()):
    """Build WHERE from the request, using only the columns this query supports."""
    clauses, params = list(base), []
    for arg, column in columns.items():
        if request.args.get(arg):
            clauses.append(f"{column} = %s")
            params.append(request.args[arg])
    return (" WHERE " + " AND ".join(clauses) if clauses else ""), params


SCOPE = {"year": "t.year", "stage": "ts.stage_name", "patch": "t.patch_version"}
DONE = ["g.status = 'COMPLETED'"]

PLAYER_METRICS = """
    COUNT(*) AS games_picked,
    CAST(SUM(p.team_id = g.winner_id) AS SIGNED) AS wins,
    ROUND(100 * SUM(p.team_id = g.winner_id) / COUNT(*), 2) AS win_rate_pct,
    ROUND((SUM(p.kills) + SUM(p.assists)) / GREATEST(SUM(p.deaths), 1), 2) AS kda_ratio,
    ROUND(AVG((p.minion_kills + p.monster_kills) / NULLIF(g.duration_sec / 60.0, 0)), 2) AS avg_cs_per_min,
    ROUND(AVG(p.damage_to_champions / NULLIF(g.duration_sec / 60.0, 0)), 1) AS avg_damage_per_min,
    ROUND(AVG(p.vision_score / NULLIF(g.duration_sec / 60.0, 0)), 2) AS avg_vision_per_min
"""


def presence(conn):
    """Pick/ban presence per (year, champion_id). Bans have no lane, so lane filters don't apply."""
    where, params = where_from(SCOPE, DONE)
    team = request.args.get("team")
    games_sql = ("SELECT t.year, COUNT(*) AS n FROM Game g JOIN Match_Series ms USING (series_id) "
                 "JOIN Tournament_Stage ts USING (stage_id) JOIN Tournament t USING (tournament_id)" + where)
    games_params = list(params)
    if team:
        games_sql += " AND %s IN (g.blue_team_id, g.red_team_id)"
        games_params.append(team)
        where += " AND x.team_id = %s"
        params = params + [team]
    games = {r["year"]: r["n"] for r in query(conn, games_sql + " GROUP BY t.year", games_params)}
    counts = defaultdict(lambda: [0, 0])
    for slot, table in enumerate(("Player_Game_Stats", "Game_Ban")):
        rows = query(conn, f"SELECT t.year, x.champion_id, COUNT(*) AS n FROM {table} x {JOINS}{where} "
                           "GROUP BY t.year, x.champion_id", params)
        for r in rows:
            counts[(r["year"], r["champion_id"])][slot] = r["n"]
    return games, counts


@bp.get("/options")
def options():
    with connect() as conn:
        return jsonify(
            tournaments=query(conn, "SELECT year, patch_version FROM Tournament ORDER BY year"),
            stages=["Play-In", "Swiss", "Knockout"],
            positions=["TOP", "JNG", "MID", "BOT", "SUP"],
            teams=query(conn, "SELECT team_id, team_tag, team_name FROM Team ORDER BY team_tag"),
            champions=query(conn, "SELECT champion_id, champion_name FROM Champion ORDER BY champion_name"))


@bp.get("/champions")
def champions():
    with connect() as conn:
        if not request.args.get("stage") and not request.args.get("team"):
            where, params = where_from({"year": "tournament_year", "patch": "patch_version",
                                        "champion": "champion_id", "position": "position"})
            rows = query(conn,
                         "SELECT tournament_year AS year, champion_id, champion_name, position, games_picked, "
                         "CAST(wins AS SIGNED) AS wins, win_rate_pct, kda_ratio, avg_cs_per_min, avg_damage_per_min, "
                         "avg_vision_score FROM v_champion_pos_stats" + where, params)
        else:  # the view has no stage or team column, so apply the same formulas to the base tables
            where, params = where_from({**SCOPE, "team": "p.team_id", "champion": "p.champion_id",
                                        "position": "p.position"}, DONE)
            rows = query(conn,
                         "SELECT t.year, p.champion_id, c.champion_name, p.position, "
                         + PLAYER_METRICS.replace("ROUND(AVG(p.vision_score / NULLIF(g.duration_sec / 60.0, 0)), 2) AS avg_vision_per_min",
                                                  "ROUND(AVG(p.vision_score), 1) AS avg_vision_score")
                         + f"FROM Player_Game_Stats p {JOINS}JOIN Champion c USING (champion_id){where} "
                           "GROUP BY t.year, p.champion_id, c.champion_name, p.position", params)
        games, counts = presence(conn)
    for r in rows:
        picks, bans = counts[(r["year"], r["champion_id"])]
        r["presence_pct"] = round(100 * (picks + bans) / games[r["year"]], 2)
        del r["champion_id"]
    rows.sort(key=lambda r: (-r["games_picked"], r["champion_name"]))
    return jsonify(rows=rows)


@bp.get("/teams")
def teams():
    with connect() as conn:
        if not request.args.get("stage"):
            where, params = where_from({"year": "v.tournament_year", "patch": "t.patch_version", "team": "v.team_id"})
            rows = query(conn,
                         "SELECT v.tournament_year AS year, v.team_id, v.team_tag, v.team_name, v.region, "
                         "v.series_wins, v.series_losses, v.series_win_rate_pct, v.game_wins, v.game_losses, "
                         "v.game_win_rate_pct, v.blue_wins, v.blue_games, v.red_wins, v.red_games, "
                         "v.avg_game_duration_min FROM v_team_standings v JOIN Tournament t USING (tournament_id)"
                         + where, params)
        else:
            where, params = where_from({**SCOPE, "team": "tm.team_id"})
            games = query(conn,
                          "SELECT t.year, tm.team_id, tm.team_tag, tm.team_name, tm.region, "
                          "CAST(SUM(g.winner_id = tm.team_id) AS SIGNED) AS game_wins, "
                          "CAST(SUM(g.winner_id <> tm.team_id) AS SIGNED) AS game_losses, "
                          "ROUND(100 * SUM(g.winner_id = tm.team_id) / COUNT(*), 2) AS game_win_rate_pct, "
                          "CAST(SUM(g.blue_team_id = tm.team_id AND g.winner_id = tm.team_id) AS SIGNED) AS blue_wins, "
                          "CAST(SUM(g.blue_team_id = tm.team_id) AS SIGNED) AS blue_games, "
                          "CAST(SUM(g.red_team_id = tm.team_id AND g.winner_id = tm.team_id) AS SIGNED) AS red_wins, "
                          "CAST(SUM(g.red_team_id = tm.team_id) AS SIGNED) AS red_games, "
                          "ROUND(AVG(g.duration_sec) / 60, 2) AS avg_game_duration_min "
                          "FROM Game g JOIN Match_Series ms USING (series_id) JOIN Tournament_Stage ts USING (stage_id) "
                          "JOIN Tournament t USING (tournament_id) "
                          "JOIN Team tm ON tm.team_id IN (g.blue_team_id, g.red_team_id)"
                          + (where + " AND " if where else " WHERE ") + "g.status <> 'REMAKE' "
                          "GROUP BY t.year, tm.team_id, tm.team_tag, tm.team_name, tm.region", params)
            series = query(conn,
                           "SELECT t.year, tm.team_id, CAST(SUM(ms.winner_id = tm.team_id) AS SIGNED) AS w, "
                           "CAST(SUM(ms.winner_id <> tm.team_id) AS SIGNED) AS l FROM Match_Series ms "
                           "JOIN Tournament_Stage ts USING (stage_id) JOIN Tournament t USING (tournament_id) "
                           "JOIN Team tm ON tm.team_id IN (ms.team1_id, ms.team2_id)"
                           + (where + " AND " if where else " WHERE ") + "ms.status IN ('COMPLETED', 'WALKOVER') "
                           "GROUP BY t.year, tm.team_id", params)
            record = {(s["year"], s["team_id"]): s for s in series}
            rows = []
            for g in games:
                s = record.get((g["year"], g["team_id"]), {"w": 0, "l": 0})
                played = s["w"] + s["l"]
                rows.append({**g, "series_wins": s["w"], "series_losses": s["l"],
                             "series_win_rate_pct": round(100 * s["w"] / played, 2) if played else None})
    rows.sort(key=lambda r: (-r["year"], -r["series_wins"], -(r["game_win_rate_pct"] or 0)))
    return jsonify(rows=rows)


@bp.get("/players")
def players():
    where, params = where_from({**SCOPE, "team": "p.team_id", "champion": "p.champion_id",
                                "position": "p.position"}, DONE)
    with connect() as conn:
        rows = query(conn,
                     f"SELECT t.year, p.player_id, pl.ign, tm.team_tag, p.position, {PLAYER_METRICS}"
                     f"FROM Player_Game_Stats p {JOINS}JOIN Player pl USING (player_id) "
                     f"JOIN Team tm ON tm.team_id = p.team_id{where} "
                     "GROUP BY t.year, p.player_id, pl.ign, tm.team_tag, p.position "
                     "ORDER BY games_picked DESC, pl.ign", params)
    return jsonify(rows=rows)


@bp.get("/players/<int:player_id>")
def player_detail(player_id):
    where, params = where_from(SCOPE, DONE + ["p.player_id = %s"])
    with connect() as conn:
        who = query(conn, "SELECT ign, real_name, nationality, primary_role FROM Player WHERE player_id = %s",
                    (player_id,))
        if not who:
            abort(404)
        rows = query(conn,
                     f"SELECT t.year, c.champion_name, {PLAYER_METRICS}FROM Player_Game_Stats p {JOINS}"
                     f"JOIN Champion c USING (champion_id){where} GROUP BY t.year, c.champion_name "
                     "ORDER BY t.year DESC, games_picked DESC, c.champion_name", [player_id] + params)
    return jsonify(player=who[0], rows=rows)


@bp.get("/trends")
def trends():
    """Cross-year meta: game length, plus presence and win rate of the most contested champions."""
    top = min(max(request.args.get("top", 8, type=int), 3), 20)
    with connect() as conn:
        editions = query(conn,
                         "SELECT t.year, t.patch_version, t.draft_mode, COUNT(*) AS games, "
                         "ROUND(AVG(g.duration_sec) / 60, 2) AS avg_duration_min FROM Game g "
                         "JOIN Match_Series ms USING (series_id) JOIN Tournament_Stage ts USING (stage_id) "
                         "JOIN Tournament t USING (tournament_id) WHERE g.status = 'COMPLETED' "
                         "GROUP BY t.year, t.patch_version, t.draft_mode ORDER BY t.year")
        stats = query(conn,
                      "SELECT tournament_year AS year, champion_id, champion_name, "
                      "CAST(SUM(games_picked) AS SIGNED) AS picks, CAST(SUM(wins) AS SIGNED) AS wins "
                      "FROM v_champion_pos_stats GROUP BY tournament_year, champion_id, champion_name")
        names = {r["champion_id"]: r["champion_name"]
                 for r in query(conn, "SELECT champion_id, champion_name FROM Champion")}
        where_free_games, counts = presence(conn)
    picked = {(r["year"], r["champion_id"]): r for r in stats}
    totals = defaultdict(float)
    for (year, champ), (picks, bans) in counts.items():
        totals[champ] += 100 * (picks + bans) / where_free_games[year]
    rows = []
    for champ in sorted(totals, key=lambda c: (-totals[c], names[c]))[:top]:
        by_year = []
        for e in editions:
            year = e["year"]
            picks, bans = counts.get((year, champ), (0, 0))
            record = picked.get((year, champ))
            games = where_free_games.get(year)
            by_year.append({"year": year, "picks": picks, "bans": bans,
                            "presence_pct": round(100 * (picks + bans) / games, 2) if games else 0,
                            "win_rate_pct": round(100 * record["wins"] / record["picks"], 2) if record else None})
        rows.append({"champion_name": names[champ], "years": by_year})
    return jsonify(editions=editions, champions=rows)


@bp.get("/synergy")
def synergy():
    min_games = max(request.args.get("min_games", 3, type=int), 1)
    pair = ROLE_PAIRS.get(request.args.get("pair"))
    with connect() as conn:
        if not pair:  # any two teammates: the team's view
            where, params = where_from({"year": "tournament_year"}, ["games_together >= %s"])
            champ = request.args.get("champion")
            if champ:
                where += " AND %s IN (champ1_id, champ2_id)"
            rows = query(conn,
                         "SELECT tournament_year AS year, champ1_name, champ2_name, games_together, "
                         "CAST(wins_together AS SIGNED) AS wins, win_rate_pct, combined_kda_ratio "
                         "FROM v_champion_synergy" + where +
                         " ORDER BY win_rate_pct DESC, games_together DESC LIMIT 25",
                         [min_games] + params + ([champ] if champ else []))
        else:  # v_champion_synergy has no lane columns, so role pairs come from the base table
            where, params = where_from({**SCOPE, "team": "a.team_id"}, DONE + ["a.position = %s", "b.position = %s"])
            champ = request.args.get("champion")
            if champ:
                where += " AND %s IN (a.champion_id, b.champion_id)"
            rows = query(conn,
                         "SELECT t.year, x.champion_name AS champ1_name, y.champion_name AS champ2_name, "
                         "COUNT(*) AS games_together, CAST(SUM(a.team_id = g.winner_id) AS SIGNED) AS wins, "
                         "ROUND(100 * SUM(a.team_id = g.winner_id) / COUNT(*), 2) AS win_rate_pct, "
                         "ROUND((SUM(a.kills + b.kills) + SUM(a.assists + b.assists)) / "
                         "GREATEST(SUM(a.deaths + b.deaths), 1), 2) AS combined_kda_ratio "
                         "FROM Player_Game_Stats a JOIN Player_Game_Stats b "
                         "ON b.game_id = a.game_id AND b.team_id = a.team_id "
                         "JOIN Game g ON g.game_id = a.game_id JOIN Match_Series ms USING (series_id) "
                         "JOIN Tournament_Stage ts USING (stage_id) JOIN Tournament t USING (tournament_id) "
                         "JOIN Champion x ON x.champion_id = a.champion_id "
                         "JOIN Champion y ON y.champion_id = b.champion_id" + where +
                         " GROUP BY t.year, x.champion_name, y.champion_name HAVING COUNT(*) >= %s "
                         "ORDER BY win_rate_pct DESC, games_together DESC LIMIT 25",
                         list(pair) + params + ([champ] if champ else []) + [min_games])
    return jsonify(rows=rows)


@bp.get("/matchups")
def matchups():
    min_games = max(request.args.get("min_games", 3, type=int), 1)
    where, params = where_from({"year": "tournament_year", "position": "position", "champion": "champ_id"},
                               ["games_played >= %s"])
    with connect() as conn:
        rows = query(conn,
                     "SELECT tournament_year AS year, position, champ_name, opponent_champ_name, games_played, "
                     "CAST(wins AS SIGNED) AS wins, win_rate_pct, avg_gold_diff, avg_cs_diff, avg_damage_diff "
                     "FROM v_lane_matchups" + where +
                     " ORDER BY win_rate_pct DESC, games_played DESC, avg_gold_diff DESC LIMIT 30",
                     [min_games] + params)
    return jsonify(rows=rows)
