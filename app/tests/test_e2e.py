"""End-to-end tests: Flask API -> MySQL. Run against a freshly loaded LOCAL database.

Needs TEST_ADMIN_USER / TEST_ADMIN_PASSWORD for an account made with `flask create-admin`.
Synthetic rows (year 2099) are cleaned up automatically in teardown so the suite is repeatable.
"""
import os
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "backend"))
from app import app  # noqa: E402
from db import connect, query  # noqa: E402

USER = os.getenv("TEST_ADMIN_USER")
PASSWORD = os.getenv("TEST_ADMIN_PASSWORD")
pytestmark = pytest.mark.skipif(not (USER and PASSWORD), reason="set TEST_ADMIN_USER and TEST_ADMIN_PASSWORD")


@pytest.fixture(scope="module")
def admin():
    client = app.test_client()
    assert client.post("/api/login", json={"username": USER, "password": PASSWORD}).status_code == 200
    return client


@pytest.fixture(scope="module")
def public():
    return app.test_client()


def post(client, url, body, expect=201):
    res = client.post(url, json=body)
    assert res.status_code == expect, res.get_json()
    return res.get_json()


def test_public_cannot_write_or_read_admin_data(public):
    assert public.post("/api/teams", json={"team_tag": "X"}).status_code == 401
    assert public.delete("/api/teams/1", json={}).status_code == 401
    assert public.get("/api/audit").status_code == 401
    assert public.get("/api/System_User").status_code == 404


def test_viewer_account_is_read_only(public):
    with app.test_request_context():
        for sql in ("SELECT * FROM System_User", "SELECT * FROM Audit_Log", "DELETE FROM Team"):
            with connect("viewer") as conn, pytest.raises(Exception, match="denied"):
                query(conn, sql)


def test_bad_login_and_form_post(public):
    assert public.post("/api/login", json={"username": USER, "password": "wrong-password"}).status_code == 401
    assert public.post("/api/login", json={"username": "' OR 1=1 --", "password": "x"}).status_code == 401
    assert public.post("/api/login", data={"username": USER}).status_code == 415


def test_admin_logout_blocks_protected_routes():
    client = app.test_client()
    assert client.post("/api/login", json={"username": USER, "password": PASSWORD}).status_code == 200
    assert client.get("/api/audit").status_code == 200
    assert client.post("/api/logout", json={}).status_code == 200
    assert client.get("/api/audit").status_code == 401
    assert client.post("/api/teams", json={"team_tag": "NOAUTH"}).status_code == 401


@pytest.mark.parametrize("payload", ["' OR '1'='1", "1; DROP TABLE Team; --", "%' UNION SELECT password_hash FROM System_User --"])
def test_injection_is_inert(public, payload):
    res = public.get("/api/teams", query_string={"q": payload, "team_tag": payload, "sort": payload})
    assert res.status_code == 200 and res.get_json()["rows"] == []
    assert public.get("/api/stats/champions", query_string={"year": payload}).status_code == 200
    assert public.get("/api/teams").get_json()["total"] > 0


def test_stats_match_sql(public):
    with app.test_request_context(), connect("viewer") as conn:
        picks = query(conn, "SELECT COUNT(*) AS n FROM Player_Game_Stats p JOIN Game g USING (game_id) "
                            "WHERE g.status = 'COMPLETED'")[0]["n"]
    for extra in ({}, {"stage": "Swiss"}):
        total = sum(r["games_picked"] for r in public.get("/api/stats/champions", query_string=extra).get_json()["rows"])
        players = sum(r["games_picked"] for r in public.get("/api/stats/players", query_string=extra).get_json()["rows"])
        assert total == players and (extra or total == picks)
    for url in ("teams", "teams?stage=Swiss", "trends", "synergy?pair=JNG-MID", "synergy", "matchups", "options"):
        assert public.get(f"/api/stats/{url}").status_code == 200, url


def _cleanup_test_cup(t_id, team_ids, player_ids):
    """Remove synthetic year-2099 rows in reverse FK order so pytest can be re-run cleanly."""
    with app.test_request_context(), connect("admin") as conn:
        cur = conn.cursor()
        try:
            if t_id is not None:
                cur.execute(
                    "DELETE g FROM Game g "
                    "JOIN Match_Series ms ON ms.series_id = g.series_id "
                    "JOIN Tournament_Stage ts ON ts.stage_id = ms.stage_id "
                    "WHERE ts.tournament_id = %s",
                    (t_id,),
                )
                cur.execute(
                    "DELETE ms FROM Match_Series ms "
                    "JOIN Tournament_Stage ts ON ts.stage_id = ms.stage_id "
                    "WHERE ts.tournament_id = %s",
                    (t_id,),
                )
                cur.execute("DELETE FROM Roster WHERE tournament_id = %s", (t_id,))
                cur.execute("DELETE FROM Tournament_Stage WHERE tournament_id = %s", (t_id,))
                cur.execute("DELETE FROM Tournament WHERE tournament_id = %s", (t_id,))
            if player_ids:
                placeholders = ",".join(["%s"] * len(player_ids))
                cur.execute(f"DELETE FROM Player WHERE player_id IN ({placeholders})", tuple(player_ids))
            if team_ids:
                placeholders = ",".join(["%s"] * len(team_ids))
                cur.execute(f"DELETE FROM Team WHERE team_id IN ({placeholders})", tuple(team_ids))
            conn.commit()
        finally:
            cur.close()


