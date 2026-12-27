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
            tournaments=query(conn,
                              "SELECT tournament_id, name, year, host_region, patch_version, draft_mode "
                              "FROM Tournament ORDER BY year"),
            stages=["Play-In", "Swiss", "Knockout"],
            positions=["TOP", "JNG", "MID", "BOT", "SUP"],
            teams=query(conn, "SELECT team_id, team_tag, team_name, region FROM Team ORDER BY team_tag"),
            champions=query(conn,
                            "SELECT champion_id, champion_name, primary_class, damage_type "
                            "FROM Champion ORDER BY champion_name"))


@bp.get("/overview")
def overview():
    """High-level Worlds KPI strip and per-edition summary cards with reigning champions."""
    with connect() as conn:
        editions = query(conn, """
            SELECT
                t.tournament_id, t.name, t.year, t.host_region, t.patch_version, t.draft_mode,
                COUNT(DISTINCT CASE WHEN g.status = 'COMPLETED' THEN g.game_id END) AS completed_games,
                COUNT(DISTINCT ms.series_id) AS total_series,
                ROUND(AVG(CASE WHEN g.status = 'COMPLETED' THEN g.duration_sec END) / 60.0, 2) AS avg_duration_min
            FROM Tournament t
            LEFT JOIN Tournament_Stage ts ON ts.tournament_id = t.tournament_id
            LEFT JOIN Match_Series ms     ON ms.stage_id      = ts.stage_id
            LEFT JOIN Game g              ON g.series_id      = ms.series_id
            GROUP BY t.tournament_id, t.name, t.year, t.host_region, t.patch_version, t.draft_mode
            ORDER BY t.year
        """)
        uniq = {
            r["tournament_id"]: r["unique_champions"]
            for r in query(conn, """
                SELECT ts.tournament_id, COUNT(DISTINCT p.champion_id) AS unique_champions
                FROM Player_Game_Stats p
                JOIN Game g              ON g.game_id    = p.game_id
                JOIN Match_Series ms     ON ms.series_id = g.series_id
                JOIN Tournament_Stage ts ON ts.stage_id  = ms.stage_id
                WHERE g.status = 'COMPLETED'
                GROUP BY ts.tournament_id
            """)
        }
        finals = {}
        for r in query(conn, """
            SELECT ts.tournament_id, ms.series_id, ms.scheduled_date,
                   w.team_id AS winner_id, w.team_tag AS winner_tag,
                   w.team_name AS winner_name, w.region AS winner_region
            FROM Match_Series ms
            JOIN Tournament_Stage ts ON ts.stage_id = ms.stage_id
            JOIN Team w              ON w.team_id   = ms.winner_id
            WHERE ts.stage_name = 'Knockout' AND ms.status IN ('COMPLETED', 'WALKOVER')
            ORDER BY ms.scheduled_date DESC, ms.series_id DESC
        """):
            finals.setdefault(r["tournament_id"], r)

        for e in editions:
            e["unique_champions"] = uniq.get(e["tournament_id"], 0)
            champ = finals.get(e["tournament_id"])
            e["champion_team"] = {
                "team_id": champ["winner_id"],
                "team_tag": champ["winner_tag"],
                "team_name": champ["winner_name"],
                "region": champ["winner_region"],
            } if champ else None

        totals = query(conn, """
            SELECT
                (SELECT COUNT(*) FROM Game WHERE status = 'COMPLETED') AS completed_games,
                (SELECT COUNT(*) FROM Match_Series) AS total_series,
                (SELECT COUNT(*) FROM Team) AS total_teams,
                (SELECT COUNT(*) FROM Player) AS total_players,
                (SELECT COUNT(DISTINCT champion_id) FROM Player_Game_Stats p
                 JOIN Game g USING (game_id) WHERE g.status = 'COMPLETED') AS unique_champions,
                (SELECT COUNT(*) FROM Game_Ban) AS total_bans
        """)[0]
    return jsonify(totals=totals, editions=editions)


