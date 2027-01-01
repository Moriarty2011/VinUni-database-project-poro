#!/usr/bin/env python3
"""
COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
File: database/tests/run_explain_benchmarks.py
Activity 4, Task 21: Automated Before/After EXPLAIN & EXPLAIN ANALYZE Benchmarker

Usage:
  # Run against the 100k+ row benchmark database (seeded by 06_benchmark_seed.py):
  python3 database/tests/run_explain_benchmarks.py

  # Writes full measured BEFORE vs. AFTER plans & speedup table to:
  #   docs/performance_benchmarks.md
"""

import argparse
import getpass
import os
import re
import statistics
import sys
import time
from pathlib import Path

try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass

try:
    import mysql.connector
    from mysql.connector import Error as MySQLError
except ImportError:
    print("ERROR: mysql-connector-python is required.", file=sys.stderr)
    sys.exit(1)

# The 7 custom composite B-Tree indexes defined in 01_schema_ddl.sql
COMPOSITE_INDEXES = [
    ("Player_Game_Stats", "idx_pgs_champ_pos",      "(champion_id, position)"),
    ("Player_Game_Stats", "idx_pgs_team_game",      "(team_id, game_id)"),
    ("Game_Ban",          "idx_ban_champ_game",     "(champion_id, game_id)"),
    ("Game",              "idx_game_status_played", "(status, played_at)"),
    ("Game",              "idx_game_series_status", "(series_id, status, winner_id)"),
    ("Match_Series",      "idx_series_stage_status","(stage_id, status, scheduled_date)"),
    ("Audit_Log",         "idx_audit_table_time",   "(table_name, changed_at)"),
]

