-- =============================================================================
-- COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
-- Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
-- Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
-- File: database/05_analytics_queries.sql
-- Target DBMS: MySQL 8.0+ (InnoDB)
-- Description:
--   Part 1 (Task 9): Cross-Year / Cross-Patch Meta-Analysis Queries using CTEs,
--     Window Functions (RANK, DENSE_RANK, LAG, SUM OVER), and Section 3 Views.
--   Part 2 (Task 21): Reproducible EXPLAIN / EXPLAIN ANALYZE Benchmarks,
--     Partition-Pruning Verification, Query-Tuning Rewrites, and Measured Summary.
-- =============================================================================

USE poro_worlds;
SET NAMES utf8mb4;

-- =============================================================================
-- PART 1: ANALYTICAL QUERIES (TASK 9)
-- =============================================================================

-- =============================================================================
-- Q1: Champion Pick/Ban Presence & Meta Tier Ranking per Worlds Edition
-- Uses CTEs + RANK() OVER (PARTITION BY tournament_year ORDER BY presence_pct DESC)
-- =============================================================================
WITH tournament_totals AS (
    SELECT
        t.tournament_id,
        t.year AS tournament_year,
        t.patch_version,
        t.draft_mode,
        COUNT(DISTINCT g.game_id) AS total_games
    FROM Tournament t
    JOIN Tournament_Stage ts ON ts.tournament_id = t.tournament_id
    JOIN Match_Series ms     ON ms.stage_id      = ts.stage_id
    JOIN Game g              ON g.series_id      = ms.series_id
    WHERE g.status = 'COMPLETED'
    GROUP BY t.tournament_id, t.year, t.patch_version, t.draft_mode
),
pick_stats AS (
    SELECT
        ts.tournament_id,
        pgs.champion_id,
        COUNT(*) AS picks,
        SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END) AS wins
    FROM Player_Game_Stats pgs
    JOIN Game g              ON g.game_id    = pgs.game_id
    JOIN Match_Series ms     ON ms.series_id = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id  = ms.stage_id
    WHERE g.status = 'COMPLETED'
    GROUP BY ts.tournament_id, pgs.champion_id
),
ban_stats AS (
    SELECT
        ts.tournament_id,
        gb.champion_id,
        COUNT(*) AS bans
    FROM Game_Ban gb
    JOIN Game g              ON g.game_id    = gb.game_id
    JOIN Match_Series ms     ON ms.series_id = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id  = ms.stage_id
    WHERE g.status = 'COMPLETED'
    GROUP BY ts.tournament_id, gb.champion_id
),
combined AS (
    SELECT
        tt.tournament_year,
        tt.patch_version,
        tt.draft_mode,
        c.champion_name,
        c.primary_class,
        COALESCE(ps.picks, 0) AS picks,
        COALESCE(bs.bans, 0)  AS bans,
        COALESCE(ps.wins, 0)  AS wins,
        tt.total_games,
        ROUND(100.0 * COALESCE(ps.picks, 0) / tt.total_games, 2) AS pick_rate_pct,
        ROUND(100.0 * COALESCE(bs.bans, 0)  / tt.total_games, 2) AS ban_rate_pct,
        ROUND(100.0 * (COALESCE(ps.picks, 0) + COALESCE(bs.bans, 0)) / tt.total_games, 2) AS presence_pct,
        ROUND(100.0 * COALESCE(ps.wins, 0) / NULLIF(COALESCE(ps.picks, 0), 0), 2) AS win_rate_pct
    FROM tournament_totals tt
    CROSS JOIN Champion c
    LEFT JOIN pick_stats ps ON ps.tournament_id = tt.tournament_id AND ps.champion_id = c.champion_id
    LEFT JOIN ban_stats bs  ON bs.tournament_id = tt.tournament_id AND bs.champion_id = c.champion_id
    WHERE COALESCE(ps.picks, 0) + COALESCE(bs.bans, 0) > 0
)
SELECT
    tournament_year,
    patch_version,
    draft_mode,
    RANK() OVER (PARTITION BY tournament_year ORDER BY presence_pct DESC, picks DESC) AS meta_rank,
    champion_name,
    primary_class,
    picks,
    bans,
    pick_rate_pct,
    ban_rate_pct,
    presence_pct,
    win_rate_pct
