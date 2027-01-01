# Performance Benchmarks & Query Optimization (Activity 4, Tasks 20–21)

**Project:** LoL Worlds Esports Operations & Analytics System (2024–2026) — Group Poro  
**DBMS:** MySQL 8.0+ (InnoDB, `utf8mb4`, composite B-Tree indexes + `Audit_Log` yearly RANGE partitioning)

## 1. Benchmark Dataset Scale

| Table | Row Count |
| --- | ---: |
| `Match_Series` | 1,442 |
| `Game` | 2,898 |
| `Game_Ban` | 28,979 |
| `Player_Game_Stats` | 28,980 |
| `Audit_Log` | 45,202 |

## 2. Before vs. After Indexing & Partition Pruning Summary

| ID | Query | Before (ms) | After (ms) | Speedup | Est. Rows (Before -> After) | Keys / Partitions (After) |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| Q1 | Champion Position Stats (v_champion_pos_stats) | 74.23 | 64.24 | **1.16x** | 888 -> 2,498 | PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year |
| Q2 | Teammate Champion Synergy (v_champion_synergy) | 403.09 | 402.22 | **1.00x** | 585 -> 1,598 | PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year |
| Q3 | Head-to-Head Lane Matchups (v_lane_matchups) | 83.16 | 90.74 | **0.92x** | 1,599 -> 5,204 | PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year |
| Q4 | Cross-Year Meta Evolution (Window RANK() & LAG() OVER) | 240.30 | 250.90 | **0.96x** | 13,567 -> 36,252 | PRIMARY, idx_series_stage_status, uq_game_series_number, uq_tournament_year |
| Q5 | Date-Filtered Audit_Log (Partition Pruning + Composite Index) | 48.80 | 1.69 | **28.86x** | 44,973 -> 3,331 | idx_audit_table_time | partitions: `p2026` |

## 3. Detailed `EXPLAIN ANALYZE` Plans

