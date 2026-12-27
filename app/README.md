# Web interface (Flask + Chart.js)

## Setup (from the repository root)
1. Load the database **in this order**. The seed data must go in before the triggers, otherwise they
   reject the historical games ("Cannot insert a Game into a finalized or cancelled Match_Series").

       mysql -u root -p < database/01_schema_ddl.sql
       mysql -u root -p < database/04_seed_data.sql
       mysql -u root -p < database/02_views_procs_triggers.sql
       mysql -u root -p < database/03_security_rbac.sql

   Windows Command Prompt: use the full path to mysql.exe if `mysql` is not on PATH.
   PowerShell has no `<`: run the scripts from MySQL Workbench instead.
2. `pip install -r requirements.txt`
3. Copy `.env.example` to `.env`; put in the two account passwords from `03_security_rbac.sql` and a secret key.
   Quote values that contain `#`.
4. `flask --app app/backend/app create-admin admin` (the seeded admin hash is only a placeholder).
5. `flask --app app/backend/app run --debug`, then open http://127.0.0.1:5000

Rerunning 01 wipes the data, so repeat steps 1 and 4 after it. Chart.js loads from a CDN (needs internet).

## Layout
| File | What it does |
|---|---|
| backend/db.py | One connection per request; viewer or admin MySQL account; sets `@app_user_id` |
| backend/auth.py | bcrypt login, session, `create-admin` |
| backend/entities.py | CRUD/search/sort, match recording, series status, audit log |
| backend/analytics.py | Overview KPIs, leaderboards, team/champion/player deep-dives, brackets/box scores, trends, synergy, matchups |
| frontend/ | `index.html` Worlds Hub, `matches.html` Bracket & Post-Match Lobbies, `charts.html` Meta & Draft Lab, `admin.html` Broadcast Console, `assets/logos/` (33 team logos) |

## Design points
- **SQL injection:** values are always bound parameters (stored procedure arguments are escaped by the
  driver). Table and column names come from a fixed allow-list, never from the request.
- **RBAC twice:** Flask returns 401 to anonymous writes, and the public MySQL account cannot write anyway.
  Login is the one anonymous request that uses the admin account, because only it can read `System_User`.
- **CSRF / XSS:** writes must be JSON and the cookie is SameSite=Strict; pages only insert text with `textContent`.
- **Views:** used where their columns cover the filters. For stage/team filters and role-pair synergy,
  which the views lack, the same formulas run on the base tables.

## Tests
On a throwaway local database, after `create-admin` (the tests add year-2099 rows; reload afterwards):

    TEST_ADMIN_USER=admin TEST_ADMIN_PASSWORD=... pytest app/tests/test_e2e.py

PowerShell: set `$env:TEST_ADMIN_USER` and `$env:TEST_ADMIN_PASSWORD` first.
