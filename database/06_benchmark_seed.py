#!/usr/bin/env python3
"""
COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
File: database/06_benchmark_seed.py
Activity 4, Task 20: Synthetic 100k+ Row Benchmark Seeder & OLTP Workload Simulator

Usage:
  # Seed 100,000+ synthetic rows across Match_Series, Game, Game_Ban, Player_Game_Stats, Audit_Log:
  python3 database/06_benchmark_seed.py --rows 100000

  # Seed + run concurrent OLTP workload simulation (writes via sp_record_game_result + analytics reads):
  python3 database/06_benchmark_seed.py --rows 100000 --oltp --oltp-threads 4 --oltp-ops 40

  # Remove all synthetic benchmark rows cleanly (restores exact Worlds 2024-2026 dataset):
  python3 database/06_benchmark_seed.py --cleanup

Connection settings are read from CLI flags or environment variables (.env if python-dotenv is installed):
  DB_HOST (default: 127.0.0.1), DB_PORT (default: 3306), DB_USER (default: root),
  DB_PASSWORD (default: prompt or empty), DB_NAME (default: poro_worlds).
"""

import argparse
import getpass
import json
import os
import random
import statistics
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timedelta

try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass

try:
    import mysql.connector
    from mysql.connector import Error as MySQLError
except ImportError:
    print("ERROR: mysql-connector-python is required. Install via: pip install mysql-connector-python", file=sys.stderr)
    sys.exit(1)

ROLES = ("TOP", "JNG", "MID", "BOT", "SUP")
BENCH_ACTOR = "bench_seed_script"
OLTP_ACTOR = "bench_oltp_worker"
BENCH_ROUND_PREFIX = "__BENCH_"


def get_connection(cfg):
    return mysql.connector.connect(
        host=cfg["host"],
        port=cfg["port"],
        user=cfg["user"],
        password=cfg["password"],
        database=cfg["database"],
        autocommit=False,
        charset="utf8mb4",
        ssl_disabled=True,  # Avoids Windows Python 3.11 cert-store ASN.1 error on local MySQL
    )


def cleanup_benchmark_data(conn):
    """Remove all synthetic benchmark rows cleanly in reverse FK order."""
    cur = conn.cursor()
    t0 = time.perf_counter()
    try:
        cur.execute("SET SESSION SQL_SAFE_UPDATES = 0")
        cur.execute("SET @app_user_id = %s", (BENCH_ACTOR,))

        # Delete synthetic games (ON DELETE CASCADE removes Game_Ban & Player_Game_Stats)
        cur.execute(
            """
            DELETE g FROM Game g
            JOIN Match_Series ms ON ms.series_id = g.series_id
            WHERE ms.series_round LIKE %s
            """,
            (f"{BENCH_ROUND_PREFIX}%",),
        )
        del_games = cur.rowcount

        cur.execute(
            "DELETE FROM Match_Series WHERE series_round LIKE %s",
            (f"{BENCH_ROUND_PREFIX}%",),
        )
        del_series = cur.rowcount

        # Delete synthetic & cleanup-generated Audit_Log entries
        cur.execute(
            "DELETE FROM Audit_Log WHERE changed_by IN (%s, %s)",
            (BENCH_ACTOR, OLTP_ACTOR),
        )
        del_audit = cur.rowcount

        cur.execute("SET @app_user_id = NULL")
        conn.commit()
        dt = time.perf_counter() - t0
        print(
            f"[CLEANUP] Removed {del_series:,} Match_Series, {del_games:,} Games "
            f"(+ cascaded Game_Ban/Player_Game_Stats), and {del_audit:,} Audit_Log rows in {dt:.2f}s."
        )
    finally:
        cur.close()


