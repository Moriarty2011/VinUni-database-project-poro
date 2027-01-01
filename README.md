# LoL Worlds Esports Operations & Analytics System (2024–2026)

**Course:** COMP3030 – Databases and Database Systems (Fall 2026)  
**Institution:** VinUniversity  
**Team:** Group Poro  
**Repository:** `VinUni-database-project-poro`

---

## 1. Overview

The **LoL Worlds Esports Operations & Analytics System** is a MySQL 8.0+ and Flask web application for managing League of Legends World Championship tournament operations and analyzing competitive meta shifts from **2024 through 2026**. It pairs strict relational match administration (stages, rosters, Best-of-1/3/5 series progression, draft enforcement, and append-only audit trails) with interactive analytics comparing **Standard Draft** (Worlds 2024, patch `14.18`) against **Fearless Draft** (Worlds 2025 patch `15.2` and Worlds 2026 patch `16.2`).

---

## 2. Setup Instructions (Clean-Room Deployment)

### Prerequisites
- **MySQL Server 8.0+** (InnoDB, `utf8mb4`) with MySQL CLI or MySQL Workbench
- **Python 3.11+** and `pip`
- **Git**

### Step 1 — Clone the Repository & Install Python Dependencies

```bash
git clone https://github.com/VinUni-database-project-poro.git
cd VinUni-database-project-poro
pip install -r requirements.txt
```

### Step 2 — Configure Environment Variables

Copy `.env.example` to `.env` and fill in your local MySQL connection details (never commit `.env`):

```bash
cp .env.example .env
```

Default database roles and local accounts created by `03_security_rbac.sql`:
- `poro_admin_app@localhost` → mapped to role `worlds_admin` (CRUD on operational tables, `EXECUTE` on stored procedures, append-only `SELECT, INSERT` on `Audit_Log`)
- `poro_viewer_app@localhost` → mapped to role `public_viewer` (`SELECT`-only on public tables and 4 analytical views; blocked from `System_User` and `Audit_Log`)

### Step 3 — Deploy Schema, Sample Data, Logic & RBAC

Run the SQL scripts **in order** from the repository root (if `mysql` is not on your Windows `PATH`, run them sequentially in **MySQL Workbench** via *File → Open SQL Script → Execute*):

```bash
# 1. Create poro_worlds schema, 12 strict-3NF tables, 7 composite indexes & Audit_Log partitions
mysql -u root -p < database/01_schema_ddl.sql

# 2. Load cleaned Worlds 2024–2026 historical dataset (288 games)
mysql -u root -p poro_worlds < database/04_seed_data.sql

# 3. Deploy 4 analytical views, 3 stored procedures & 18 validation/audit triggers
mysql -u root -p poro_worlds < database/02_views_procs_triggers.sql

# 4. Create worlds_admin & public_viewer roles and application DB accounts
mysql -u root -p < database/03_security_rbac.sql
```

### Step 4 — Create an Admin User & Launch the Web Application

```bash
# Create an authenticated admin account (salted bcrypt / werkzeug.security hash in System_User)
flask --app app/backend/app create-admin

# Start the local Flask development server at http://127.0.0.1:5000
flask --app app/backend/app run --debug
```

---

## 3. Sample Data Load & Verification

### Historical Worlds 2024–2026 Dataset (`04_seed_data.sql`)
Historical match telemetry is sourced from Oracle's Elixir (`data/processed/worlds_2024_2026.csv`, filtered via `database/etl/filter_worlds.py`: **3,456 raw rows × 165 columns** covering **288 games** across Worlds 2024, 2025, and 2026). After running `database/04_seed_data.sql`, verify the loaded base row counts:

| Table(s) | Verified Rows | Notes |
| :--- | :---: | :--- |
| `Tournament` / `Tournament_Stage` | 3 / 9 | 2024 (`14.18`, `STANDARD`), 2025 (`15.2`, `FEARLESS`), 2026 (`16.2`, `FEARLESS`); Play-In, Swiss, Knockout each |
| `Team` / `Player` | 33 / 176 | Deduplicated by canonical tag/IGN; optional metadata left `NULL` |
| `Roster` | 285 | Distinct `(tournament_id, team_id, player_id)` tuples; 0 multi-team conflicts per year |
| `Champion` | 136 | 134 picked + 2 ban-only champions across Worlds 2024–2026 |
| `Match_Series` / `Game` | 137 / 288 | Bo1/Bo3/Bo5 series grouped by team pair and schedule window |
| `Game_Ban` / `Player_Game_Stats` | 2,879 / 2,880 | Up to 10 bans/game & 10 player box scores/game; 0 ban/pick conflicts; 0 Fearless repeats in 2025–2026 |