# 5 heavy analytical queries covering all views, window trends, and Audit_Log partition pruning
BENCHMARK_QUERIES = [
    {
        "id": "Q1",
        "name": "Champion Position Stats (v_champion_pos_stats)",
        "target_index": "idx_pgs_champ_pos, idx_game_status_played",
        "before_sql": """
            SELECT champion_name, position, games_picked, win_rate_pct, kda_ratio, avg_gold_per_min
            FROM v_champion_pos_stats
            WHERE tournament_year = 2026 AND position = 'MID'
            ORDER BY games_picked DESC, win_rate_pct DESC
            LIMIT 15
        """,
        "after_sql": """
            SELECT champion_name, position, games_picked, win_rate_pct, kda_ratio, avg_gold_per_min
            FROM v_champion_pos_stats
            WHERE tournament_year = 2026 AND position = 'MID'
            ORDER BY games_picked DESC, win_rate_pct DESC
            LIMIT 15
        """,
    },
    {
        "id": "Q2",
        "name": "Teammate Champion Synergy (v_champion_synergy)",
        "target_index": "idx_pgs_team_game, uq_pgs_game_team_pos",
        "before_sql": """
            SELECT champ1_name, champ2_name, games_together, win_rate_pct, combined_kda_ratio
            FROM v_champion_synergy
            WHERE tournament_year = 2025 AND games_together >= 5
            ORDER BY win_rate_pct DESC, games_together DESC
            LIMIT 15
        """,
        "after_sql": """
            SELECT champ1_name, champ2_name, games_together, win_rate_pct, combined_kda_ratio
            FROM v_champion_synergy
            WHERE tournament_year = 2025 AND games_together >= 5
            ORDER BY win_rate_pct DESC, games_together DESC
            LIMIT 15
        """,
    },
    {
        "id": "Q3",
        "name": "Head-to-Head Lane Matchups (v_lane_matchups)",
        "target_index": "idx_pgs_champ_pos, uq_pgs_game_team_pos",
        "before_sql": """
            SELECT champ_name, opponent_champ_name, games_played, win_rate_pct, avg_gold_diff, avg_cs_diff
            FROM v_lane_matchups
            WHERE tournament_year = 2026 AND position = 'TOP' AND games_played >= 3
            ORDER BY win_rate_pct DESC, avg_gold_diff DESC
            LIMIT 15
        """,
        "after_sql": """
            SELECT champ_name, opponent_champ_name, games_played, win_rate_pct, avg_gold_diff, avg_cs_diff
            FROM v_lane_matchups
            WHERE tournament_year = 2026 AND position = 'TOP' AND games_played >= 3
            ORDER BY win_rate_pct DESC, avg_gold_diff DESC
            LIMIT 15
        """,
    },
    {
        "id": "Q4",
        "name": "Cross-Year Meta Evolution (Window RANK() & LAG() OVER)",
        "target_index": "idx_pgs_champ_pos, idx_ban_champ_game, idx_game_status_played",
        "before_sql": """
            WITH yearly_picks AS (
                SELECT t.year AS yr, c.champion_id, c.champion_name,
                       COUNT(*) AS picks,
                       ROUND(100.0 * SUM(pgs.team_id = g.winner_id) / COUNT(*), 2) AS wr_pct
                FROM Player_Game_Stats pgs
                JOIN Game g              ON g.game_id       = pgs.game_id
                JOIN Match_Series ms     ON ms.series_id    = g.series_id
                JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
                JOIN Tournament t        ON t.tournament_id = ts.tournament_id
                JOIN Champion c          ON c.champion_id   = pgs.champion_id
                WHERE g.status = 'COMPLETED'
                GROUP BY t.year, c.champion_id, c.champion_name
            )
            SELECT yr, champion_name, picks, wr_pct,
                   RANK() OVER (PARTITION BY yr ORDER BY picks DESC) AS pick_rank,
                   wr_pct - LAG(wr_pct) OVER (PARTITION BY champion_id ORDER BY yr) AS wr_delta_yoy
            FROM yearly_picks
            ORDER BY yr DESC, pick_rank ASC
            LIMIT 20
        """,
        "after_sql": """
            WITH yearly_picks AS (
                SELECT t.year AS yr, c.champion_id, c.champion_name,
                       COUNT(*) AS picks,
                       ROUND(100.0 * SUM(pgs.team_id = g.winner_id) / COUNT(*), 2) AS wr_pct
                FROM Player_Game_Stats pgs
                JOIN Game g              ON g.game_id       = pgs.game_id
                JOIN Match_Series ms     ON ms.series_id    = g.series_id
                JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
                JOIN Tournament t        ON t.tournament_id = ts.tournament_id
                JOIN Champion c          ON c.champion_id   = pgs.champion_id
                WHERE g.status = 'COMPLETED'
                GROUP BY t.year, c.champion_id, c.champion_name
            )
            SELECT yr, champion_name, picks, wr_pct,
                   RANK() OVER (PARTITION BY yr ORDER BY picks DESC) AS pick_rank,
                   wr_pct - LAG(wr_pct) OVER (PARTITION BY champion_id ORDER BY yr) AS wr_delta_yoy
            FROM yearly_picks
            ORDER BY yr DESC, pick_rank ASC
            LIMIT 20
        """,
    },
    {
        "id": "Q5",
        "name": "Date-Filtered Audit_Log (Partition Pruning + Composite Index)",
        "target_index": "p2026 partition pruning + idx_audit_table_time",
        # BEFORE: non-sargable YEAR(changed_at) prevents partition pruning & composite index range scan
        "before_sql": """
            SELECT log_id, changed_at, table_name, record_id, action_type, changed_by
            FROM Audit_Log
            WHERE table_name = 'Match_Series'
              AND YEAR(changed_at) = 2026
            ORDER BY changed_at DESC
            LIMIT 50
        """,
        # AFTER: sargable range predicate activates p2026 partition pruning + idx_audit_table_time
        "after_sql": """
            SELECT log_id, changed_at, table_name, record_id, action_type, changed_by
            FROM Audit_Log
            WHERE table_name = 'Match_Series'
              AND changed_at >= '2026-01-01 00:00:00'
              AND changed_at <  '2027-01-01 00:00:00'
            ORDER BY changed_at DESC
            LIMIT 50
        """,
    },
]


def get_connection(cfg):
    return mysql.connector.connect(
        host=cfg["host"],
        port=cfg["port"],
        user=cfg["user"],
        password=cfg["password"],
        database=cfg["database"],
        autocommit=True,
        charset="utf8mb4",
        ssl_disabled=True,
    )


def index_exists(cur, table, idx_name):
    cur.execute(
        """
        SELECT COUNT(*) FROM information_schema.STATISTICS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = %s AND INDEX_NAME = %s
        """,
        (table, idx_name),
    )
    return cur.fetchone()[0] > 0