def load_reference_metadata(conn):
    """
    Load real Worlds 2024-2026 tournaments, stages, valid 5-role team rosters,
    and champions so all synthetic rows satisfy every FK, CHECK, Roster, and Fearless rule.
    """
    cur = conn.cursor(dictionary=True)
    try:
        cur.execute(
            """
            SELECT t.tournament_id, t.year, t.draft_mode,
                   MIN(ts.stage_id) AS default_stage_id
            FROM Tournament t
            JOIN Tournament_Stage ts ON ts.tournament_id = t.tournament_id
            WHERE t.year IN (2024, 2025, 2026)
            GROUP BY t.tournament_id, t.year, t.draft_mode
            ORDER BY t.year
            """
        )
        tournaments = cur.fetchall()
        if not tournaments:
            raise RuntimeError("No seeded 2024-2026 tournaments found. Run 01_schema_ddl.sql and 04_seed_data.sql first.")

        cur.execute("SELECT champion_id FROM Champion ORDER BY champion_id")
        champions = [r["champion_id"] for r in cur.fetchall()]
        if len(champions) < 40:
            raise RuntimeError(f"Expected >= 40 champions for Fearless Bo3 generation, found {len(champions)}.")

        # Map tournament_id -> {team_id: {role: player_id}} for teams with all 5 roles rostered
        cur.execute(
            """
            SELECT tournament_id, team_id, player_id, assigned_role, is_starter
            FROM Roster
            ORDER BY tournament_id, team_id, is_starter DESC, player_id
            """
        )
        raw_rosters = {}
        for r in cur.fetchall():
            tid = r["tournament_id"]
            team_id = r["team_id"]
            role = r["assigned_role"]
            raw_rosters.setdefault(tid, {}).setdefault(team_id, {})
            if role not in raw_rosters[tid][team_id]:
                raw_rosters[tid][team_id][role] = r["player_id"]

        valid_rosters = {}
        for t in tournaments:
            tid = t["tournament_id"]
            teams_ok = {
                team_id: role_map
                for team_id, role_map in raw_rosters.get(tid, {}).items()
                if all(role in role_map for role in ROLES)
            }
            if len(teams_ok) < 2:
                raise RuntimeError(f"Tournament {t['year']} has fewer than 2 teams with full 5-role rosters.")
            valid_rosters[tid] = teams_ok

        return tournaments, valid_rosters, champions
    finally:
        cur.close()


def random_timestamp_in_year(rng, year):
    start = datetime(year, 1, 1, 0, 0, 0)
    days = 365 if (year % 4 != 0) else 366
    return start + timedelta(seconds=rng.randint(0, days * 86400 - 1))