FROM combined
ORDER BY tournament_year DESC, meta_rank ASC
LIMIT 45;

-- =============================================================================
-- Q2: Year-over-Year Champion Meta Shift (2024 STANDARD -> 2025/2026 FEARLESS)
-- Uses LAG() OVER (PARTITION BY champion_id ORDER BY tournament_year)
-- =============================================================================
WITH champ_yearly AS (
    SELECT
        t.year AS tournament_year,
        t.patch_version,
        t.draft_mode,
        c.champion_id,
        c.champion_name,
        COUNT(DISTINCT pgs.game_id) AS picks,
        SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END) AS wins,
        ROUND(100.0 * SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END)
              / NULLIF(COUNT(DISTINCT pgs.game_id), 0), 2) AS win_rate_pct,
        ROUND(100.0 * COUNT(DISTINCT pgs.game_id) / yt.total_games, 2) AS pick_rate_pct
    FROM Player_Game_Stats pgs
    JOIN Game g              ON g.game_id       = pgs.game_id
    JOIN Match_Series ms     ON ms.series_id    = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
    JOIN Tournament t        ON t.tournament_id = ts.tournament_id
    JOIN Champion c          ON c.champion_id   = pgs.champion_id
    JOIN (
        SELECT ts2.tournament_id, COUNT(DISTINCT g2.game_id) AS total_games
        FROM Game g2
        JOIN Match_Series ms2     ON ms2.series_id = g2.series_id
        JOIN Tournament_Stage ts2 ON ts2.stage_id  = ms2.stage_id
        WHERE g2.status = 'COMPLETED'
        GROUP BY ts2.tournament_id
    ) yt ON yt.tournament_id = t.tournament_id
    WHERE g.status = 'COMPLETED'
    GROUP BY t.year, t.patch_version, t.draft_mode, c.champion_id, c.champion_name, yt.total_games
),
champ_shifts AS (
    SELECT
        champion_name,
        tournament_year,
        patch_version,
        draft_mode,
        picks,
        pick_rate_pct,
        LAG(pick_rate_pct) OVER (PARTITION BY champion_id ORDER BY tournament_year) AS prev_year_pick_rate_pct,
        ROUND(pick_rate_pct - LAG(pick_rate_pct) OVER (PARTITION BY champion_id ORDER BY tournament_year), 2) AS yoy_pick_rate_delta,
        win_rate_pct,
        ROUND(win_rate_pct - LAG(win_rate_pct) OVER (PARTITION BY champion_id ORDER BY tournament_year), 2) AS yoy_win_rate_delta
    FROM champ_yearly
)
SELECT *
FROM champ_shifts
WHERE picks >= 5
  AND yoy_pick_rate_delta IS NOT NULL
ORDER BY ABS(yoy_pick_rate_delta) DESC, tournament_year DESC
LIMIT 30;

-- =============================================================================
-- Q3: Standard Draft (2024) vs. Fearless Draft (2025-2026) Champion Pool Diversity
-- Measures total unique champions picked, average unique champions per Bo3/Bo5
-- series, and intra-series repeat picks (verifying 0 repeats under FEARLESS).
-- =============================================================================
WITH series_diversity AS (
    SELECT
        t.year AS tournament_year,
        t.draft_mode,
        ms.series_id,
        ms.best_of,
        COUNT(DISTINCT g.game_id)            AS games_in_series,
        COUNT(pgs.champion_id)               AS total_pick_slots,
        COUNT(DISTINCT pgs.champion_id)      AS unique_champs_in_series,
        COUNT(pgs.champion_id) - COUNT(DISTINCT pgs.champion_id) AS intra_series_repeats
    FROM Tournament t
    JOIN Tournament_Stage ts ON ts.tournament_id = t.tournament_id
    JOIN Match_Series ms     ON ms.stage_id      = ts.stage_id
    JOIN Game g              ON g.series_id      = ms.series_id
    JOIN Player_Game_Stats pgs ON pgs.game_id    = g.game_id
    WHERE g.status = 'COMPLETED'
    GROUP BY t.year, t.draft_mode, ms.series_id, ms.best_of
)
SELECT
    sd.tournament_year,
    sd.draft_mode,
    COUNT(*)                                                                   AS series_count,
    SUM(sd.games_in_series)                                                    AS completed_games,
    (
        SELECT COUNT(DISTINCT pgs2.champion_id)
        FROM Player_Game_Stats pgs2
        JOIN Game g2              ON g2.game_id       = pgs2.game_id
        JOIN Match_Series ms2     ON ms2.series_id    = g2.series_id
        JOIN Tournament_Stage ts2 ON ts2.stage_id     = ms2.stage_id
        JOIN Tournament t2        ON t2.tournament_id = ts2.tournament_id
        WHERE g2.status = 'COMPLETED' AND t2.year = sd.tournament_year
    )                                                                          AS unique_champs_tournament,
    ROUND(AVG(CASE WHEN sd.best_of >= 3 THEN sd.unique_champs_in_series END), 2) AS avg_unique_champs_bo3_bo5,
    SUM(sd.intra_series_repeats)                                               AS total_intra_series_repeats,
    ROUND(100.0 * SUM(sd.intra_series_repeats) / NULLIF(SUM(sd.total_pick_slots), 0), 2) AS repeat_pick_rate_pct