### Q1: Champion Position Stats (v_champion_pos_stats)
- **Target Optimization:** `idx_pgs_champ_pos, idx_game_status_played`
- **BEFORE** (`74.23 ms` | types: `ALL, const, eq_ref, ref` | keys: `PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year` | partitions: `—`):
```text
-> Limit: 15 row(s)  (cost=2.6..2.6 rows=0) (actual time=53.2..53.2 rows=15 loops=1)
    -> Sort: v_champion_pos_stats.games_picked DESC, v_champion_pos_stats.win_rate_pct DESC, limit input to 15 row(s) per chunk  (cost=2.6..2.6 rows=0) (actual time=53.2..53.2 rows=15 loops=1)
        -> Table scan on v_champion_pos_stats  (cost=2.5..2.5 rows=0) (actual time=52.9..53 rows=137 loops=1)
            -> Materialize  (cost=0..0 rows=0) (actual time=52.9..52.9 rows=137 loops=1)
                -> Table scan on <temporary>  (actual time=51.5..51.6 rows=137 loops=1)
                    -> Aggregate using temporary table  (actual time=51.5..51.5 rows=137 loops=1)
                        -> Nested loop inner join  (cost=1074 rows=710) (actual time=0.171..30.9 rows=1936 loops=1)
                            -> Nested loop inner join  (cost=826 rows=710) (actual time=0.158..25.3 rows=1936 loops=1)
                                -> Nested loop inner join  (cost=388 rows=322) (actual time=0.134..6.8 rows=968 loops=1)
                                    -> Nested loop inner join  (cost=49.5 rows=481) (actual time=0.0982..0.469 rows=481 loops=1)
                                        -> Covering index lookup on ts using uq_stage_tournament_name (tournament_id='3')  (cost=0.551 rows=3) (actual time=0.0339..0.0456 rows=3 loops=1)
                                        -> Covering index lookup on ms using idx_series_stage_status (stage_id=ts.stage_id)  (cost=5.65 rows=160) (actual time=0.0347..0.121 rows=160 loops=3)
                                    -> Filter: (g.`status` = 'COMPLETED')  (cost=0.503 rows=0.67) (actual time=0.0108..0.0127 rows=2.01 loops=481)
                                        -> Index lookup on g using uq_game_series_number (series_id=ms.series_id)  (cost=0.503 rows=2.01) (actual time=0.0102..0.0116 rows=2.01 loops=481)
                                -> Filter: (pgs.position = 'MID')  (cost=0.258 rows=2.21) (actual time=0.0142..0.0187 rows=2 loops=968)
                                    -> Index lookup on pgs using PRIMARY (game_id=g.game_id)  (cost=0.258 rows=11) (actual time=0.0124..0.0166 rows=10 loops=968)
                            -> Single-row index lookup on c using PRIMARY (champion_id=pgs.champion_id)  (cost=0.25 rows=1) (actual time=0.00246..0.00252 rows=1 loops=1936)

```
- **AFTER** (`64.24 ms` | types: `ALL, const, eq_ref, ref` | keys: `PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year` | partitions: `—`):
```text
-> Limit: 15 row(s)  (cost=2.6..2.6 rows=0) (actual time=42.8..42.8 rows=15 loops=1)
    -> Sort: v_champion_pos_stats.games_picked DESC, v_champion_pos_stats.win_rate_pct DESC, limit input to 15 row(s) per chunk  (cost=2.6..2.6 rows=0) (actual time=42.8..42.8 rows=15 loops=1)
        -> Table scan on v_champion_pos_stats  (cost=2.5..2.5 rows=0) (actual time=42.5..42.6 rows=137 loops=1)
            -> Materialize  (cost=0..0 rows=0) (actual time=42.5..42.5 rows=137 loops=1)
                -> Table scan on <temporary>  (actual time=41.2..41.3 rows=137 loops=1)
                    -> Aggregate using temporary table  (actual time=41.2..41.2 rows=137 loops=1)
                        -> Nested loop inner join  (cost=2608 rows=2319) (actual time=0.104..24.5 rows=1936 loops=1)
                            -> Nested loop inner join  (cost=1796 rows=2319) (actual time=0.0951..19.9 rows=1936 loops=1)
                                -> Nested loop inner join  (cost=388 rows=966) (actual time=0.0764..5.03 rows=968 loops=1)
                                    -> Nested loop inner join  (cost=49.5 rows=481) (actual time=0.0535..0.372 rows=481 loops=1)
                                        -> Covering index lookup on ts using uq_stage_tournament_name (tournament_id='3')  (cost=0.551 rows=3) (actual time=0.012..0.0234 rows=3 loops=1)
                                        -> Covering index lookup on ms using idx_series_stage_status (stage_id=ts.stage_id)  (cost=5.65 rows=160) (actual time=0.0256..0.0973 rows=160 loops=3)
                                    -> Filter: (g.`status` = 'COMPLETED')  (cost=0.503 rows=2.01) (actual time=0.00755..0.00931 rows=2.01 loops=481)
                                        -> Index lookup on g using uq_game_series_number (series_id=ms.series_id)  (cost=0.503 rows=2.01) (actual time=0.00702..0.00833 rows=2.01 loops=481)
                                -> Filter: (pgs.position = 'MID')  (cost=0.258 rows=2.4) (actual time=0.0112..0.015 rows=2 loops=968)
                                    -> Index lookup on pgs using PRIMARY (game_id=g.game_id)  (cost=0.258 rows=12) (actual time=0.00975..0.0132 rows=10 loops=968)
                            -> Single-row index lookup on c using PRIMARY (champion_id=pgs.champion_id)  (cost=0.25 rows=1) (actual time=0.00201..0.00206 rows=1 loops=1936)

```