Quick verification query:

```bash
mysql -u root -p poro_worlds -e "SELECT 'Tournament' AS tbl, COUNT(*) AS n FROM Tournament UNION ALL SELECT 'Match_Series', COUNT(*) FROM Match_Series UNION ALL SELECT 'Game', COUNT(*) FROM Game UNION ALL SELECT 'Player_Game_Stats', COUNT(*) FROM Player_Game_Stats;"
```

### Synthetic 100k+ Row Benchmark Load (`06_benchmark_seed.py`)
For performance testing at scale (Activity 4), generate 100,000+ synthetic rows across `Match_Series`, `Game`, `Game_Ban`, `Player_Game_Stats`, and partitioned `Audit_Log` (`p2024`–`p_future`), run the concurrent 4-thread OLTP workload, and cleanly roll back afterward:

```bash
# Seed 100k+ synthetic rows & run 4-thread concurrent OLTP simulation (~30% writes / 70% reads)
python3 database/06_benchmark_seed.py --rows 100000 --oltp

# Run automated BEFORE/AFTER EXPLAIN & EXPLAIN ANALYZE benchmarks -> docs/performance_benchmarks.md
python3 database/test/run_explain_benchmarks.py

# Remove all synthetic benchmark rows and restore the clean Worlds 2024–2026 dataset
python3 database/06_benchmark_seed.py --cleanup
```

---

## 4. Verification, Security & Analytics Execution

```bash
# Task 17: 49 schema, 3NF, PK/FK/UNIQUE/CHECK & REMAKE/WALKOVER/CANCELLED tests
mysql -u root -p poro_worlds < database/tests/test_constraints.sql

# Task 18: 22 stored procedure, trigger, @app_user_id audit & RBAC isolation tests
mysql -u root -p poro_worlds < database/tests/test_logic_rbac.sql

# Task 19: 8 end-to-end Flask + MySQL + SQLi + logout pytest cases
# (set TEST_ADMIN_USER and TEST_ADMIN_PASSWORD in your shell first)
pytest app/tests/test_e2e.py

# Cross-year CTE/window meta queries & reproducible EXPLAIN / tuned CTE queries
mysql -u root -p poro_worlds < database/05_analytics_queries.sql
```

**Measured Benchmark Highlights (107,501+ synthetic rows on local MySQL 8.0):**
- **Bulk Seed & OLTP:** 96,085 explicit synthetic rows inserted in 33.10 s (2,903 rows/s); 4-thread OLTP completed **40/40 ops (0 errors)** in 0.89 s (44.9 ops/s; write median 21.2 ms, read median 75.2 ms).
- **Partition Pruning & Composite Index:** Date-filtered `Audit_Log` queries achieved a **28.86× speedup** (`48.80 ms` → `1.69 ms`), pruning 4 partitions down to `p2026` and cutting estimated scanned rows by **92.6%** (`44,973` → `3,331`) via `idx_audit_table_time`.

---

## 5. Core Entities & Business Rules (Strict 3NF)

1. **Automated Series Progression:** `sp_record_game_result` inserts a `Game`, up to 10 `Game_Ban` rows, and 10 `Player_Game_Stats` rows atomically (rolling back on any error) and marks `Match_Series` as `COMPLETED` once a team reaches `CEIL(best_of / 2)` non-remake wins.
2. **Remakes, Walkovers & Cancellations:** `REMAKE` games and `CANCELLED` series are retained for auditability but excluded from standings and analytics views; `WALKOVER` series record a winner without requiring game rows.
3. **Roster & Draft Integrity:** Triggers verify tournament roster eligibility, 5 unique roles per team (`TOP`, `JNG`, `MID`, `BOT`, `SUP`), zero ban/pick overlap, and **Fearless Draft** lockouts across completed games in 2025–2026 series.
4. **Two-Role RBAC & Audit Attribution:** Authenticated admin requests bind `SET @app_user_id = %s` so 11 `AFTER` audit triggers record the exact admin into range-partitioned `Audit_Log`.