def seed_benchmark_dataset(conn, target_rows, seed=42, batch_size=250):
    """
    Generate `target_rows`+ synthetic rows distributed across:
      - Match_Series, Game, Game_Ban, Player_Game_Stats (~58% of target)
      - Audit_Log across years 2024, 2025, 2026 (~42% of target, populating p2024/p2025/p2026)
    All inserts respect every PK/FK/UNIQUE/CHECK constraint and active MySQL trigger.
    """
    rng = random.Random(seed)
    tournaments, valid_rosters, champions = load_reference_metadata(conn)

    # Per Bo3 series (2 COMPLETED games): 1 Match_Series + 2 Games + 20 Game_Bans + 20 Player_Game_Stats = 43 core rows
    # Plus ~3 trigger-generated Audit_Log rows = 46 rows/series.
    # Allocate ~60% to operational match telemetry and ~40% to year-partitioned Audit_Log rows.
    num_series = max(30, int((target_rows * 0.60) // 46))
    # Make divisible by len(tournaments) for balanced 2024/2025/2026 distribution
    num_series = ((num_series + len(tournaments) - 1) // len(tournaments)) * len(tournaments)
    core_est = num_series * 46
    audit_bulk_rows = max(15000, target_rows - core_est)

    print(
        f"[SEED] Target >= {target_rows:,} synthetic rows | Plan: "
        f"{num_series:,} Bo3 Match_Series, {num_series * 2:,} Games, "
        f"{num_series * 20:,} Game_Bans, {num_series * 20:,} Player_Game_Stats, "
        f"{audit_bulk_rows:,} explicit Audit_Log rows (2024-2026)."
    )

    cur = conn.cursor()
    t_start = time.perf_counter()

    cur.execute("SET @app_user_id = %s", (BENCH_ACTOR,))

    series_inserted = 0
    games_inserted = 0
    bans_inserted = 0
    pgs_inserted = 0

    try:
        for batch_start in range(0, num_series, batch_size):
            batch_end = min(batch_start + batch_size, num_series)
            batch_meta = []

            # 1. Insert Match_Series as IN_PROGRESS (so trg_game_bi_validate permits inserting Games)
            series_params = []
            for idx in range(batch_start, batch_end):
                t = tournaments[idx % len(tournaments)]
                tid = t["tournament_id"]
                team_ids = list(valid_rosters[tid].keys())
                t1, t2 = rng.sample(team_ids, 2)
                s_date = datetime(t["year"], 10, 1) + timedelta(days=rng.randint(0, 35))
                series_params.append((
                    t["default_stage_id"],
                    f"{BENCH_ROUND_PREFIX}Bo3_{idx:05d}",
                    t1, t2, 3, "IN_PROGRESS", None, s_date.date()
                ))
                batch_meta.append((t, t1, t2, s_date))

            # Insert Match_Series individually or capture sequential IDs via executemany?
            # Use individual execute inside a single transaction for guaranteed exact LAST_INSERT_ID()
            series_sql = """
                INSERT INTO Match_Series
                    (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
            """
            game_sql = """
                INSERT INTO Game
                    (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
                VALUES (%s, %s, %s, %s, %s, 'COMPLETED', %s, %s)
            """
            ban_sql = """
                INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
                VALUES (%s, %s, %s, %s)
            """
            pgs_sql = """
                INSERT INTO Player_Game_Stats
                    (game_id, player_id, team_id, champion_id, position,
                     kills, deaths, assists, gold_earned, minion_kills,
                     monster_kills, damage_to_champions, vision_score)
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
            """
            finalize_sql = """
                UPDATE Match_Series SET status = 'COMPLETED', winner_id = %s WHERE series_id = %s
            """

            ban_batch = []
            pgs_batch = []
            finalize_batch = []

            for params, (t, t1, t2, s_date) in zip(series_params, batch_meta):
                cur.execute(series_sql, params)
                sid = cur.lastrowid
                series_inserted += 1

                tid = t["tournament_id"]
                roster_t1 = valid_rosters[tid][t1]
                roster_t2 = valid_rosters[tid][t2]

                # Pick 40 distinct champions: G1 picks [0:10], G1 bans [10:20], G2 picks [20:30], G2 bans [30:40]
                # Guarantees 0 ban/pick conflicts and 0 Fearless Draft repeats across 2025-2026!
                pool = rng.sample(champions, 40)
                series_winner = rng.choice((t1, t2))

                for g_num in (1, 2):
                    blue_id, red_id = (t1, t2) if g_num == 1 else (t2, t1)
                    duration = rng.randint(1320, 2640)
                    played_at = s_date + timedelta(hours=12 + g_num, minutes=rng.randint(0, 59))
                    cur.execute(game_sql, (sid, g_num, blue_id, red_id, series_winner, duration, played_at))
                    gid = cur.lastrowid
                    games_inserted += 1

                    picks = pool[0:10] if g_num == 1 else pool[20:30]
                    bans = pool[10:20] if g_num == 1 else pool[30:40]

                    for b_idx, cid in enumerate(bans, start=1):
                        ban_team = blue_id if (b_idx % 2 == 1) else red_id
                        ban_batch.append((gid, b_idx, ban_team, cid))

                    # 5 Blue players + 5 Red players
                    for side_offset, side_team in ((0, blue_id), (5, red_id)):
                        side_roster = roster_t1 if side_team == t1 else roster_t2
                        is_win = (side_team == series_winner)
                        for r_idx, role in enumerate(ROLES):
                            kills = rng.randint(2, 11) if is_win else rng.randint(0, 6)
                            deaths = rng.randint(0, 4) if is_win else rng.randint(2, 9)
                            assists = rng.randint(4, 18) if is_win else rng.randint(1, 10)
                            gold = rng.randint(10500, 18500) if is_win else rng.randint(7500, 14500)
                            cs_minions = rng.randint(25, 65) if role == "SUP" else rng.randint(160, 340)
                            cs_monsters = rng.randint(120, 240) if role == "JNG" else rng.randint(0, 25)
                            dmg = rng.randint(5000, 14000) if role == "SUP" else rng.randint(12000, 42000)
                            vision = rng.randint(55, 120) if role == "SUP" else rng.randint(15, 55)
                            pgs_batch.append((
                                gid, side_roster[role], side_team, picks[side_offset + r_idx], role,
                                kills, deaths, assists, gold, cs_minions, cs_monsters, dmg, vision
                            ))

                finalize_batch.append((series_winner, sid))

            cur.executemany(ban_sql, ban_batch)
            bans_inserted += len(ban_batch)

            cur.executemany(pgs_sql, pgs_batch)
            pgs_inserted += len(pgs_batch)

            cur.executemany(finalize_sql, finalize_batch)
            conn.commit()

            elapsed = time.perf_counter() - t_start
            print(
                f"  [Batch {batch_end:,}/{num_series:,} series] "
                f"Games={games_inserted:,} Bans={bans_inserted:,} PGS={pgs_inserted:,} ({elapsed:.1f}s)"
            )

        # 2. Bulk-insert year-distributed Audit_Log rows across 2024, 2025, 2026 partitions
        audit_sql = """
            INSERT INTO Audit_Log (changed_at, table_name, record_id, action_type, changed_by, details)
            VALUES (%s, %s, %s, %s, %s, %s)
        """
        tables = ("Match_Series", "Game", "Roster", "Player_Game_Stats")
        actions = ("INSERT", "UPDATE", "DELETE")
        years = (2024, 2025, 2026)

        audit_inserted = 0
        audit_chunk = 5000
        for offset in range(0, audit_bulk_rows, audit_chunk):
            chunk_n = min(audit_chunk, audit_bulk_rows - offset)
            rows = []
            for i in range(chunk_n):
                yr = years[(offset + i) % 3]
                ts = random_timestamp_in_year(rng, yr)
                tbl = tables[(offset + i) % 4]
                act = actions[(offset + i) % 3]
                rec_id = str(100000 + offset + i)
                details = json.dumps({"benchmark": True, "year": yr, "seq": offset + i})
                rows.append((ts, tbl, rec_id, act, BENCH_ACTOR, details))
            cur.executemany(audit_sql, rows)
            conn.commit()
            audit_inserted += chunk_n

        cur.execute("SET @app_user_id = NULL")
        conn.commit()

        # Report actual partition counts & total rows
        cur.execute(
            """
            SELECT PARTITION_NAME, TABLE_ROWS
            FROM information_schema.PARTITIONS
            WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'Audit_Log'
            ORDER BY PARTITION_ORDINAL_POSITION
            """
        )
        part_rows = cur.fetchall()

        total_dt = time.perf_counter() - t_start
        total_inserted = series_inserted + games_inserted + bans_inserted + pgs_inserted + audit_inserted
        print("\n=== BENCHMARK SEED COMPLETE ===")
        print(f"Match_Series inserted      : {series_inserted:,}")
        print(f"Game inserted              : {games_inserted:,}")
        print(f"Game_Ban inserted          : {bans_inserted:,}")
        print(f"Player_Game_Stats inserted : {pgs_inserted:,}")
        print(f"Audit_Log bulk inserted    : {audit_inserted:,} (+ trigger audit rows)")
        print(f"Total explicit rows seeded : {total_inserted:,} in {total_dt:.2f}s ({total_inserted / max(total_dt, 0.01):,.0f} rows/s)")
        print("Audit_Log Partition Estimates:", ", ".join(f"{p}={r}" for p, r in part_rows))
    finally:
        cur.close()


def run_oltp_simulation(cfg, threads=4, total_ops=40, write_ratio=0.30, seed=99):
    """
    Simulate concurrent OLTP workloads:
      - 30% transactional writes via sp_record_game_result (Bo1 series + 10 bans + 10 stats)
      - 70% filtered analytics reads across views & date-partitioned Audit_Log
    """
    conn = get_connection(cfg)
    try:
        tournaments, valid_rosters, champions = load_reference_metadata(conn)
    finally:
        conn.close()

    read_queries = [
        ("v_champion_pos_stats", "SELECT * FROM v_champion_pos_stats WHERE tournament_year = 2026 AND position = 'MID' ORDER BY games_picked DESC LIMIT 10"),
        ("v_team_standings", "SELECT * FROM v_team_standings WHERE tournament_year = 2025 ORDER BY series_wins DESC LIMIT 10"),
        ("v_champion_synergy", "SELECT * FROM v_champion_synergy WHERE tournament_year = 2026 AND games_together >= 5 ORDER BY win_rate_pct DESC LIMIT 10"),
        ("v_lane_matchups", "SELECT * FROM v_lane_matchups WHERE tournament_year = 2025 AND position = 'TOP' AND games_played >= 3 ORDER BY win_rate_pct DESC LIMIT 10"),
        ("Audit_Log_p2026", "SELECT log_id, table_name, action_type FROM Audit_Log WHERE table_name = 'Match_Series' AND changed_at >= '2026-01-01' AND changed_at < '2027-01-01' LIMIT 50"),
    ]

    def worker(worker_id, ops_for_worker):
        rng = random.Random(seed + worker_id * 1009)
        w_conn = get_connection(cfg)
        w_cur = w_conn.cursor()
        write_lat = []
        read_lat = []
        errors = 0

        try:
            w_cur.execute("SET @app_user_id = %s", (OLTP_ACTOR,))
            for op_idx in range(ops_for_worker):
                is_write = rng.random() < write_ratio
                t0 = time.perf_counter()
                try:
                    if is_write:
                        t = rng.choice(tournaments)
                        tid = t["tournament_id"]
                        t1, t2 = rng.sample(list(valid_rosters[tid].keys()), 2)
                        pool = rng.sample(champions, 20)
                        picks, bans = pool[:10], pool[10:20]

                        w_cur.execute(
                            """
                            INSERT INTO Match_Series
                                (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
                            VALUES (%s, %s, %s, %s, 1, 'SCHEDULED', NULL, %s)
                            """,
                            (t["default_stage_id"], f"{BENCH_ROUND_PREFIX}OLTP_W{worker_id}_{op_idx}", t1, t2, f"{t['year']}-10-15"),
                        )
                        sid = w_cur.lastrowid
                        w_conn.commit()

                        bans_json = json.dumps([
                            {"ban_turn": i + 1, "team_id": t1 if i % 2 == 0 else t2, "champion_id": cid}
                            for i, cid in enumerate(bans)
                        ])
                        stats_list = []
                        for offset, team_id in ((0, t1), (5, t2)):
                            rmap = valid_rosters[tid][team_id]
                            for r_idx, role in enumerate(ROLES):
                                stats_list.append({
                                    "player_id": rmap[role],
                                    "team_id": team_id,
                                    "champion_id": picks[offset + r_idx],
                                    "position": role,
                                    "kills": rng.randint(0, 8),
                                    "deaths": rng.randint(0, 6),
                                    "assists": rng.randint(1, 14),
                                    "gold_earned": rng.randint(9000, 16000),
                                    "minion_kills": rng.randint(30, 280),
                                    "monster_kills": rng.randint(0, 180),
                                    "damage_to_champions": rng.randint(6000, 32000),
                                    "vision_score": rng.randint(18, 95),
                                })

                        w_cur.callproc(
                            "sp_record_game_result",
                            (sid, 1, t1, t2, t1, "COMPLETED", rng.randint(1500, 2400),
                             f"{t['year']}-10-15 14:00:00", bans_json, json.dumps(stats_list), 0),
                        )
                        for _ in w_cur.stored_results():
                            _.fetchall()
                        write_lat.append((time.perf_counter() - t0) * 1000.0)
                    else:
                        _, sql = rng.choice(read_queries)
                        w_cur.execute(sql)
                        w_cur.fetchall()
                        read_lat.append((time.perf_counter() - t0) * 1000.0)
                except MySQLError as exc:
                    errors += 1
                    w_conn.rollback()
                    print(f"  [Worker {worker_id}] SQL error: {exc}", file=sys.stderr)
        finally:
            w_cur.close()
            w_conn.close()
        return write_lat, read_lat, errors

    print(f"\n[OLTP] Starting concurrent workload: {threads} threads, {total_ops} total ops (~{int(write_ratio*100)}% writes / {int((1-write_ratio)*100)}% reads)...")
    t0 = time.perf_counter()
    base_ops, rem = divmod(total_ops, threads)
    all_writes, all_reads, total_errors = [], [], 0

    with ThreadPoolExecutor(max_workers=threads) as ex:
        futs = [ex.submit(worker, i, base_ops + (1 if i < rem else 0)) for i in range(threads)]
        for f in as_completed(futs):
            wl, rl, err = f.result()
            all_writes.extend(wl)
            all_reads.extend(rl)
            total_errors += err

    wall = time.perf_counter() - t0
    completed = len(all_writes) + len(all_reads)

    def pct(arr, p):
        if not arr:
            return 0.0
        s = sorted(arr)
        return s[min(len(s) - 1, int(len(s) * p))]

    print("=== OLTP WORKLOAD SUMMARY ===")
    print(f"Completed ops : {completed}/{total_ops} (errors: {total_errors}) in {wall:.2f}s ({completed / max(wall, 0.01):.1f} ops/sec)")
    if all_writes:
        print(f"Write latency : n={len(all_writes)} | median={statistics.median(all_writes):.1f} ms | p95={pct(all_writes, 0.95):.1f} ms")
    if all_reads:
        print(f"Read latency  : n={len(all_reads)}  | median={statistics.median(all_reads):.1f} ms | p95={pct(all_reads, 0.95):.1f} ms")


def parse_args():
    p = argparse.ArgumentParser(description="COMP3030 Group Poro — 100k+ Row Benchmark Seeder & OLTP Simulator")
    p.add_argument("--rows", type=int, default=100000, help="Target minimum synthetic rows to insert (default: 100000)")
    p.add_argument("--batch-size", type=int, default=250, help="Series per commit batch (default: 250)")
    p.add_argument("--seed", type=int, default=42, help="Random seed for reproducibility (default: 42)")
    p.add_argument("--oltp", action="store_true", help="Run concurrent OLTP workload simulation after seeding")
    p.add_argument("--oltp-only", action="store_true", help="Run OLTP simulation without inserting new seed rows")
    p.add_argument("--oltp-threads", type=int, default=4, help="Number of concurrent OLTP worker threads (default: 4)")
    p.add_argument("--oltp-ops", type=int, default=40, help="Total OLTP operations across all threads (default: 40)")
    p.add_argument("--cleanup", action="store_true", help="Remove all synthetic benchmark rows and exit")
    p.add_argument("--host", default=os.getenv("DB_HOST", "127.0.0.1"))
    p.add_argument("--port", type=int, default=int(os.getenv("DB_PORT", "3306")))
    p.add_argument("--user", default=os.getenv("DB_USER", "root"))
    p.add_argument("--password", default=os.getenv("DB_PASSWORD", None))
    p.add_argument("--database", default=os.getenv("DB_NAME", "poro_worlds"))
    return p.parse_args()


def main():
    args = parse_args()
    password = args.password
    if password is None:
        password = getpass.getpass(f"MySQL password for {args.user}@{args.host}: ")

    cfg = {
        "host": args.host,
        "port": args.port,
        "user": args.user,
        "password": password,
        "database": args.database,
    }

    conn = get_connection(cfg)
    try:
        if args.cleanup:
            cleanup_benchmark_data(conn)
            return

        if not args.oltp_only:
            # Clean any prior benchmark run first so row counts are exact and repeatable
            cleanup_benchmark_data(conn)
            seed_benchmark_dataset(conn, target_rows=args.rows, seed=args.seed, batch_size=args.batch_size)
    finally:
        conn.close()

    if args.oltp or args.oltp_only:
        run_oltp_simulation(cfg, threads=args.oltp_threads, total_ops=args.oltp_ops, seed=args.seed)


if __name__ == "__main__":
    main()