### Q2: Teammate Champion Synergy (v_champion_synergy)
- **Target Optimization:** `idx_pgs_team_game, uq_pgs_game_team_pos`
- **BEFORE** (`403.09 ms` | types: `ALL, const, eq_ref, ref` | keys: `PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year` | partitions: `—`):
```text
-> Limit: 15 row(s)  (cost=2.6..2.6 rows=0) (actual time=462..462 rows=15 loops=1)
    -> Sort: v_champion_synergy.win_rate_pct DESC, v_champion_synergy.games_together DESC, limit input to 15 row(s) per chunk  (cost=2.6..2.6 rows=0) (actual time=462..462 rows=15 loops=1)
        -> Table scan on v_champion_synergy  (cost=2.5..2.5 rows=0) (actual time=461..462 rows=595 loops=1)
            -> Materialize  (cost=0..0 rows=0) (actual time=461..461 rows=595 loops=1)
                -> Filter: (games_together >= 5)  (actual time=453..459 rows=595 loops=1)
                    -> Table scan on <temporary>  (actual time=453..459 rows=8057 loops=1)
                        -> Aggregate using temporary table  (actual time=453..453 rows=8057 loops=1)
                            -> Nested loop inner join  (cost=5841 rows=396) (actual time=0.183..288 rows=19080 loops=1)
                                -> Nested loop inner join  (cost=5793 rows=396) (actual time=0.178..229 rows=19080 loops=1)
                                    -> Nested loop inner join  (cost=5655 rows=396) (actual time=0.168..192 rows=19080 loops=1)
                                        -> Nested loop inner join  (cost=826 rows=3551) (actual time=0.116..27.5 rows=9540 loops=1)
                                            -> Nested loop inner join  (cost=388 rows=322) (actual time=0.102..9.33 rows=954 loops=1)
                                                -> Nested loop inner join  (cost=49.5 rows=481) (actual time=0.0672..0.651 rows=476 loops=1)
                                                    -> Covering index lookup on ts using uq_stage_tournament_name (tournament_id='2')  (cost=0.551 rows=3) (actual time=0.0124..0.0244 rows=3 loops=1)
                                                    -> Covering index lookup on ms using idx_series_stage_status (stage_id=ts.stage_id)  (cost=5.65 rows=160) (actual time=0.0418..0.186 rows=159 loops=3)
                                                -> Filter: (g.`status` = 'COMPLETED')  (cost=0.503 rows=0.67) (actual time=0.0136..0.0177 rows=2 loops=476)
                                                    -> Index lookup on g using uq_game_series_number (series_id=ms.series_id)  (cost=0.503 rows=2.01) (actual time=0.0123..0.0152 rows=2 loops=476)
                                            -> Index lookup on a using PRIMARY (game_id=g.game_id)  (cost=0.261 rows=11) (actual time=0.0119..0.0171 rows=10 loops=954)
                                        -> Filter: ((b.team_id = a.team_id) and (a.champion_id < b.champion_id))  (cost=0.257 rows=0.111) (actual time=0.0119..0.0167 rows=2 loops=9540)
                                            -> Index lookup on b using PRIMARY (game_id=g.game_id)  (cost=0.257 rows=11) (actual time=0.00899..0.0137 rows=10 loops=9540)
                                    -> Single-row index lookup on c1 using PRIMARY (champion_id=a.champion_id)  (cost=0.25 rows=1) (actual time=0.00148..0.00154 rows=1 loops=19080)
                                -> Single-row index lookup on c2 using PRIMARY (champion_id=b.champion_id)  (cost=0.0229 rows=1) (actual time=0.00266..0.00272 rows=1 loops=19080)

```
- **AFTER** (`402.22 ms` | types: `ALL, const, eq_ref, ref` | keys: `PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year` | partitions: `—`):
```text
-> Limit: 15 row(s)  (cost=2.6..2.6 rows=0) (actual time=466..466 rows=15 loops=1)
    -> Sort: v_champion_synergy.win_rate_pct DESC, v_champion_synergy.games_together DESC, limit input to 15 row(s) per chunk  (cost=2.6..2.6 rows=0) (actual time=466..466 rows=15 loops=1)
        -> Table scan on v_champion_synergy  (cost=2.5..2.5 rows=0) (actual time=465..465 rows=595 loops=1)
            -> Materialize  (cost=0..0 rows=0) (actual time=465..465 rows=595 loops=1)
                -> Filter: (games_together >= 5)  (actual time=457..463 rows=595 loops=1)
                    -> Table scan on <temporary>  (actual time=457..463 rows=8057 loops=1)
                        -> Aggregate using temporary table  (actual time=457..457 rows=8057 loops=1)
                            -> Nested loop inner join  (cost=19371 rows=1406) (actual time=0.258..292 rows=19080 loops=1)
                                -> Nested loop inner join  (cost=19201 rows=1406) (actual time=0.249..235 rows=19080 loops=1)
                                    -> Nested loop inner join  (cost=18708 rows=1406) (actual time=0.236..198 rows=19080 loops=1)
                                        -> Nested loop inner join  (cost=1796 rows=11597) (actual time=0.173..28.2 rows=9540 loops=1)
                                            -> Nested loop inner join  (cost=388 rows=966) (actual time=0.151..9.51 rows=954 loops=1)
                                                -> Nested loop inner join  (cost=49.5 rows=481) (actual time=0.106..0.761 rows=476 loops=1)
                                                    -> Covering index lookup on ts using uq_stage_tournament_name (tournament_id='2')  (cost=0.551 rows=3) (actual time=0.0314..0.046 rows=3 loops=1)
                                                    -> Covering index lookup on ms using idx_series_stage_status (stage_id=ts.stage_id)  (cost=5.65 rows=160) (actual time=0.0461..0.213 rows=159 loops=3)
                                                -> Filter: (g.`status` = 'COMPLETED')  (cost=0.503 rows=2.01) (actual time=0.0137..0.0179 rows=2 loops=476)
                                                    -> Index lookup on g using uq_game_series_number (series_id=ms.series_id)  (cost=0.503 rows=2.01) (actual time=0.0123..0.0147 rows=2 loops=476)
                                            -> Index lookup on a using PRIMARY (game_id=g.game_id)  (cost=0.259 rows=12) (actual time=0.0129..0.0179 rows=10 loops=954)
                                        -> Filter: ((b.team_id = a.team_id) and (a.champion_id < b.champion_id))  (cost=0.258 rows=0.121) (actual time=0.0123..0.0172 rows=2 loops=9540)
                                            -> Index lookup on b using PRIMARY (game_id=g.game_id)  (cost=0.258 rows=12) (actual time=0.00933..0.0144 rows=10 loops=9540)
                                    -> Single-row index lookup on c1 using PRIMARY (champion_id=a.champion_id)  (cost=0.25 rows=1) (actual time=0.00153..0.00159 rows=1 loops=19080)
                                -> Single-row index lookup on c2 using PRIMARY (champion_id=b.champion_id)  (cost=0.0209 rows=1) (actual time=0.00248..0.00254 rows=1 loops=19080)

```