def drop_composite_indexes(cur):
    dropped = []
    for table, idx_name, cols in COMPOSITE_INDEXES:
        if index_exists(cur, table, idx_name):
            try:
                cur.execute(f"ALTER TABLE `{table}` DROP INDEX `{idx_name}`")
                dropped.append((table, idx_name, cols))
            except MySQLError as exc:
                print(f"  [WARN] Could not drop {table}.{idx_name} (kept): {exc}")
    analyze_tables(cur)
    return dropped


def restore_composite_indexes(cur):
    for table, idx_name, cols in COMPOSITE_INDEXES:
        if not index_exists(cur, table, idx_name):
            cur.execute(f"CREATE INDEX `{idx_name}` ON `{table}` {cols}")
    analyze_tables(cur)


def analyze_tables(cur):
    for tbl in ("Match_Series", "Game", "Game_Ban", "Player_Game_Stats", "Audit_Log"):
        cur.execute(f"ANALYZE TABLE `{tbl}`")
        cur.fetchall()


def parse_explain_analyze_ms(plan_text):
    """Extract top-level actual time upper bound (ms) from EXPLAIN ANALYZE output."""
    m = re.search(r"actual time=[\d.]+\.\.([\d.]+)", plan_text)
    return float(m.group(1)) if m else None


def measure_query(cur, sql, repeats=3):
    # 1. Tabular EXPLAIN (for access types, keys, rows, partitions)
    cur.execute("EXPLAIN " + sql.strip())
    cols = [d[0] for d in cur.description]
    explain_rows = [dict(zip(cols, r)) for r in cur.fetchall()]

    # 2. EXPLAIN ANALYZE (actual execution plan + timing)
    cur.execute("EXPLAIN ANALYZE " + sql.strip())
    analyze_plan = "\n".join(str(r[0]) for r in cur.fetchall())

    # 3. Wall-clock median over `repeats` executions
    timings = []
    for _ in range(repeats):
        t0 = time.perf_counter()
        cur.execute(sql.strip())
        cur.fetchall()
        timings.append((time.perf_counter() - t0) * 1000.0)

    median_ms = statistics.median(timings)
    ea_ms = parse_explain_analyze_ms(analyze_plan)

    keys_used = sorted({str(r.get("key")) for r in explain_rows if r.get("key")})
    types_used = sorted({str(r.get("type")) for r in explain_rows if r.get("type")})
    partitions = sorted({str(r.get("partitions")) for r in explain_rows if r.get("partitions")})
    est_rows = sum(int(r.get("rows") or 0) for r in explain_rows)

    return {
        "median_ms": median_ms,
        "ea_ms": ea_ms,
        "keys": ", ".join(keys_used) if keys_used else "NONE (Full Scan)",
        "types": ", ".join(types_used),
        "partitions": ", ".join(partitions) if partitions else "—",
        "est_rows": est_rows,
        "analyze_plan": analyze_plan,
    }


def write_markdown_report(out_path, row_counts, results):
    out_path.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        "# Performance Benchmarks & Query Optimization (Activity 4, Tasks 20–21)",
        "",
        "**Project:** LoL Worlds Esports Operations & Analytics System (2024–2026) — Group Poro  ",
        "**DBMS:** MySQL 8.0+ (InnoDB, `utf8mb4`, composite B-Tree indexes + `Audit_Log` yearly RANGE partitioning)",
        "",
        "## 1. Benchmark Dataset Scale",
        "",
        "| Table | Row Count |",
        "| --- | ---: |",
    ]
    for tbl, cnt in row_counts.items():
        lines.append(f"| `{tbl}` | {cnt:,} |")

    lines += [
        "",
        "## 2. Before vs. After Indexing & Partition Pruning Summary",
        "",
        "| ID | Query | Before (ms) | After (ms) | Speedup | Est. Rows (Before -> After) | Keys / Partitions (After) |",
        "| --- | --- | ---: | ---: | ---: | ---: | --- |",
    ]

    for q, b, a in results:
        speedup = (b["median_ms"] / a["median_ms"]) if a["median_ms"] > 0 else 0.0
        kp = a["keys"]
        if a["partitions"] != "—":
            kp += f" | partitions: `{a['partitions']}`"
        lines.append(
            f"| {q['id']} | {q['name']} | {b['median_ms']:.2f} | {a['median_ms']:.2f} | "
            f"**{speedup:.2f}x** | {b['est_rows']:,} -> {a['est_rows']:,} | {kp} |"
        )

    lines += ["", "## 3. Detailed `EXPLAIN ANALYZE` Plans", ""]
    for q, b, a in results:
        lines += [
            f"### {q['id']}: {q['name']}",
            f"- **Target Optimization:** `{q['target_index']}`",
            f"- **BEFORE** (`{b['median_ms']:.2f} ms` | types: `{b['types']}` | keys: `{b['keys']}` | partitions: `{b['partitions']}`):",
            "```text",
            b["analyze_plan"],
            "```",
            f"- **AFTER** (`{a['median_ms']:.2f} ms` | types: `{a['types']}` | keys: `{a['keys']}` | partitions: `{a['partitions']}`):",
            "```text",
            a["analyze_plan"],
            "```",
            "",
        ]

    out_path.write_text("\n".join(lines), encoding="utf-8")


