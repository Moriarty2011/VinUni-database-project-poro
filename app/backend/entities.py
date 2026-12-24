"""CRUD, search/filter/sort, match recording and audit log.

Table and column names come only from the fixed RESOURCES map below (never from the
request); every value is a bound parameter.
"""
import json

from flask import Blueprint, abort, jsonify, request

from auth import admin_required
from db import call, connect, execute, query

bp = Blueprint("entities", __name__)

RESOURCES = {
    "tournaments": {
        "table": "Tournament", "pk": ["tournament_id"],
        "fields": ["name", "year", "host_region", "patch_version", "draft_mode"],
        "select": "SELECT * FROM Tournament"},
    "stages": {
        "table": "Tournament_Stage", "pk": ["stage_id"],
        "fields": ["tournament_id", "stage_name", "format"],
        "select": "SELECT s.*, t.name AS tournament FROM Tournament_Stage s JOIN Tournament t USING (tournament_id)"},
    "teams": {
        "table": "Team", "pk": ["team_id"], "fields": ["team_name", "team_tag", "region"],
        "select": "SELECT * FROM Team"},
    "players": {
        "table": "Player", "pk": ["player_id"],
        "fields": ["ign", "real_name", "nationality", "primary_role"],
        "select": "SELECT * FROM Player"},
    "rosters": {
        "table": "Roster", "pk": ["tournament_id", "team_id", "player_id"],
        "fields": ["tournament_id", "team_id", "player_id", "assigned_role", "is_starter"],
        "select": "SELECT r.*, t.year, tm.team_tag, p.ign FROM Roster r JOIN Tournament t USING (tournament_id) "
                  "JOIN Team tm USING (team_id) JOIN Player p USING (player_id)"},
    "champions": {
        "table": "Champion", "pk": ["champion_id"],
        "fields": ["champion_name", "primary_class", "damage_type", "release_patch"],
        "select": "SELECT * FROM Champion"},
    "series": {
        "table": "Match_Series", "pk": ["series_id"],
        "fields": ["stage_id", "series_round", "team1_id", "team2_id", "best_of", "scheduled_date"],
        "select": "SELECT m.*, t.year, s.stage_name, a.team_tag AS team1, b.team_tag AS team2, w.team_tag AS winner "
                  "FROM Match_Series m JOIN Tournament_Stage s USING (stage_id) "
                  "JOIN Tournament t USING (tournament_id) JOIN Team a ON a.team_id = m.team1_id "
                  "JOIN Team b ON b.team_id = m.team2_id LEFT JOIN Team w ON w.team_id = m.winner_id"},
    "games": {
        "table": "Game", "pk": ["game_id"], "fields": ["duration_sec", "played_at"],
        "select": "SELECT g.*, t.year, s.stage_name, b.team_tag AS blue, r.team_tag AS red, w.team_tag AS winner "
                  "FROM Game g JOIN Match_Series m USING (series_id) JOIN Tournament_Stage s USING (stage_id) "
                  "JOIN Tournament t USING (tournament_id) JOIN Team b ON b.team_id = g.blue_team_id "
                  "JOIN Team r ON r.team_id = g.red_team_id LEFT JOIN Team w ON w.team_id = g.winner_id"},
}
FINAL = ("COMPLETED", "WALKOVER", "CANCELLED")


class Rejected(Exception):
    """A business rule refused the request."""


def resource(name):
    return RESOURCES.get(name) or abort(404)


def body_values(cfg, data, require_all):
    unknown = set(data) - set(cfg["fields"])
    if unknown:
        raise Rejected(f"These fields cannot be set here: {', '.join(sorted(unknown))}.")
    values = {k: (None if v == "" else v) for k, v in data.items()}
    if not values:
        raise Rejected("Nothing to save.")
    if require_all:
        optional = {"real_name", "nationality", "release_patch"}
        missing = [f for f in cfg["fields"] if f not in optional and values.get(f) is None]
        if missing:
            raise Rejected(f"Missing required fields: {', '.join(missing)}.")
    return values


def key_clause(cfg, key):
    parts = key.split(":")
    if len(parts) != len(cfg["pk"]) or not all(p.isdigit() for p in parts):
        abort(404)
    return " AND ".join(f"`{c}` = %s" for c in cfg["pk"]), [int(p) for p in parts]


def find(conn, cfg, key):
    where, params = key_clause(cfg, key)
    rows = query(conn, f"SELECT * FROM {cfg['table']} WHERE {where}", params)
    return (rows[0], where, params) if rows else abort(404)