### Q3: Head-to-Head Lane Matchups (v_lane_matchups)
- **Target Optimization:** `idx_pgs_champ_pos, uq_pgs_game_team_pos`
- **BEFORE** (`83.16 ms` | types: `ALL, const, eq_ref, ref` | keys: `PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year` | partitions: `—`):
```text
-> Limit: 15 row(s)  (cost=2.6..2.6 rows=0) (actual time=93.8..93.8 rows=15 loops=1)
    -> Sort: v_lane_matchups.win_rate_pct DESC, v_lane_matchups.avg_gold_diff DESC, limit input to 15 row(s) per chunk  (cost=2.6..2.6 rows=0) (actual time=93.8..93.8 rows=15 loops=1)
        -> Table scan on v_lane_matchups  (cost=2.5..2.5 rows=0) (actual time=93.5..93.5 rows=24 loops=1)
            -> Materialize  (cost=0..0 rows=0) (actual time=93.5..93.5 rows=24 loops=1)
                -> Filter: (games_played >= 3)  (actual time=92.6..93.3 rows=24 loops=1)
                    -> Table scan on <temporary>  (actual time=92.5..93.2 rows=1762 loops=1)
                        -> Aggregate using temporary table  (actual time=92.4..92.4 rows=1762 loops=1)
                            -> Nested loop inner join  (cost=2341 rows=1410) (actual time=0.203..75.8 rows=1936 loops=1)
                                -> Nested loop inner join  (cost=2040 rows=1410) (actual time=0.196..69.5 rows=1936 loops=1)
                                    -> Nested loop inner join  (cost=1074 rows=710) (actual time=0.174..32.9 rows=1936 loops=1)
                                        -> Nested loop inner join  (cost=826 rows=710) (actual time=0.161..26 rows=1936 loops=1)
                                            -> Nested loop inner join  (cost=388 rows=322) (actual time=0.139..7.63 rows=968 loops=1)
                                                -> Nested loop inner join  (cost=49.5 rows=481) (actual time=0.0994..0.55 rows=481 loops=1)
                                                    -> Covering index lookup on ts using uq_stage_tournament_name (tournament_id='3')  (cost=0.551 rows=3) (actual time=0.0334..0.0443 rows=3 loops=1)
                                                    -> Covering index lookup on ms using idx_series_stage_status (stage_id=ts.stage_id)  (cost=5.65 rows=160) (actual time=0.0371..0.145 rows=160 loops=3)
                                                -> Filter: (g.`status` = 'COMPLETED')  (cost=0.503 rows=0.67) (actual time=0.0115..0.0142 rows=2.01 loops=481)
                                                    -> Index lookup on g using uq_game_series_number (series_id=ms.series_id)  (cost=0.503 rows=2.01) (actual time=0.0107..0.0127 rows=2.01 loops=481)
                                            -> Filter: (a.position = 'TOP')  (cost=0.258 rows=2.21) (actual time=0.0136..0.0184 rows=2 loops=968)
                                                -> Index lookup on a using PRIMARY (game_id=g.game_id)  (cost=0.258 rows=11) (actual time=0.0118..0.0157 rows=10 loops=968)
                                        -> Single-row index lookup on c1 using PRIMARY (champion_id=a.champion_id)  (cost=0.25 rows=1) (actual time=0.00305..0.00311 rows=1 loops=1936)
                                    -> Filter: ((b.position = 'TOP') and (b.team_id <> a.team_id))  (cost=0.257 rows=1.99) (actual time=0.0137..0.0185 rows=1 loops=1936)
                                        -> Index lookup on b using PRIMARY (game_id=g.game_id)  (cost=0.257 rows=11) (actual time=0.00993..0.0152 rows=10 loops=1936)
                                -> Single-row index lookup on c2 using PRIMARY (champion_id=b.champion_id)  (cost=0.113 rows=1) (actual time=0.00277..0.00284 rows=1 loops=1936)

```
- **AFTER** (`90.74 ms` | types: `ALL, const, eq_ref, ref` | keys: `PRIMARY, idx_series_stage_status, uq_game_series_number, uq_stage_tournament_name, uq_tournament_year` | partitions: `—`):
```text
-> Limit: 15 row(s)  (cost=2.6..2.6 rows=0) (actual time=94.2..94.2 rows=15 loops=1)
    -> Sort: v_lane_matchups.win_rate_pct DESC, v_lane_matchups.avg_gold_diff DESC, limit input to 15 row(s) per chunk  (cost=2.6..2.6 rows=0) (actual time=94.2..94.2 rows=15 loops=1)
        -> Table scan on v_lane_matchups  (cost=2.5..2.5 rows=0) (actual time=94..94 rows=24 loops=1)
            -> Materialize  (cost=0..0 rows=0) (actual time=94..94 rows=24 loops=1)
                -> Filter: (games_played >= 3)  (actual time=93.1..93.9 rows=24 loops=1)
                    -> Table scan on <temporary>  (actual time=93..93.7 rows=1762 loops=1)
                        -> Aggregate using temporary table  (actual time=92.9..92.9 rows=1762 loops=1)
                            -> Nested loop inner join  (cost=7014 rows=5012) (actual time=0.21..75.3 rows=1936 loops=1)
                                -> Nested loop inner join  (cost=5991 rows=5012) (actual time=0.202..68.6 rows=1936 loops=1)
                                    -> Nested loop inner join  (cost=2608 rows=2319) (actual time=0.178..32.6 rows=1936 loops=1)
                                        -> Nested loop inner join  (cost=1796 rows=2319) (actual time=0.164..25.5 rows=1936 loops=1)
                                            -> Nested loop inner join  (cost=388 rows=966) (actual time=0.14..7.45 rows=968 loops=1)
                                                -> Nested loop inner join  (cost=49.5 rows=481) (actual time=0.0998..0.55 rows=481 loops=1)
                                                    -> Covering index lookup on ts using uq_stage_tournament_name (tournament_id='3')  (cost=0.551 rows=3) (actual time=0.0305..0.043 rows=3 loops=1)
                                                    -> Covering index lookup on ms using idx_series_stage_status (stage_id=ts.stage_id)  (cost=5.65 rows=160) (actual time=0.0397..0.143 rows=160 loops=3)
                                                -> Filter: (g.`status` = 'COMPLETED')  (cost=0.503 rows=2.01) (actual time=0.0114..0.0138 rows=2.01 loops=481)
                                                    -> Index lookup on g using uq_game_series_number (series_id=ms.series_id)  (cost=0.503 rows=2.01) (actual time=0.0105..0.0123 rows=2.01 loops=481)
                                            -> Filter: (a.position = 'TOP')  (cost=0.258 rows=2.4) (actual time=0.0133..0.0182 rows=2 loops=968)
                                                -> Index lookup on a using PRIMARY (game_id=g.game_id)  (cost=0.258 rows=12) (actual time=0.0116..0.0155 rows=10 loops=968)
                                        -> Single-row index lookup on c1 using PRIMARY (champion_id=a.champion_id)  (cost=0.25 rows=1) (actual time=0.00317..0.00323 rows=1 loops=1936)
                                    -> Filter: ((b.position = 'TOP') and (b.team_id <> a.team_id))  (cost=0.258 rows=2.16) (actual time=0.0135..0.0183 rows=1 loops=1936)
                                        -> Index lookup on b using PRIMARY (game_id=g.game_id)  (cost=0.258 rows=12) (actual time=0.0104..0.015 rows=10 loops=1936)
                                -> Single-row index lookup on c2 using PRIMARY (champion_id=b.champion_id)  (cost=0.104 rows=1) (actual time=0.00292..0.00298 rows=1 loops=1936)

```