FROM series_diversity sd
GROUP BY sd.tournament_year, sd.draft_mode
ORDER BY sd.tournament_year;

-- =============================================================================
-- Q4: Top 3 Players per Role & Tournament Edition (Min. 3 Completed Games)
-- Uses DENSE_RANK() OVER (PARTITION BY tournament_year, position ORDER BY kda_ratio DESC)
-- =============================================================================
WITH player_perf AS (
    SELECT
        t.year AS tournament_year,
        pgs.position,
        p.player_id,
        p.ign,
        tm.team_tag,
        COUNT(*) AS games_played,
        SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END) AS wins,
        ROUND(100.0 * SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END) / COUNT(*), 2) AS win_rate_pct,
        ROUND((SUM(pgs.kills) + SUM(pgs.assists)) / GREATEST(SUM(pgs.deaths), 1), 2) AS kda_ratio,
        ROUND(AVG(pgs.damage_to_champions / NULLIF(g.duration_sec / 60.0, 0)), 1) AS avg_dpm,
        ROUND(AVG((pgs.minion_kills + pgs.monster_kills) / NULLIF(g.duration_sec / 60.0, 0)), 2) AS avg_cspm
    FROM Player_Game_Stats pgs
    JOIN Game g              ON g.game_id       = pgs.game_id
    JOIN Match_Series ms     ON ms.series_id    = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
    JOIN Tournament t        ON t.tournament_id = ts.tournament_id
    JOIN Player p            ON p.player_id     = pgs.player_id
    JOIN Team tm             ON tm.team_id      = pgs.team_id
    WHERE g.status = 'COMPLETED'
    GROUP BY t.year, pgs.position, p.player_id, p.ign, tm.team_tag
    HAVING COUNT(*) >= 3
),
ranked_players AS (
    SELECT
        *,
        DENSE_RANK() OVER (PARTITION BY tournament_year, position ORDER BY kda_ratio DESC, avg_dpm DESC) AS role_rank
    FROM player_perf
)
SELECT
    tournament_year,
    position,
    role_rank,
    ign,
    team_tag,
    games_played,
    wins,
    win_rate_pct,
    kda_ratio,
    avg_dpm,
    avg_cspm
FROM ranked_players
WHERE role_rank <= 3
ORDER BY tournament_year DESC, FIELD(position, 'TOP', 'JNG', 'MID', 'BOT', 'SUP'), role_rank ASC;

-- =============================================================================
-- Q5: Strongest Head-to-Head Lane Counter Picks (via v_lane_matchups)
-- Ranks lane matchups with >= 3 games by win rate and average gold differential.
-- =============================================================================
SELECT
    tournament_year,
    position,
    champ_name,
    opponent_champ_name,
    games_played,
    wins,
    losses,
    win_rate_pct,
    avg_gold_diff,
    avg_cs_diff,
    avg_damage_diff,
    RANK() OVER (PARTITION BY tournament_year, position ORDER BY win_rate_pct DESC, avg_gold_diff DESC) AS matchup_rank
FROM v_lane_matchups
WHERE games_played >= 3
ORDER BY tournament_year DESC, FIELD(position, 'TOP', 'JNG', 'MID', 'BOT', 'SUP'), matchup_rank ASC
LIMIT 30;