@bp.get("/champions")
def champions():
    with connect() as conn:
        if not request.args.get("stage") and not request.args.get("team"):
            where, params = where_from({"year": "tournament_year", "patch": "patch_version",
                                        "champion": "champion_id", "position": "position"})
            rows = query(conn,
                         "SELECT tournament_year AS year, champion_id, champion_name, primary_class, damage_type, "
                         "position, games_picked, CAST(wins AS SIGNED) AS wins, win_rate_pct, kda_ratio, "
                         "avg_gold_per_min, avg_cs_per_min, avg_damage_per_min, avg_vision_score "
                         "FROM v_champion_pos_stats" + where, params)
        else:  # the view has no stage or team column, so apply the same formulas to the base tables
            where, params = where_from({**SCOPE, "team": "p.team_id", "champion": "p.champion_id",
                                        "position": "p.position"}, DONE)
            rows = query(conn,
                         "SELECT t.year, p.champion_id, c.champion_name, c.primary_class, c.damage_type, p.position, "
                         "ROUND(AVG(p.gold_earned / NULLIF(g.duration_sec / 60.0, 0)), 1) AS avg_gold_per_min, "
                         + PLAYER_METRICS.replace(
                             "ROUND(AVG(p.vision_score / NULLIF(g.duration_sec / 60.0, 0)), 2) AS avg_vision_per_min",
                             "ROUND(AVG(p.vision_score), 1) AS avg_vision_score")
                         + f"FROM Player_Game_Stats p {JOINS}JOIN Champion c USING (champion_id){where} "
                           "GROUP BY t.year, p.champion_id, c.champion_name, c.primary_class, c.damage_type, p.position",
                         params)
        games, counts = presence(conn)
    for r in rows:
        picks, bans = counts[(r["year"], r["champion_id"])]
        total_games = games.get(r["year"], 0)
        r["bans"] = bans
        r["presence_pct"] = round(100 * (picks + bans) / total_games, 2) if total_games else 0.0
    rows.sort(key=lambda r: (-r["games_picked"], -r["presence_pct"], r["champion_name"]))
    return jsonify(rows=rows)