def main():
    p = argparse.ArgumentParser(description="Task 21: Before/After EXPLAIN ANALYZE Benchmarker")
    p.add_argument("--repeats", type=int, default=3, help="Runs per query for median latency (default: 3)")
    p.add_argument("--out", default="docs/performance_benchmarks.md", help="Output Markdown report path")
    p.add_argument("--host", default=os.getenv("DB_HOST", "localhost"))
    p.add_argument("--port", type=int, default=int(os.getenv("DB_PORT", "3306")))
    p.add_argument("--user", default=os.getenv("DB_USER", "root"))
    p.add_argument("--password", default=os.getenv("DB_PASSWORD", None))
    p.add_argument("--database", default=os.getenv("DB_NAME", "poro_worlds"))
    args = p.parse_args()

    password = args.password if args.password is not None else getpass.getpass(f"MySQL password for {args.user}@{args.host}: ")
    cfg = {"host": args.host, "port": args.port, "user": args.user, "password": password, "database": args.database}

    conn = get_connection(cfg)
    cur = conn.cursor()
    try:
        row_counts = {}
        for tbl in ("Match_Series", "Game", "Game_Ban", "Player_Game_Stats", "Audit_Log"):
            cur.execute(f"SELECT COUNT(*) FROM `{tbl}`")
            row_counts[tbl] = cur.fetchone()[0]
        print("[INFO] Current table row counts:", ", ".join(f"{k}={v:,}" for k, v in row_counts.items()))

        print("\n[STEP 1/3] Dropping 7 custom composite indexes for BEFORE baseline...")
        drop_composite_indexes(cur)

        before_map = {}
        for q in BENCHMARK_QUERIES:
            b = measure_query(cur, q["before_sql"], repeats=args.repeats)
            before_map[q["id"]] = b
            print(f"  BEFORE {q['id']}: {b['median_ms']:7.2f} ms | est_rows={b['est_rows']:7,} | partitions={b['partitions']} | keys={b['keys']}")

        print("\n[STEP 2/3] Restoring all 7 composite B-Tree indexes for AFTER benchmark...")
        restore_composite_indexes(cur)

        results = []
        for q in BENCHMARK_QUERIES:
            a = measure_query(cur, q["after_sql"], repeats=args.repeats)
            b = before_map[q["id"]]
            speedup = (b["median_ms"] / a["median_ms"]) if a["median_ms"] > 0 else 0.0
            print(f"  AFTER  {q['id']}: {a['median_ms']:7.2f} ms ({speedup:.2f}x) | est_rows={a['est_rows']:7,} | partitions={a['partitions']} | keys={a['keys']}")
            results.append((q, b, a))

        out_path = Path(args.out)
        write_markdown_report(out_path, row_counts, results)
        print(f"\n[STEP 3/3] Wrote full before/after EXPLAIN ANALYZE report to: {out_path.resolve()}")
    finally:
        # Always guarantee all 7 composite indexes are restored even if interrupted
        try:
            restore_composite_indexes(cur)
        except Exception:
            pass
        cur.close()
        conn.close()


if __name__ == "__main__":
    main()