-- =============================================================================
-- Q6: Top Teammate Champion Synergies & Blue-vs-Red Side Win Rates by Stage
-- Demonstrates view consumption (v_champion_synergy) & stage side-selection bias.
-- =============================================================================
-- 6A. Top Champion Duos (min. 3 games together)
SELECT
    tournament_year,
    champ1_name,
    champ2_name,
    games_together,
    wins_together,
    losses_together,
    win_rate_pct,
    combined_kda_ratio
FROM v_champion_synergy
WHERE games_together >= 3
ORDER BY tournament_year DESC, win_rate_pct DESC, games_together DESC
LIMIT 20;

-- 6B. Blue Side vs. Red Side Win Rate by Tournament & Stage
SELECT
    t.year AS tournament_year,
    ts.stage_name,
    COUNT(*) AS completed_games,
    SUM(CASE WHEN g.winner_id = g.blue_team_id THEN 1 ELSE 0 END) AS blue_wins,
    SUM(CASE WHEN g.winner_id = g.red_team_id  THEN 1 ELSE 0 END) AS red_wins,
    ROUND(100.0 * SUM(CASE WHEN g.winner_id = g.blue_team_id THEN 1 ELSE 0 END) / COUNT(*), 2) AS blue_win_rate_pct,
    ROUND(100.0 * SUM(CASE WHEN g.winner_id = g.red_team_id  THEN 1 ELSE 0 END) / COUNT(*), 2) AS red_win_rate_pct,
    ROUND(AVG(g.duration_sec) / 60.0, 2) AS avg_duration_min
FROM Game g
JOIN Match_Series ms     ON ms.series_id    = g.series_id
JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
JOIN Tournament t        ON t.tournament_id = ts.tournament_id
WHERE g.status = 'COMPLETED'
GROUP BY t.year, ts.stage_name
ORDER BY t.year DESC, FIELD(ts.stage_name, 'Play-In', 'Swiss', 'Knockout');


-- =============================================================================
-- PART 2: TASK 21 REPRODUCIBLE PERFORMANCE BENCHMARKS & QUERY TUNING
-- =============================================================================
-- Reproduce on the 100k+ row benchmark dataset seeded via:
--   python3 database/06_benchmark_seed.py --rows 100000
--   python3 database/tests/run_explain_benchmarks.py
-- =============================================================================

-- -----------------------------------------------------------------------------
-- B1: Champion Position Stats (v_champion_pos_stats)
-- -----------------------------------------------------------------------------
EXPLAIN
SELECT champion_name, position, games_picked, win_rate_pct, kda_ratio, avg_gold_per_min
FROM v_champion_pos_stats
WHERE tournament_year = 2026 AND position = 'MID'
ORDER BY games_picked DESC, win_rate_pct DESC
LIMIT 15;

EXPLAIN ANALYZE
SELECT champion_name, position, games_picked, win_rate_pct, kda_ratio, avg_gold_per_min
FROM v_champion_pos_stats
WHERE tournament_year = 2026 AND position = 'MID'
ORDER BY games_picked DESC, win_rate_pct DESC
LIMIT 15;

-- -----------------------------------------------------------------------------
-- B2: Teammate Champion Synergy (v_champion_synergy) & Tuned Pre-Filtered CTE
-- -----------------------------------------------------------------------------
-- B2-Original (via v_champion_synergy: self-joins Player_Game_Stats across all years)
EXPLAIN ANALYZE
SELECT champ1_name, champ2_name, games_together, win_rate_pct, combined_kda_ratio
FROM v_champion_synergy
WHERE tournament_year = 2025 AND games_together >= 5
ORDER BY win_rate_pct DESC, games_together DESC
LIMIT 15;