@bp.get("/champions/<int:champion_id>")
def champion_detail(champion_id):
    """Deep-dive profile for a single champion: yearly trajectory, lanes, top pros, synergies, counters."""
    where_scope, scope_params = where_from(SCOPE, DONE + ["p.champion_id = %s"])
    year = request.args.get("year")
    with connect() as conn:
        meta = query(conn,
                     "SELECT champion_id, champion_name, primary_class, damage_type, release_patch "
                     "FROM Champion WHERE champion_id = %s", (champion_id,))
        if not meta:
            abort(404)

        by_year = query(conn,
                        f"SELECT t.year, t.patch_version, t.draft_mode, "
                        f"ROUND(AVG(p.gold_earned / NULLIF(g.duration_sec / 60.0, 0)), 1) AS avg_gold_per_min, "
                        f"{PLAYER_METRICS} FROM Player_Game_Stats p {JOINS} "
                        "WHERE g.status = 'COMPLETED' AND p.champion_id = %s "
                        "GROUP BY t.year, t.patch_version, t.draft_mode ORDER BY t.year", (champion_id,))

        # Attach ban count and presence per year
        year_games = {
            r["year"]: r["n"]
            for r in query(conn, """
                SELECT t.year, COUNT(*) AS n
                FROM Game g JOIN Match_Series ms USING (series_id)
                JOIN Tournament_Stage ts USING (stage_id) JOIN Tournament t USING (tournament_id)
                WHERE g.status = 'COMPLETED' GROUP BY t.year
            """)
        }
        year_bans = {
            r["year"]: r["n"]
            for r in query(conn, f"""
                SELECT t.year, COUNT(*) AS n
                FROM Game_Ban x {JOINS}
                WHERE g.status = 'COMPLETED' AND x.champion_id = %s GROUP BY t.year
            """, (champion_id,))
        }
        for row in by_year:
            bans = year_bans.get(row["year"], 0)
            total_g = year_games.get(row["year"], 0)
            row["bans"] = bans
            row["presence_pct"] = round(100 * (row["games_picked"] + bans) / total_g, 2) if total_g else 0.0

        by_lane = query(conn,
                        f"SELECT p.position, {PLAYER_METRICS} FROM Player_Game_Stats p {JOINS}{where_scope} "
                        "GROUP BY p.position ORDER BY games_picked DESC", [champion_id] + scope_params)

        top_players = query(conn,
                            f"SELECT p.player_id, pl.ign, tm.team_id, tm.team_tag, tm.team_name, p.position, "
                            f"{PLAYER_METRICS} FROM Player_Game_Stats p {JOINS} "
                            f"JOIN Player pl USING (player_id) JOIN Team tm ON tm.team_id = p.team_id{where_scope} "
                            "GROUP BY p.player_id, pl.ign, tm.team_id, tm.team_tag, tm.team_name, p.position "
                            "ORDER BY games_picked DESC, win_rate_pct DESC, kda_ratio DESC LIMIT 8",
                            [champion_id] + scope_params)

        syn_where = " WHERE %s IN (champ1_id, champ2_id)"
        syn_params = [champion_id]
        if year:
            syn_where += " AND tournament_year = %s"
            syn_params.append(year)
        synergies = query(conn,
                          "SELECT CASE WHEN champ1_id = %s THEN champ2_id ELSE champ1_id END AS partner_id, "
                          "CASE WHEN champ1_id = %s THEN champ2_name ELSE champ1_name END AS partner_name, "
                          "CAST(SUM(games_together) AS SIGNED) AS games_together, "
                          "CAST(SUM(wins_together) AS SIGNED) AS wins, "
                          "ROUND(100 * SUM(wins_together) / NULLIF(SUM(games_together), 0), 2) AS win_rate_pct, "
                          "ROUND(AVG(combined_kda_ratio), 2) AS combined_kda_ratio "
                          f"FROM v_champion_synergy{syn_where} "
                          "GROUP BY partner_id, partner_name HAVING SUM(games_together) >= 2 "
                          "ORDER BY win_rate_pct DESC, games_together DESC LIMIT 6",
                          [champion_id, champion_id] + syn_params)

        mu_where = " WHERE champ_id = %s"
        mu_params = [champion_id]
        if year:
            mu_where += " AND tournament_year = %s"
            mu_params.append(year)
        matchups = query(conn,
                         "SELECT position, opponent_champ_id, opponent_champ_name, "
                         "CAST(SUM(games_played) AS SIGNED) AS games_played, "
                         "CAST(SUM(wins) AS SIGNED) AS wins, "
                         "ROUND(100 * SUM(wins) / NULLIF(SUM(games_played), 0), 2) AS win_rate_pct, "
                         "ROUND(AVG(avg_gold_diff), 0) AS avg_gold_diff, "
                         "ROUND(AVG(avg_cs_diff), 1) AS avg_cs_diff, "
                         "ROUND(AVG(avg_damage_diff), 0) AS avg_damage_diff "
                         f"FROM v_lane_matchups{mu_where} "
                         "GROUP BY position, opponent_champ_id, opponent_champ_name "
                         "HAVING SUM(games_played) >= 2 "
                         "ORDER BY games_played DESC, win_rate_pct DESC LIMIT 10", mu_params)

    return jsonify(champion=meta[0], by_year=by_year, by_lane=by_lane,
                   top_players=top_players, synergies=synergies, matchups=matchups)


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