### Q4: Cross-Year Meta Evolution (Window RANK() & LAG() OVER)
- **Target Optimization:** `idx_pgs_champ_pos, idx_ban_champ_game, idx_game_status_played`
- **BEFORE** (`240.30 ms` | types: `ALL, eq_ref, index, ref` | keys: `PRIMARY, uq_tournament_year` | partitions: `—`):
```text
-> Limit: 20 row(s)  (actual time=305..306 rows=20 loops=1)
    -> Sort: yearly_picks.yr DESC, pick_rank  (actual time=305..305 rows=20 loops=1)
        -> Table scan on <temporary>  (cost=2.5..2.5 rows=0) (actual time=305..305 rows=411 loops=1)
            -> Temporary table  (cost=0..0 rows=0) (actual time=305..305 rows=411 loops=1)
                -> Window aggregate with buffering: lag(yearly_picks.wr_pct) OVER (PARTITION BY yearly_picks.champion_id ORDER BY yearly_picks.yr )   (actual time=301..304 rows=411 loops=1)
                    -> Sort: yearly_picks.champion_id, yearly_picks.yr  (actual time=301..301 rows=411 loops=1)
                        -> Table scan on <temporary>  (cost=2.5..2.5 rows=0) (actual time=300..300 rows=411 loops=1)
                            -> Temporary table  (cost=0..0 rows=0) (actual time=300..300 rows=411 loops=1)
                                -> Window aggregate: rank() OVER (PARTITION BY yearly_picks.yr ORDER BY yearly_picks.picks desc )   (actual time=299..300 rows=411 loops=1)
                                    -> Sort: yearly_picks.yr, yearly_picks.picks DESC  (cost=2.6..2.6 rows=0) (actual time=299..300 rows=411 loops=1)
                                        -> Table scan on yearly_picks  (cost=2.5..2.5 rows=0) (actual time=299..299 rows=411 loops=1)
                                            -> Materialize CTE yearly_picks  (cost=0..0 rows=0) (actual time=299..299 rows=411 loops=1)
                                                -> Table scan on <temporary>  (actual time=298..298 rows=411 loops=1)
                                                    -> Aggregate using temporary table  (actual time=298..298 rows=411 loops=1)
                                                        -> Nested loop inner join  (cost=3009 rows=3551) (actual time=0.611..183 rows=28980 loops=1)
                                                            -> Nested loop inner join  (cost=1766 rows=3551) (actual time=0.602..88.4 rows=28980 loops=1)
                                                                -> Nested loop inner join  (cost=1163 rows=322) (actual time=0.579..37.7 rows=2898 loops=1)
                                                                    -> Nested loop inner join  (cost=824 rows=966) (actual time=0.56..24.8 rows=8694 loops=1)
                                                                        -> Inner hash join (no condition)  (cost=486 rows=966) (actual time=0.523..9.48 rows=8694 loops=1)
                                                                            -> Filter: (g.`status` = 'COMPLETED')  (cost=97.5 rows=966) (actual time=0.19..6.59 rows=2898 loops=1)
                                                                                -> Table scan on g  (cost=97.5 rows=2898) (actual time=0.184..3.01 rows=2898 loops=1)
                                                                            -> Hash
                                                                                -> Covering index scan on t using uq_tournament_year  (cost=0.55 rows=3) (actual time=0.0426..0.0579 rows=3 loops=1)
                                                                        -> Single-row index lookup on ms using PRIMARY (series_id=g.series_id)  (cost=0.0834 rows=1) (actual time=0.00126..0.00134 rows=1 loops=8694)
                                                                    -> Filter: (ts.tournament_id = t.tournament_id)  (cost=0.0833 rows=0.333) (actual time=0.00107..0.00119 rows=0.333 loops=8694)
                                                                        -> Single-row index lookup on ts using PRIMARY (stage_id=ms.stage_id)  (cost=0.0833 rows=1) (actual time=649e-6..763e-6 rows=1 loops=8694)
                                                                -> Index lookup on pgs using PRIMARY (game_id=g.game_id)  (cost=0.258 rows=11) (actual time=0.00893..0.0159 rows=10 loops=2898)
                                                            -> Single-row index lookup on c using PRIMARY (champion_id=pgs.champion_id)  (cost=0.0833 rows=1) (actual time=0.0028..0.00286 rows=1 loops=28980)

```
- **AFTER** (`250.90 ms` | types: `ALL, eq_ref, index, ref` | keys: `PRIMARY, idx_series_stage_status, uq_game_series_number, uq_tournament_year` | partitions: `—`):
```text
-> Limit: 20 row(s)  (actual time=288..288 rows=20 loops=1)
    -> Sort: yearly_picks.yr DESC, pick_rank  (actual time=288..288 rows=20 loops=1)
        -> Table scan on <temporary>  (cost=2.5..2.5 rows=0) (actual time=287..287 rows=411 loops=1)
            -> Temporary table  (cost=0..0 rows=0) (actual time=287..287 rows=411 loops=1)
                -> Window aggregate with buffering: lag(yearly_picks.wr_pct) OVER (PARTITION BY yearly_picks.champion_id ORDER BY yearly_picks.yr )   (actual time=283..287 rows=411 loops=1)
                    -> Sort: yearly_picks.champion_id, yearly_picks.yr  (actual time=283..283 rows=411 loops=1)
                        -> Table scan on <temporary>  (cost=2.5..2.5 rows=0) (actual time=283..283 rows=411 loops=1)
                            -> Temporary table  (cost=0..0 rows=0) (actual time=283..283 rows=411 loops=1)
                                -> Window aggregate: rank() OVER (PARTITION BY yearly_picks.yr ORDER BY yearly_picks.picks desc )   (actual time=282..283 rows=411 loops=1)
                                    -> Sort: yearly_picks.yr, yearly_picks.picks DESC  (cost=2.6..2.6 rows=0) (actual time=282..282 rows=411 loops=1)
                                        -> Table scan on yearly_picks  (cost=2.5..2.5 rows=0) (actual time=282..282 rows=411 loops=1)
                                            -> Materialize CTE yearly_picks  (cost=0..0 rows=0) (actual time=282..282 rows=411 loops=1)
                                                -> Table scan on <temporary>  (actual time=281..281 rows=411 loops=1)
                                                    -> Aggregate using temporary table  (actual time=281..281 rows=411 loops=1)
                                                        -> Nested loop inner join  (cost=12847 rows=34792) (actual time=0.392..174 rows=28980 loops=1)
                                                            -> Nested loop inner join  (cost=6469 rows=34792) (actual time=0.38..84.1 rows=28980 loops=1)
                                                                -> Nested loop inner join  (cost=2243 rows=2898) (actual time=0.36..30.9 rows=2898 loops=1)
                                                                    -> Nested loop inner join  (cost=1228 rows=1442) (actual time=0.313..7.79 rows=1442 loops=1)
                                                                        -> Inner hash join (no condition)  (cost=435 rows=4326) (actual time=0.205..2.75 rows=4326 loops=1)
                                                                            -> Covering index scan on ms using idx_series_stage_status  (cost=48.7 rows=1442) (actual time=0.0995..1.3 rows=1442 loops=1)
                                                                            -> Hash
                                                                                -> Covering index scan on t using uq_tournament_year  (cost=0.55 rows=3) (actual time=0.0362..0.044 rows=3 loops=1)
                                                                        -> Filter: (ts.tournament_id = t.tournament_id)  (cost=0.0833 rows=0.333) (actual time=819e-6..887e-6 rows=0.333 loops=4326)
                                                                            -> Single-row index lookup on ts using PRIMARY (stage_id=ms.stage_id)  (cost=0.0833 rows=1) (actual time=386e-6..445e-6 rows=1 loops=4326)
                                                                    -> Filter: (g.`status` = 'COMPLETED')  (cost=0.503 rows=2.01) (actual time=0.0125..0.0155 rows=2.01 loops=1442)
                                                                        -> Index lookup on g using uq_game_series_number (series_id=ms.series_id)  (cost=0.503 rows=2.01) (actual time=0.0114..0.0133 rows=2.01 loops=1442)
                                                                -> Index lookup on pgs using PRIMARY (game_id=g.game_id)  (cost=0.258 rows=12) (actual time=0.00995..0.0166 rows=10 loops=2898)
                                                            -> Single-row index lookup on c using PRIMARY (champion_id=pgs.champion_id)  (cost=0.0833 rows=1) (actual time=0.00266..0.00272 rows=1 loops=28980)

```