-- B2-Tuned: Filter Tournament -> Stage -> Series -> Completed Games for 2025 FIRST
-- in a CTE before performing the intra-team Player_Game_Stats self-join.
EXPLAIN ANALYZE
WITH target_games AS (
    SELECT g.game_id, g.winner_id
    FROM Tournament t
    JOIN Tournament_Stage ts ON ts.tournament_id = t.tournament_id
    JOIN Match_Series ms     ON ms.stage_id      = ts.stage_id
    JOIN Game g              ON g.series_id      = ms.series_id
    WHERE t.year = 2025 AND g.status = 'COMPLETED'
),
scoped_picks AS (
    SELECT pgs.game_id, pgs.team_id, pgs.champion_id, pgs.kills, pgs.deaths, pgs.assists,
           (pgs.team_id = tg.winner_id) AS is_win
    FROM target_games tg
    JOIN Player_Game_Stats pgs ON pgs.game_id = tg.game_id
)
SELECT
    c1.champion_name AS champ1_name,
    c2.champion_name AS champ2_name,
    COUNT(*) AS games_together,
    ROUND(100.0 * SUM(p1.is_win) / COUNT(*), 2) AS win_rate_pct,
    ROUND((SUM(p1.kills + p2.kills) + SUM(p1.assists + p2.assists))
          / GREATEST(SUM(p1.deaths + p2.deaths), 1), 2) AS combined_kda_ratio
FROM scoped_picks p1
JOIN scoped_picks p2
  ON p2.game_id     = p1.game_id
 AND p2.team_id     = p1.team_id
 AND p2.champion_id > p1.champion_id
JOIN Champion c1 ON c1.champion_id = p1.champion_id
JOIN Champion c2 ON c2.champion_id = p2.champion_id
GROUP BY p1.champion_id, c1.champion_name, p2.champion_id, c2.champion_name
HAVING COUNT(*) >= 5
ORDER BY win_rate_pct DESC, games_together DESC
LIMIT 15;

-- -----------------------------------------------------------------------------
-- B3: Head-to-Head Lane Matchups (v_lane_matchups)
-- -----------------------------------------------------------------------------
EXPLAIN ANALYZE
SELECT champ_name, opponent_champ_name, games_played, win_rate_pct, avg_gold_diff, avg_cs_diff
FROM v_lane_matchups
WHERE tournament_year = 2026 AND position = 'TOP' AND games_played >= 3
ORDER BY win_rate_pct DESC, avg_gold_diff DESC
LIMIT 15;

-- -----------------------------------------------------------------------------
-- B4: Cross-Year Meta Evolution (Window RANK() & LAG() OVER)
-- -----------------------------------------------------------------------------
EXPLAIN ANALYZE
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
LIMIT 20;

-- -----------------------------------------------------------------------------
-- B5: Date-Filtered Audit_Log — Partition Pruning & Composite Index Proof
-- -----------------------------------------------------------------------------
-- B5-BEFORE (Non-sargable YEAR(changed_at) prevents partition pruning & index range scan)
EXPLAIN
SELECT log_id, changed_at, table_name, record_id, action_type, changed_by
FROM Audit_Log
WHERE table_name = 'Match_Series'
  AND YEAR(changed_at) = 2026
ORDER BY changed_at DESC
LIMIT 50;

EXPLAIN ANALYZE
SELECT log_id, changed_at, table_name, record_id, action_type, changed_by
FROM Audit_Log
WHERE table_name = 'Match_Series'
  AND YEAR(changed_at) = 2026
ORDER BY changed_at DESC
LIMIT 50;

-- B5-AFTER (Sargable range predicate prunes to p2026 and uses idx_audit_table_time)
EXPLAIN
SELECT log_id, changed_at, table_name, record_id, action_type, changed_by
FROM Audit_Log
WHERE table_name = 'Match_Series'
  AND changed_at >= '2026-01-01 00:00:00'
  AND changed_at <  '2027-01-01 00:00:00'
ORDER BY changed_at DESC
LIMIT 50;

EXPLAIN ANALYZE
SELECT log_id, changed_at, table_name, record_id, action_type, changed_by
FROM Audit_Log
WHERE table_name = 'Match_Series'
  AND changed_at >= '2026-01-01 00:00:00'
  AND changed_at <  '2027-01-01 00:00:00'
ORDER BY changed_at DESC
LIMIT 50;