@bp.get("/teams/<int:team_id>")
def team_detail(team_id):
    """Team Hub profile: standings per year, roster with stats, signature picks, and series history."""
    year = request.args.get("year")
    with connect() as conn:
        team = query(conn, "SELECT team_id, team_tag, team_name, region FROM Team WHERE team_id = %s", (team_id,))
        if not team:
            abort(404)

        standings_sql = (
            "SELECT tournament_year AS year, series_wins, series_losses, series_win_rate_pct, "
            "game_wins, game_losses, game_win_rate_pct, blue_wins, blue_games, red_wins, red_games, "
            "avg_game_duration_min FROM v_team_standings WHERE team_id = %s"
        )
        st_params = [team_id]
        if year:
            standings_sql += " AND tournament_year = %s"
            st_params.append(year)
        standings = query(conn, standings_sql + " ORDER BY tournament_year DESC", st_params)

        r_where = " WHERE r.team_id = %s"
        r_params = [team_id]
        if year:
            r_where += " AND t.year = %s"
            r_params.append(year)
        rosters = query(conn, f"""
            SELECT
                t.year, r.player_id, pl.ign, pl.real_name, pl.nationality,
                r.assigned_role, r.is_starter,
                COUNT(p.game_id) AS games_played,
                CAST(COALESCE(SUM(p.team_id = g.winner_id), 0) AS SIGNED) AS wins,
                ROUND((COALESCE(SUM(p.kills), 0) + COALESCE(SUM(p.assists), 0)) /
                      GREATEST(COALESCE(SUM(p.deaths), 0), 1), 2) AS kda_ratio,
                ROUND(AVG(p.damage_to_champions / NULLIF(g.duration_sec / 60.0, 0)), 1) AS avg_dpm
            FROM Roster r
            JOIN Tournament t ON t.tournament_id = r.tournament_id
            JOIN Player pl    ON pl.player_id    = r.player_id
            LEFT JOIN (
                SELECT p2.game_id, p2.player_id, p2.team_id, p2.kills, p2.deaths, p2.assists,
                       p2.damage_to_champions, ts2.tournament_id
                FROM Player_Game_Stats p2
                JOIN Game g2              ON g2.game_id    = p2.game_id AND g2.status = 'COMPLETED'
                JOIN Match_Series ms2     ON ms2.series_id = g2.series_id
                JOIN Tournament_Stage ts2 ON ts2.stage_id  = ms2.stage_id
            ) p ON p.tournament_id = r.tournament_id AND p.team_id = r.team_id AND p.player_id = r.player_id
            LEFT JOIN Game g ON g.game_id = p.game_id
            {r_where}
            GROUP BY t.year, r.player_id, pl.ign, pl.real_name, pl.nationality, r.assigned_role, r.is_starter
            ORDER BY t.year DESC, r.is_starter DESC, FIELD(r.assigned_role, 'TOP', 'JNG', 'MID', 'BOT', 'SUP')
        """, r_params)

        c_where, c_params = where_from(SCOPE, DONE + ["p.team_id = %s"])
        top_champions = query(conn,
                              f"SELECT p.champion_id, c.champion_name, c.primary_class, p.position, "
                              f"{PLAYER_METRICS} FROM Player_Game_Stats p {JOINS}JOIN Champion c USING (champion_id)"
                              f"{c_where} GROUP BY p.champion_id, c.champion_name, c.primary_class, p.position "
                              "ORDER BY games_picked DESC, win_rate_pct DESC LIMIT 8", [team_id] + c_params)

        s_where = " WHERE %s IN (ms.team1_id, ms.team2_id)"
        s_params = [team_id]
        if year:
            s_where += " AND t.year = %s"
            s_params.append(year)
        series = query(conn, f"""
            SELECT
                ms.series_id, t.year, t.draft_mode, ts.stage_name, ms.series_round, ms.best_of,
                ms.status, ms.scheduled_date,
                ms.team1_id, a.team_tag AS team1_tag, a.team_name AS team1_name,
                ms.team2_id, b.team_tag AS team2_tag, b.team_name AS team2_name,
                ms.winner_id, w.team_tag AS winner_tag,
                CAST(COALESCE(SUM(g.status <> 'REMAKE' AND g.winner_id = ms.team1_id), 0) AS SIGNED) AS team1_wins,
                CAST(COALESCE(SUM(g.status <> 'REMAKE' AND g.winner_id = ms.team2_id), 0) AS SIGNED) AS team2_wins
            FROM Match_Series ms
            JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
            JOIN Tournament t        ON t.tournament_id = ts.tournament_id
            JOIN Team a              ON a.team_id       = ms.team1_id
            JOIN Team b              ON b.team_id       = ms.team2_id
            LEFT JOIN Team w         ON w.team_id       = ms.winner_id
            LEFT JOIN Game g         ON g.series_id     = ms.series_id
            {s_where}
            GROUP BY ms.series_id, t.year, t.draft_mode, ts.stage_name, ms.series_round, ms.best_of,
                     ms.status, ms.scheduled_date, ms.team1_id, a.team_tag, a.team_name,
                     ms.team2_id, b.team_tag, b.team_name, ms.winner_id, w.team_tag
            ORDER BY t.year DESC, ms.scheduled_date DESC, ms.series_id DESC
        """, s_params)

    return jsonify(team=team[0], standings=standings, rosters=rosters,
                   top_champions=top_champions, series=series)