def test_full_match_flow(admin):
    """Build a Fearless tournament, record a Bo3 and check every rule surfaces as a clear error."""
    t = None
    teams = []
    player_ids = []
    try:
        t = post(admin, "/api/tournaments", {"name": "Test Cup", "year": 2099, "host_region": "VN",
                                             "patch_version": "99.1", "draft_mode": "FEARLESS"})["id"]
        stage = post(admin, "/api/stages", {"tournament_id": t, "stage_name": "Knockout", "format": "Bo3"})["id"]
        teams = [post(admin, "/api/teams", {"team_name": f"Test {x}", "team_tag": f"TST{x}", "region": "VN"})["id"] for x in "AB"]
        roles = ["TOP", "JNG", "MID", "BOT", "SUP"]
        roster = {}
        for team in teams:
            for role in roles:
                p = post(admin, "/api/players", {"ign": f"t{team}{role}", "primary_role": role})["id"]
                player_ids.append(p)
                post(admin, "/api/rosters", {"tournament_id": t, "team_id": team, "player_id": p,
                                             "assigned_role": role, "is_starter": 1})
                roster[team, role] = p
        series = post(admin, "/api/series", {"stage_id": stage, "series_round": "Final", "team1_id": teams[0],
                                             "team2_id": teams[1], "best_of": 3, "scheduled_date": "2026-12-24"})["id"]

        def game(number, first_champion, **changes):
            stats = [{"player_id": roster[team, role], "team_id": team, "position": role,
                      "champion_id": first_champion + i * 5 + j, "kills": 1, "deaths": 1, "assists": 1}
                     for i, team in enumerate(teams) for j, role in enumerate(roles)]
            return {"series_id": series, "game_number": number, "blue_team_id": teams[0], "red_team_id": teams[1],
                    "winner_id": teams[0], "status": "COMPLETED", "duration_sec": 1800,
                    "bans": [], "stats": stats, **changes}

        first = post(admin, "/api/games/record", game(1, 1))
        assert first["series_status"] == "IN_PROGRESS"

        error = post(admin, "/api/games/record", game(2, 1), expect=400)["error"]
        assert "Fearless" in error
        bad_ban = [{"ban_turn": 1, "team_id": teams[0], "champion_id": 20}]
        assert "banned" in post(admin, "/api/games/record", game(2, 20, bans=bad_ban), expect=400)["error"]
        stranger = game(2, 20)
        stranger["stats"][0]["player_id"] = 1
        assert "Roster" in post(admin, "/api/games/record", stranger, expect=400)["error"]
        games = admin.get(f"/api/games?series_id={series}").get_json()
        assert games["total"] == 1, "rejected games must be rolled back completely"

        second = post(admin, "/api/games/record", game(2, 20))
        assert second["series_status"] == "COMPLETED" and second["series_winner_id"] == teams[0]
        assert admin.delete(f"/api/games/{second['game_id']}", json={}).status_code == 400
        assert admin.put(f"/api/games/{second['game_id']}", json={"winner_id": teams[1]}).status_code == 400
        assert admin.delete(f"/api/teams/{teams[0]}", json={}).status_code == 409

        log = admin.get("/api/audit?table=Game&action=INSERT").get_json()["rows"]
        assert any(r["changed_by"] == USER and str(r["record_id"]) == str(second["game_id"]) for r in log)
    finally:
        _cleanup_test_cup(t, teams, player_ids)


def test_crud_update_delete_and_walkover(admin):
    team = post(admin, "/api/teams", {"team_name": "Temp", "team_tag": "TMP99", "region": "VN"})["id"]
    post(admin, "/api/teams", {"team_name": "Again", "team_tag": "TMP99", "region": "VN"}, expect=409)
    assert admin.put(f"/api/teams/{team}", json={"region": "LCK"}).status_code == 200
    assert admin.get("/api/teams?q=TMP99").get_json()["rows"][0]["region"] == "LCK"
    series = post(admin, "/api/series", {"stage_id": 1, "series_round": "Temp", "team1_id": 1, "team2_id": team,
                                         "best_of": 1, "scheduled_date": "2026-12-24"})["id"]
    other = post(admin, "/api/series", {"stage_id": 1, "series_round": "Temp2", "team1_id": 1, "team2_id": team,
                                        "best_of": 1, "scheduled_date": "2026-12-24"})["id"]
    assert post(admin, f"/api/series/{series}/status", {"status": "WALKOVER", "winner_id": 1}, expect=200)["winner_id"] == 1
    assert admin.delete(f"/api/series/{other}", json={}).status_code == 200
    assert admin.delete(f"/api/series/{series}", json={}).status_code == 200
    assert admin.delete(f"/api/teams/{team}", json={}).status_code == 200