-- -----------------------------------------------------------------------------
-- Q3-Tuned: Eliminate Correlated Subquery in Draft Diversity Query
-- Replaces per-group correlated subquery with a single-pass CTE join.
-- -----------------------------------------------------------------------------
EXPLAIN ANALYZE
WITH completed_picks AS (
    SELECT
        t.year AS tournament_year,
        t.draft_mode,
        ms.series_id,
        ms.best_of,
        g.game_id,
        pgs.champion_id
    FROM Tournament t
    JOIN Tournament_Stage ts   ON ts.tournament_id = t.tournament_id
    JOIN Match_Series ms       ON ms.stage_id      = ts.stage_id
    JOIN Game g                ON g.series_id      = ms.series_id
    JOIN Player_Game_Stats pgs ON pgs.game_id      = g.game_id
    WHERE g.status = 'COMPLETED'
),
series_diversity AS (
    SELECT
        tournament_year,
        draft_mode,
        series_id,
        best_of,
        COUNT(DISTINCT game_id)                    AS games_in_series,
        COUNT(champion_id)                         AS total_pick_slots,
        COUNT(DISTINCT champion_id)                AS unique_champs_in_series,
        COUNT(champion_id) - COUNT(DISTINCT champion_id) AS intra_series_repeats
    FROM completed_picks
    GROUP BY tournament_year, draft_mode, series_id, best_of
),
tournament_unique AS (
    SELECT tournament_year, COUNT(DISTINCT champion_id) AS unique_champs_tournament
    FROM completed_picks
    GROUP BY tournament_year
)
SELECT
    sd.tournament_year,
    sd.draft_mode,
    COUNT(*)                                                                     AS series_count,
    SUM(sd.games_in_series)                                                      AS completed_games,
    tu.unique_champs_tournament,
    ROUND(AVG(CASE WHEN sd.best_of >= 3 THEN sd.unique_champs_in_series END), 2) AS avg_unique_champs_bo3_bo5,
    SUM(sd.intra_series_repeats)                                                 AS total_intra_series_repeats,
    ROUND(100.0 * SUM(sd.intra_series_repeats) / NULLIF(SUM(sd.total_pick_slots), 0), 2) AS repeat_pick_rate_pct
FROM series_diversity sd
JOIN tournament_unique tu ON tu.tournament_year = sd.tournament_year
GROUP BY sd.tournament_year, sd.draft_mode, tu.unique_champs_tournament
ORDER BY sd.tournament_year;

/* =============================================================================
 * MEASURED BENCHMARK SUMMARY (Local MySQL 8.0, 107,501+ benchmark rows)
 * Dataset: Match_Series=1,442 | Game=2,898 | Game_Ban=28,979 |
 *          Player_Game_Stats=28,980 | Audit_Log=45,202 (p2024..p_future)
 *
 * Task 20 Concurrent OLTP Workload (4 threads, 40 ops, ~30% write / 70% read):
 *   Completed: 40/40 (0 errors) in 0.89s (44.9 ops/sec)
 *   Writes   : n=17 | median=21.2 ms | p95=29.4 ms
 *   Reads    : n=23 | median=75.2 ms | p95=459.7 ms
 *
 * Task 21 Before vs. After EXPLAIN ANALYZE (run_explain_benchmarks.py):
 *   Query | Description                            | BEFORE    | AFTER     | Speedup
 *   ------+----------------------------------------+-----------+-----------+--------
 *   B1    | v_champion_pos_stats (2026, MID)       |  74.23 ms |  64.24 ms |  1.16x
 *   B2    | v_champion_synergy (2025, >=5 games)   | 403.09 ms | 402.22 ms |  1.00x
 *   B3    | v_lane_matchups (2026, TOP)            |  83.16 ms |  90.74 ms |  0.92x
 *   B4    | Cross-year window RANK() + LAG()       | 240.30 ms | 250.90 ms |  0.96x
 *   B5    | Audit_Log 2026 (Pruning + Composite)   |  48.80 ms |   1.69 ms | 28.86x
 *
 * Key InnoDB Finding:
 *   - 4 of 7 composite indexes (idx_pgs_champ_pos, idx_pgs_team_game,
 *     idx_ban_champ_game, idx_series_stage_status) could not be dropped during
 *     the BEFORE pass (MySQL Error 1553) because InnoDB reused them to satisfy
 *     foreign key constraints, eliminating 4 redundant single-column FK indexes.
 *   - B5 proved both range partition pruning (4 partitions -> p2026 only) and
 *     composite index lookup (idx_audit_table_time), cutting scanned rows from
 *     44,973 to 3,331 and execution time from 48.80 ms to 1.69 ms (28.86x).
 * ============================================================================= */