@bp.get("/players")
def players():
    where, params = where_from({**SCOPE, "team": "p.team_id", "champion": "p.champion_id",
                                "position": "p.position"}, DONE)
    with connect() as conn:
        rows = query(conn,
                     f"SELECT t.year, p.player_id, pl.ign, p.team_id, tm.team_tag, tm.team_name, tm.region, "
                     f"p.position, ROUND(AVG(p.gold_earned / NULLIF(g.duration_sec / 60.0, 0)), 1) AS avg_gold_per_min, "
                     f"{PLAYER_METRICS} FROM Player_Game_Stats p {JOINS}JOIN Player pl USING (player_id) "
                     f"JOIN Team tm ON tm.team_id = p.team_id{where} "
                     "GROUP BY t.year, p.player_id, pl.ign, p.team_id, tm.team_tag, tm.team_name, tm.region, p.position "
                     "ORDER BY games_picked DESC, pl.ign", params)
    return jsonify(rows=rows)


@bp.get("/players/<int:player_id>")
def player_detail(player_id):
    where, params = where_from(SCOPE, DONE + ["p.player_id = %s"])
    role_where, role_params = where_from(SCOPE, DONE + ["p.position = %s"])
    with connect() as conn:
        who = query(conn,
                    "SELECT player_id, ign, real_name, nationality, primary_role "
                    "FROM Player WHERE player_id = %s", (player_id,))
        if not who:
            abort(404)
        rows = query(conn,
                     f"SELECT t.year, c.champion_id, c.champion_name, c.primary_class, {PLAYER_METRICS}"
                     f"FROM Player_Game_Stats p {JOINS}JOIN Champion c USING (champion_id){where} "
                     "GROUP BY t.year, c.champion_id, c.champion_name, c.primary_class "
                     "ORDER BY t.year DESC, games_picked DESC, c.champion_name", [player_id] + params)

        summary_rows = query(conn,
                             f"SELECT MAX(tm.team_tag) AS team_tag, MAX(tm.team_name) AS team_name, "
                             f"MAX(p.position) AS played_role, "
                             f"ROUND(AVG(p.kills), 2) AS avg_kills, ROUND(AVG(p.deaths), 2) AS avg_deaths, "
                             f"ROUND(AVG(p.assists), 2) AS avg_assists, "
                             f"ROUND(AVG(p.gold_earned / NULLIF(g.duration_sec / 60.0, 0)), 1) AS avg_gold_per_min, "
                             f"{PLAYER_METRICS} FROM Player_Game_Stats p {JOINS}JOIN Team tm ON tm.team_id = p.team_id"
                             f"{where}", [player_id] + params)
        summary = summary_rows[0] if summary_rows and summary_rows[0]["games_picked"] else None

        target_role = (summary or {}).get("played_role") or who[0]["primary_role"]
        # Per-role benchmark (max and avg across all players with >=2 games in that role) for Radar Chart scaling
        bench_rows = query(conn, f"""
            SELECT
                ROUND(AVG(kda), 2) AS avg_kda,   ROUND(MAX(kda), 2) AS max_kda,
                ROUND(AVG(cspm), 2) AS avg_cspm, ROUND(MAX(cspm), 2) AS max_cspm,
                ROUND(AVG(dpm), 1) AS avg_dpm,   ROUND(MAX(dpm), 1) AS max_dpm,
                ROUND(AVG(vspm), 2) AS avg_vspm, ROUND(MAX(vspm), 2) AS max_vspm,
                ROUND(AVG(gpm), 1) AS avg_gpm,   ROUND(MAX(gpm), 1) AS max_gpm
            FROM (
                SELECT p.player_id,
                    (SUM(p.kills) + SUM(p.assists)) / GREATEST(SUM(p.deaths), 1) AS kda,
                    AVG((p.minion_kills + p.monster_kills) / NULLIF(g.duration_sec / 60.0, 0)) AS cspm,
                    AVG(p.damage_to_champions / NULLIF(g.duration_sec / 60.0, 0)) AS dpm,
                    AVG(p.vision_score / NULLIF(g.duration_sec / 60.0, 0)) AS vspm,
                    AVG(p.gold_earned / NULLIF(g.duration_sec / 60.0, 0)) AS gpm
                FROM Player_Game_Stats p {JOINS}{role_where}
                GROUP BY p.player_id HAVING COUNT(*) >= 2
            ) r
        """, [target_role] + role_params)
        benchmark = bench_rows[0] if bench_rows else None

    return jsonify(player=who[0], summary=summary, role_benchmark=benchmark, rows=rows)