### Q5: Date-Filtered Audit_Log (Partition Pruning + Composite Index)
- **Target Optimization:** `p2026 partition pruning + idx_audit_table_time`
- **BEFORE** (`48.80 ms` | types: `ALL` | keys: `NONE (Full Scan)` | partitions: `p2024,p2025,p2026,p_future`):
```text
-> Limit: 50 row(s)  (cost=4651 rows=50) (actual time=60.6..60.6 rows=50 loops=1)
    -> Sort: audit_log.changed_at DESC, limit input to 50 row(s) per chunk  (cost=4651 rows=44973) (actual time=60.6..60.6 rows=50 loops=1)
        -> Filter: ((audit_log.`table_name` = 'Match_Series') and (year(audit_log.changed_at) = 2026))  (cost=4651 rows=44973) (actual time=34.5..59 rows=3331 loops=1)
            -> Table scan on Audit_Log  (cost=4651 rows=44973) (actual time=0.211..41.4 rows=45202 loops=1)

```
- **AFTER** (`1.69 ms` | types: `range` | keys: `idx_audit_table_time` | partitions: `p2026`):
```text
-> Limit: 50 row(s)  (cost=1499 rows=50) (actual time=0.085..0.595 rows=50 loops=1)
    -> Index range scan on Audit_Log using idx_audit_table_time over (table_name = 'Match_Series' AND '2026-01-01 00:00:00' <= changed_at < '2027-01-01 00:00:00') (reverse), with index condition: ((audit_log.`table_name` = 'Match_Series') and (audit_log.changed_at >= TIMESTAMP'2026-01-01 00:00:00') and (audit_log.changed_at < TIMESTAMP'2027-01-01 00:00:00'))  (cost=1499 rows=3331) (actual time=0.0832..0.588 rows=50 loops=1)

```