@bp.get("/api/<name>")
def list_rows(name):
    cfg = resource(name)
    with connect() as conn:
        columns = list(query(conn, f"SELECT * FROM ({cfg['select']}) x LIMIT 1"))
        columns = list(columns[0]) if columns else cfg["pk"] + cfg["fields"]
        where, params = [], []
        term = request.args.get("q", "").strip()
        if term:
            where.append("CONCAT_WS(' ', " + ", ".join(f"`{c}`" for c in columns) + ") LIKE %s")
            params.append(f"%{term}%")
        for col in columns:  # exact-match filters, e.g. ?year=2025&team_tag=T1
            if request.args.get(col):
                where.append(f"`{col}` = %s")
                params.append(request.args[col])
        sql = f"SELECT * FROM ({cfg['select']}) x" + (" WHERE " + " AND ".join(where) if where else "")
        total = query(conn, f"SELECT COUNT(*) AS n FROM ({sql}) c", params)[0]["n"]
        sort = request.args.get("sort")
        sort = sort if sort in columns else cfg["pk"][0]
        order = "DESC" if request.args.get("order") == "desc" else "ASC"
        size = min(max(request.args.get("limit", 50, type=int), 1), 500)
        page = max(request.args.get("page", 1, type=int), 1)
        rows = query(conn, f"{sql} ORDER BY `{sort}` {order} LIMIT %s OFFSET %s",
                     params + [size, (page - 1) * size])
    return jsonify(rows=rows, total=total, page=page, limit=size)


@bp.post("/api/<name>")
@admin_required
def create(name):
    cfg = resource(name)
    if name == "games":
        raise Rejected("Record games through the Record Match form.")
    v = body_values(cfg, request.get_json(), require_all=True)
    with connect() as conn:
        if name == "rosters":
            call(conn, "sp_add_roster_entry", [v[f] for f in cfg["fields"]])
            return jsonify(ok=True), 201
        cols = ", ".join(f"`{c}`" for c in v)
        marks = ", ".join(["%s"] * len(v))
        new_id, _ = execute(conn, f"INSERT INTO {cfg['table']} ({cols}) VALUES ({marks})", v.values())
    return jsonify(id=new_id), 201


@bp.put("/api/<name>/<key>")
@admin_required
def update(name, key):
    cfg = resource(name)
    data = request.get_json()
    if name == "rosters":  # the composite key is not editable
        data = {k: v for k, v in data.items() if k not in cfg["pk"]}
    v = body_values(cfg, data, require_all=False)
    with connect() as conn:
        old, where, params = find(conn, cfg, key)
        merged = {**old, **v}
        if name == "series":
            structural = ("stage_id", "team1_id", "team2_id", "best_of")
            changed = any(str(merged[f]) != str(old[f]) for f in structural)
            if changed and query(conn, "SELECT 1 FROM Game WHERE series_id = %s LIMIT 1", params):
                raise Rejected("This series already has games, so its stage, teams and best-of are locked.")
        if name == "rosters" and str(merged["is_starter"]) == "1":
            taken = query(conn, "SELECT 1 FROM Roster WHERE tournament_id = %s AND team_id = %s "
                                "AND assigned_role = %s AND is_starter = TRUE AND player_id <> %s",
                          (old["tournament_id"], old["team_id"], merged["assigned_role"], old["player_id"]))
            if taken:
                raise Rejected("That team already has a starter in this role.")
        sets = ", ".join(f"`{c}` = %s" for c in v)
        execute(conn, f"UPDATE {cfg['table']} SET {sets} WHERE {where}", list(v.values()) + params)
    return jsonify(ok=True)


@bp.delete("/api/<name>/<key>")
@admin_required
def delete(name, key):
    cfg = resource(name)
    with connect() as conn:
        old, where, params = find(conn, cfg, key)
        if name == "rosters":
            played = query(conn,
                           "SELECT 1 FROM Player_Game_Stats p JOIN Game g USING (game_id) "
                           "JOIN Match_Series m USING (series_id) JOIN Tournament_Stage s USING (stage_id) "
                           "WHERE s.tournament_id = %s AND p.team_id = %s AND p.player_id = %s LIMIT 1", params)
            if played:
                raise Rejected("This player has recorded games for this roster, so the entry cannot be removed.")
        if name == "games":
            conn.start_transaction()
            status = query(conn, "SELECT status FROM Match_Series WHERE series_id = %s FOR UPDATE",
                           (old["series_id"],))[0]["status"]
            if status in FINAL:
                raise Rejected(f"The series is {status}; its games can no longer be deleted.")
        execute(conn, f"DELETE FROM {cfg['table']} WHERE {where}", params)
        if name == "games":
            if not query(conn, "SELECT 1 FROM Game WHERE series_id = %s LIMIT 1", (old["series_id"],)):
                execute(conn, "UPDATE Match_Series SET status = 'SCHEDULED' WHERE series_id = %s",
                        (old["series_id"],))
            conn.commit()
    return jsonify(ok=True)