@bp.get("/matches")
def matches():
    """List Match_Series across Play-In, Swiss, and Knockout with computed series scorelines."""
    where, params = where_from({**SCOPE, "status": "ms.status"})
    team = request.args.get("team")
    if team:
        where += (" AND " if where else " WHERE ") + "%s IN (ms.team1_id, ms.team2_id)"
        params.append(team)
    with connect() as conn:
        rows = query(conn, f"""
            SELECT
                ms.series_id, t.year, t.name AS tournament_name, t.patch_version, t.draft_mode,
                ts.stage_name, ms.series_round, ms.best_of, ms.status, ms.scheduled_date,
                ms.team1_id, a.team_tag AS team1_tag, a.team_name AS team1_name, a.region AS team1_region,
                ms.team2_id, b.team_tag AS team2_tag, b.team_name AS team2_name, b.region AS team2_region,
                ms.winner_id, w.team_tag AS winner_tag,
                CAST(COALESCE(SUM(g.status <> 'REMAKE' AND g.winner_id = ms.team1_id), 0) AS SIGNED) AS team1_wins,
                CAST(COALESCE(SUM(g.status <> 'REMAKE' AND g.winner_id = ms.team2_id), 0) AS SIGNED) AS team2_wins,
                COUNT(DISTINCT CASE WHEN g.status <> 'REMAKE' THEN g.game_id END) AS games_played
            FROM Match_Series ms
            JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
            JOIN Tournament t        ON t.tournament_id = ts.tournament_id
            JOIN Team a              ON a.team_id       = ms.team1_id
            JOIN Team b              ON b.team_id       = ms.team2_id
            LEFT JOIN Team w         ON w.team_id       = ms.winner_id
            LEFT JOIN Game g         ON g.series_id     = ms.series_id
            {where}
            GROUP BY ms.series_id, t.year, t.name, t.patch_version, t.draft_mode, ts.stage_name,
                     ms.series_round, ms.best_of, ms.status, ms.scheduled_date,
                     ms.team1_id, a.team_tag, a.team_name, a.region,
                     ms.team2_id, b.team_tag, b.team_name, b.region,
                     ms.winner_id, w.team_tag
            ORDER BY t.year DESC, FIELD(ts.stage_name, 'Knockout', 'Swiss', 'Play-In'),
                     ms.scheduled_date ASC, ms.series_id ASC
        """, params)
    return jsonify(rows=rows)