| Entity | Primary Key | Key Constraints & Role |
| :--- | :--- | :--- |
| **System_User** | `user_id` | `UNIQUE (username)`; salted admin credentials (restricted from `public_viewer`) |
| **Tournament** | `tournament_id` | `UNIQUE (year)`, `draft_mode` (`STANDARD` / `FEARLESS`) |
| **Tournament_Stage** | `stage_id` | `UNIQUE (tournament_id, stage_name)` (`Play-In`, `Swiss`, `Knockout`) |
| **Team** | `team_id` | `UNIQUE (team_tag)` |
| **Player** | `player_id` | `ign`, `primary_role` (`TOP`/`JNG`/`MID`/`BOT`/`SUP`) |
| **Roster** | `(tournament_id, team_id, player_id)` | `UNIQUE (tournament_id, player_id)` (1 team per player per tournament) |
| **Champion** | `champion_id` | `UNIQUE (champion_name)`; all performance metrics computed dynamically in views |
| **Match_Series** | `series_id` | `CHECK (best_of IN (1,3,5))`, `CHECK (team1_id <> team2_id)`, winner/status invariant |
| **Game** | `game_id` | `UNIQUE (series_id, game_number)`, `CHECK (blue_team_id <> red_team_id)` |
| **Game_Ban** | `(game_id, ban_turn)` | `UNIQUE (game_id, champion_id)`, `CHECK (ban_turn BETWEEN 1 AND 10)` |
| **Player_Game_Stats** | `(game_id, player_id)` | `UNIQUE (game_id, champion_id)`, `UNIQUE (game_id, team_id, position)` |
| **Audit_Log** | `(log_id, changed_at)` | Append-only, 0 FKs, `PARTITION BY RANGE (YEAR(changed_at))` (`p2024`–`p_future`) |

---

## 6. Tech Stack & Team Members

- **Database:** MySQL 8.0+ (InnoDB, `utf8mb4`), MySQL Workbench & CLI
- **Backend:** Python 3.11+, Flask, `mysql-connector-python`, `bcrypt` / `werkzeug.security`, `pytest`
- **Frontend:** HTML5, CSS3, Vanilla JavaScript, Chart.js

| Member Name | Student ID | GitHub | Role & Contributions |
| :--- | :--- | :--- | :--- |
| Do Phuong Linh | V202502939 | `@plinh123` | Database Architect & Web Design — ERD design, 3NF normalization, DDL scripts, indexing & partitioning, `EXPLAIN` benchmarks, web UI design & refinement, and M3/M5 documentation. |
| Nguyen Ha My | V202502445 | `@Moriarty2011` | Database Logic & Analytics Engineer — Worlds 2024–2026 ETL & seeding, stored procedures, validation & audit triggers, analytical views, MySQL RBAC, synthetic benchmarker, and SQL test suites. |
| Le Cong Duy | V202502713 | `@Dayellowthing` | Full-Stack Web Developer & QA — Flask REST API with prepared statements and admin auth, HTML/JS + Chart.js dashboard (Admin CRUD + multi-filter analytics UI), and end-to-end pytest QA. |

---

## 7. Repository Structure

```text
VinUni-database-project-poro/
├── data/
│   ├── raw/                           # Git-ignored raw Oracle's Elixir CSVs
│   └── processed/
│       └── worlds_2024_2026.csv       # Filtered Worlds 2024–2026 dataset (288 games, 3,456 rows)
├── database/
│   ├── etl/
│   │   └── filter_worlds.py           # Filters & merges raw Worlds CSVs by official patch
│   ├── 01_schema_ddl.sql              # 12 tables, 3NF constraints, 7 composite indexes, Audit_Log partitions
│   ├── 02_views_procs_triggers.sql    # 4 views, 3 stored procedures, 18 validation & audit triggers
│   ├── 03_security_rbac.sql           # worlds_admin & public_viewer roles + application accounts
│   ├── 04_seed_data.sql               # Cleaned Worlds 2024–2026 seed data
│   ├── 05_analytics_queries.sql       # Cross-year window queries + Task 21 EXPLAIN & tuned CTE benchmarks
│   ├── 06_benchmark_seed.py           # 100k+ synthetic row generator, 4-thread OLTP workload & --cleanup
│   └── tests/                         # (or database/test/)
│       ├── test_constraints.sql       # Task 17: 49 constraint & 3NF integrity tests
│       ├── test_logic_rbac.sql        # Task 18: 22 stored proc, trigger & RBAC tests
│       └── run_explain_benchmarks.py  # Task 21: Automated BEFORE/AFTER EXPLAIN ANALYZE runner
├── app/
│   ├── backend/                       # Flask REST API, parameterized MySQL layer, bcrypt auth
│   ├── frontend/                      # Public analytics portal, Chart.js dashboard & Broadcast Draft Room UI
│   └── tests/
│       └── test_e2e.py                # Task 19: 8 end-to-end DB + API + UI tests
├── docs/
│   ├── ERD_diagram.png                # 12-entity Crow's Foot ERD
│   ├── performance_benchmarks.md      # Measured BEFORE/AFTER EXPLAIN ANALYZE report
│   └── Final_Report.pdf               # Complete COMP3030 Milestone 5 Final Report
├── .env.example                       # Environment template (never commit .env)
├── .gitignore
├── requirements.txt
└── README.md
```