@bp.post("/api/series/<int:series_id>/status")
@admin_required
def series_status(series_id):
    data = request.get_json()
    if data.get("status") not in ("SCHEDULED", "IN_PROGRESS", "WALKOVER", "CANCELLED"):
        raise Rejected("Choose SCHEDULED, IN_PROGRESS, WALKOVER or CANCELLED. "
                       "COMPLETED is set automatically when games are recorded.")
    with connect() as conn:
        rows = call(conn, "sp_update_match_series_status",
                    [series_id, data["status"], data.get("winner_id") or None])
    return jsonify(rows[0])


@bp.get("/api/series/<int:series_id>/entry")
@admin_required
def entry_form(series_id):
    """Everything the Record Match form needs for one series."""
    with connect() as conn:
        rows = query(conn, f"SELECT * FROM ({RESOURCES['series']['select']}) x WHERE series_id = %s", (series_id,))
        if not rows:
            abort(404)
        series = rows[0]
        roster = query(conn,
                       "SELECT r.team_id, r.player_id, p.ign, r.assigned_role, r.is_starter FROM Roster r "
                       "JOIN Player p USING (player_id) JOIN Tournament_Stage s USING (tournament_id) "
                       "WHERE s.stage_id = %s AND r.team_id IN (%s, %s) ORDER BY r.is_starter DESC, p.ign",
                       (series["stage_id"], series["team1_id"], series["team2_id"]))
        champions = query(conn, "SELECT champion_id, champion_name FROM Champion ORDER BY champion_name")
        next_number = query(conn, "SELECT COALESCE(MAX(game_number), 0) + 1 AS n FROM Game WHERE series_id = %s",
                            (series_id,))[0]["n"]
        used = query(conn, "SELECT DISTINCT c.champion_name FROM Player_Game_Stats p JOIN Game g USING (game_id) "
                           "JOIN Champion c USING (champion_id) WHERE g.series_id = %s AND g.status <> 'REMAKE' "
                           "ORDER BY 1", (series_id,))
        mode = query(conn, "SELECT draft_mode FROM Tournament WHERE year = %s", (series["year"],))[0]["draft_mode"]
    return jsonify(series=series, roster=roster, champions=champions, next_game_number=next_number,
                   draft_mode=mode, used_champions=[u["champion_name"] for u in used])


@bp.post("/api/games/record")
@admin_required
def record_game():
    d = request.get_json()
    required = ["series_id", "game_number", "blue_team_id", "red_team_id", "status", "duration_sec"]
    missing = [f for f in required if d.get(f) in (None, "")]
    if missing:
        raise Rejected(f"Missing required fields: {', '.join(missing)}.")
    if d["status"] != "REMAKE" and not d.get("winner_id"):
        raise Rejected("Choose the winner (only a REMAKE has none).")
    args = [d["series_id"], d["game_number"], d["blue_team_id"], d["red_team_id"], d.get("winner_id") or None,
            d["status"], d["duration_sec"], d.get("played_at") or None,
            json.dumps(d.get("bans") or []), json.dumps(d.get("stats") or []), 0]
    with connect() as conn:
        rows = call(conn, "sp_record_game_result", args)  # commits or rolls back as one transaction
    return jsonify(rows[0]), 201


@bp.get("/api/audit")
@admin_required
def audit():
    where, params = [], []
    for arg, clause in (("table", "a.table_name = %s"), ("action", "a.action_type = %s"),
                        ("from", "a.changed_at >= %s")):
        if request.args.get(arg):
            where.append(clause)
            params.append(request.args[arg])
    if request.args.get("to"):  # inclusive end date; a plain range keeps partition pruning
        where.append("a.changed_at < DATE_ADD(%s, INTERVAL 1 DAY)")
        params.append(request.args["to"])
    sql = ("SELECT a.log_id, a.changed_at, a.table_name, a.record_id, a.action_type, "
           "COALESCE(u.username, a.changed_by) AS changed_by, CAST(a.details AS CHAR) AS details "
           "FROM Audit_Log a LEFT JOIN System_User u ON a.changed_by = CAST(u.user_id AS CHAR)")
    if where:
        sql += " WHERE " + " AND ".join(where)
    with connect() as conn:
        rows = query(conn, sql + " ORDER BY a.log_id DESC LIMIT 200", params)
    return jsonify(rows=rows)