@bp.get("/series/<int:series_id>")
def series_detail(series_id):
    """Full Broadcast Post-Match Lobby payload: series info, all games, 10 bans, 5v5 box scores & Fearless locks."""
    with connect() as conn:
        s_rows = query(conn, """
            SELECT
                ms.series_id, t.year, t.name AS tournament_name, t.patch_version, t.draft_mode,
                ts.stage_name, ms.series_round, ms.best_of, ms.status, ms.scheduled_date,
                ms.team1_id, a.team_tag AS team1_tag, a.team_name AS team1_name, a.region AS team1_region,
                ms.team2_id, b.team_tag AS team2_tag, b.team_name AS team2_name, b.region AS team2_region,
                ms.winner_id, w.team_tag AS winner_tag
            FROM Match_Series ms
            JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
            JOIN Tournament t        ON t.tournament_id = ts.tournament_id
            JOIN Team a              ON a.team_id       = ms.team1_id
            JOIN Team b              ON b.team_id       = ms.team2_id
            LEFT JOIN Team w         ON w.team_id       = ms.winner_id
            WHERE ms.series_id = %s
        """, (series_id,))
        if not s_rows:
            abort(404)
        series = s_rows[0]

        games = query(conn, """
            SELECT
                g.game_id, g.game_number, g.status, g.duration_sec, g.played_at,
                g.blue_team_id, b.team_tag AS blue_tag, b.team_name AS blue_name,
                g.red_team_id,  r.team_tag AS red_tag,  r.team_name AS red_name,
                g.winner_id,    w.team_tag AS winner_tag
            FROM Game g
            JOIN Team b      ON b.team_id = g.blue_team_id
            JOIN Team r      ON r.team_id = g.red_team_id
            LEFT JOIN Team w ON w.team_id = g.winner_id
            WHERE g.series_id = %s
            ORDER BY g.game_number ASC
        """, (series_id,))

        bans_rows = query(conn, """
            SELECT gb.game_id, gb.ban_turn, gb.team_id, tm.team_tag,
                   gb.champion_id, c.champion_name
            FROM Game_Ban gb
            JOIN Game g     ON g.game_id     = gb.game_id
            JOIN Team tm    ON tm.team_id    = gb.team_id
            JOIN Champion c ON c.champion_id = gb.champion_id
            WHERE g.series_id = %s
            ORDER BY gb.game_id, gb.ban_turn ASC
        """, (series_id,))

        pgs_rows = query(conn, """
            SELECT
                p.game_id, p.player_id, pl.ign, p.team_id, tm.team_tag,
                p.champion_id, c.champion_name, c.primary_class, p.position,
                p.kills, p.deaths, p.assists, p.gold_earned,
                p.minion_kills, p.monster_kills, p.damage_to_champions, p.vision_score
            FROM Player_Game_Stats p
            JOIN Game g      ON g.game_id     = p.game_id
            JOIN Player pl   ON pl.player_id  = p.player_id
            JOIN Team tm     ON tm.team_id    = p.team_id
            JOIN Champion c  ON c.champion_id = p.champion_id
            WHERE g.series_id = %s
            ORDER BY p.game_id, FIELD(p.position, 'TOP', 'JNG', 'MID', 'BOT', 'SUP')
        """, (series_id,))

    bans_by_game = defaultdict(list)
    for b in bans_rows:
        bans_by_game[b["game_id"]].append(b)
    pgs_by_game = defaultdict(list)
    for p in pgs_rows:
        pgs_by_game[p["game_id"]].append(p)

    t1_wins = sum(1 for g in games if g["status"] != "REMAKE" and g["winner_id"] == series["team1_id"])
    t2_wins = sum(1 for g in games if g["status"] != "REMAKE" and g["winner_id"] == series["team2_id"])
    series["team1_wins"] = t1_wins
    series["team2_wins"] = t2_wins

    prior_used = []
    seen_ids = set()
    for g in games:
        g["bans"] = bans_by_game[g["game_id"]]
        g["players"] = pgs_by_game[g["game_id"]]
        g["fearless_locked"] = list(prior_used) if series["draft_mode"] == "FEARLESS" else []
        if g["status"] == "COMPLETED":
            for p in g["players"]:
                if p["champion_id"] not in seen_ids:
                    seen_ids.add(p["champion_id"])
                    prior_used.append({"champion_id": p["champion_id"], "champion_name": p["champion_name"]})

    return jsonify(series=series, games=games)


@bp.get("/meta-insights")
def meta_insights():
    """Exposes Q3 (Standard vs Fearless Draft Diversity) and Q6B (Blue vs Red Side Bias by Stage)."""
    with connect() as conn:
        diversity = query(conn, """
            WITH series_diversity AS (
                SELECT
                    t.year AS tournament_year, t.patch_version, t.draft_mode,
                    ms.series_id, ms.best_of,
                    COUNT(DISTINCT g.game_id) AS games_in_series,
                    COUNT(pgs.champion_id) AS total_pick_slots,
                    COUNT(DISTINCT pgs.champion_id) AS unique_champs_in_series,
                    COUNT(pgs.champion_id) - COUNT(DISTINCT pgs.champion_id) AS intra_series_repeats
                FROM Tournament t
                JOIN Tournament_Stage ts  ON ts.tournament_id = t.tournament_id
                JOIN Match_Series ms      ON ms.stage_id      = ts.stage_id
                JOIN Game g               ON g.series_id      = ms.series_id
                JOIN Player_Game_Stats pgs ON pgs.game_id     = g.game_id
                WHERE g.status = 'COMPLETED'
                GROUP BY t.year, t.patch_version, t.draft_mode, ms.series_id, ms.best_of
            )
            SELECT
                sd.tournament_year AS year, sd.patch_version, sd.draft_mode,
                COUNT(*) AS series_count,
                CAST(SUM(sd.games_in_series) AS SIGNED) AS completed_games,
                (SELECT COUNT(DISTINCT pgs2.champion_id)
                 FROM Player_Game_Stats pgs2
                 JOIN Game g2              ON g2.game_id       = pgs2.game_id
                 JOIN Match_Series ms2     ON ms2.series_id    = g2.series_id
                 JOIN Tournament_Stage ts2 ON ts2.stage_id     = ms2.stage_id
                 JOIN Tournament t2        ON t2.tournament_id = ts2.tournament_id
                 WHERE g2.status = 'COMPLETED' AND t2.year = sd.tournament_year) AS unique_champs_tournament,
                ROUND(AVG(CASE WHEN sd.best_of >= 3 THEN sd.unique_champs_in_series END), 2) AS avg_unique_champs_bo3_bo5,
                CAST(SUM(sd.intra_series_repeats) AS SIGNED) AS total_intra_series_repeats,
                ROUND(100.0 * SUM(sd.intra_series_repeats) / NULLIF(SUM(sd.total_pick_slots), 0), 2) AS repeat_pick_rate_pct
            FROM series_diversity sd
            GROUP BY sd.tournament_year, sd.patch_version, sd.draft_mode
            ORDER BY sd.tournament_year
        """)
        side_bias = query(conn, """
            SELECT
                t.year, ts.stage_name,
                COUNT(*) AS completed_games,
                CAST(SUM(CASE WHEN g.winner_id = g.blue_team_id THEN 1 ELSE 0 END) AS SIGNED) AS blue_wins,
                CAST(SUM(CASE WHEN g.winner_id = g.red_team_id  THEN 1 ELSE 0 END) AS SIGNED) AS red_wins,
                ROUND(100.0 * SUM(CASE WHEN g.winner_id = g.blue_team_id THEN 1 ELSE 0 END) / COUNT(*), 2) AS blue_win_rate_pct,
                ROUND(100.0 * SUM(CASE WHEN g.winner_id = g.red_team_id  THEN 1 ELSE 0 END) / COUNT(*), 2) AS red_win_rate_pct,
                ROUND(AVG(g.duration_sec) / 60.0, 2) AS avg_duration_min
            FROM Game g
            JOIN Match_Series ms     ON ms.series_id    = g.series_id
            JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
            JOIN Tournament t        ON t.tournament_id = ts.tournament_id
            WHERE g.status = 'COMPLETED'
            GROUP BY t.year, ts.stage_name
            ORDER BY t.year ASC, FIELD(ts.stage_name, 'Play-In', 'Swiss', 'Knockout')
        """)
    return jsonify(diversity=diversity, side_bias=side_bias)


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
        rows.append({"champion_id": champ, "champion_name": names[champ], "years": by_year})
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
                         "SELECT tournament_year AS year, champ1_id, champ1_name, champ2_id, champ2_name, "
                         "games_together, CAST(wins_together AS SIGNED) AS wins, win_rate_pct, combined_kda_ratio "
                         "FROM v_champion_synergy" + where +
                         " ORDER BY win_rate_pct DESC, games_together DESC LIMIT 30",
                         [min_games] + params + ([champ] if champ else []))
        else:  # v_champion_synergy has no lane columns, so role pairs come from the base table
            where, params = where_from({**SCOPE, "team": "a.team_id"}, DONE + ["a.position = %s", "b.position = %s"])
            champ = request.args.get("champion")
            if champ:
                where += " AND %s IN (a.champion_id, b.champion_id)"
            rows = query(conn,
                         "SELECT t.year, x.champion_id AS champ1_id, x.champion_name AS champ1_name, "
                         "y.champion_id AS champ2_id, y.champion_name AS champ2_name, "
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
                         " GROUP BY t.year, x.champion_id, x.champion_name, y.champion_id, y.champion_name "
                         "HAVING COUNT(*) >= %s "
                         "ORDER BY win_rate_pct DESC, games_together DESC LIMIT 30",
                         list(pair) + params + ([champ] if champ else []) + [min_games])
    return jsonify(rows=rows)


@bp.get("/matchups")
def matchups():
    min_games = max(request.args.get("min_games", 3, type=int), 1)
    where, params = where_from({"year": "tournament_year", "position": "position", "champion": "champ_id",
                                "opponent": "opponent_champ_id"},
                               ["games_played >= %s"])
    with connect() as conn:
        rows = query(conn,
                     "SELECT tournament_year AS year, position, champ_id, champ_name, "
                     "opponent_champ_id, opponent_champ_name, games_played, "
                     "CAST(wins AS SIGNED) AS wins, win_rate_pct, avg_gold_diff, avg_cs_diff, avg_damage_diff "
                     "FROM v_lane_matchups" + where +
                     " ORDER BY win_rate_pct DESC, games_played DESC, avg_gold_diff DESC LIMIT 30",
                     [min_games] + params)
    return jsonify(rows=rows)
