-- =====================================================================
-- COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
-- Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
-- Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
-- File: database/tests/test_constraints.sql
-- Activity 3, Task 17: Schema-to-Requirements & Constraint Integrity Testing
-- Target DBMS: MySQL 8.0+ (InnoDB, utf8mb4, Strict 3NF)
--
-- Usage:
--   mysql -u root -p poro_worlds < database/tests/test_constraints.sql
--
-- Notes:
--   1. Runs completely non-destructively: all synthetic test fixtures
--      (Tournament year 2099) execute inside START TRANSACTION ... ROLLBACK
--      so seeded Worlds 2024-2026 data and Audit_Log remain untouched.
--   2. Uses ENGINE=MEMORY for the temporary test log so results survive
--      the final ROLLBACK.
--   3. Drops its temporary runner procedure and table upon completion.
-- =====================================================================

USE poro_worlds;

SET NAMES utf8mb4;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

DROP TEMPORARY TABLE IF EXISTS tmp_t17_results;
CREATE TEMPORARY TABLE tmp_t17_results (
    test_num    INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    section     VARCHAR(32)  NOT NULL,
    test_id     VARCHAR(16)  NOT NULL,
    test_name   VARCHAR(120) NOT NULL,
    expected    VARCHAR(80)  NOT NULL,
    actual      VARCHAR(160) NOT NULL,
    status      ENUM('PASS', 'FAIL') NOT NULL
) ENGINE=MEMORY DEFAULT CHARSET=utf8mb4;

DROP PROCEDURE IF EXISTS sp_run_task17_constraint_tests;

DELIMITER $$

CREATE PROCEDURE sp_run_task17_constraint_tests()
BEGIN
    -- Diagnostic variables for negative tests
    DECLARE v_failed    BOOLEAN DEFAULT FALSE;
    DECLARE v_errno     INT DEFAULT 0;
    DECLARE v_sqlstate  VARCHAR(10) DEFAULT '';
    DECLARE v_msg       VARCHAR(255) DEFAULT '';

    -- Audit counters
    DECLARE v_cnt       INT DEFAULT 0;
    DECLARE v_cnt2      INT DEFAULT 0;
    DECLARE v_cnt3      INT DEFAULT 0;

    -- Synthetic fixture IDs (rolled back at end of procedure)
    DECLARE v_tourn_id      INT DEFAULT NULL;
    DECLARE v_stage_id      INT DEFAULT NULL;
    DECLARE v_teamA_id      INT DEFAULT NULL;
    DECLARE v_teamB_id      INT DEFAULT NULL;
    DECLARE v_teamC_id      INT DEFAULT NULL;
    DECLARE v_p1_id         INT DEFAULT NULL;
    DECLARE v_p2_id         INT DEFAULT NULL;
    DECLARE v_p3_id         INT DEFAULT NULL;
    DECLARE v_p4_id         INT DEFAULT NULL;
    DECLARE v_p5_id         INT DEFAULT NULL;
    DECLARE v_p6_id         INT DEFAULT NULL;
    DECLARE v_p7_id         INT DEFAULT NULL;
    DECLARE v_p8_id         INT DEFAULT NULL;
    DECLARE v_p9_id         INT DEFAULT NULL;
    DECLARE v_p10_id        INT DEFAULT NULL;
    DECLARE v_c1_id         INT DEFAULT NULL;
    DECLARE v_c2_id         INT DEFAULT NULL;
    DECLARE v_c3_id         INT DEFAULT NULL;
    DECLARE v_c4_id         INT DEFAULT NULL;
    DECLARE v_c5_id         INT DEFAULT NULL;
    DECLARE v_c6_id         INT DEFAULT NULL;
    DECLARE v_c7_id         INT DEFAULT NULL;
    DECLARE v_c8_id         INT DEFAULT NULL;
    DECLARE v_c9_id         INT DEFAULT NULL;
    DECLARE v_c10_id        INT DEFAULT NULL;
    DECLARE v_c11_id        INT DEFAULT NULL;
    DECLARE v_c12_id        INT DEFAULT NULL;
    DECLARE v_series_id     INT DEFAULT NULL;
    DECLARE v_game1_id      INT DEFAULT NULL;
    DECLARE v_game_del_id   INT DEFAULT NULL;
    DECLARE v_game_rmk_id   INT DEFAULT NULL;

    -- Edge-case verification metrics
    DECLARE v_series_played INT DEFAULT 0;
    DECLARE v_series_wins   INT DEFAULT 0;
    DECLARE v_series_losses INT DEFAULT 0;
    DECLARE v_games_played  INT DEFAULT 0;

    -- =================================================================
    -- SECTION 1: SCHEMA-TO-REQUIREMENTS & 3NF STRUCTURAL AUDIT
    -- =================================================================

    -- A1.1: All 12 core tables exist with InnoDB engine and utf8mb4 collation
    SELECT COUNT(*) INTO v_cnt
    FROM information_schema.TABLES
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_TYPE = 'BASE TABLE'
      AND ENGINE = 'InnoDB'
      AND TABLE_COLLATION LIKE 'utf8mb4%'
      AND TABLE_NAME IN (
          'System_User', 'Tournament', 'Tournament_Stage', 'Team',
          'Player', 'Roster', 'Champion', 'Match_Series',
          'Game', 'Game_Ban', 'Player_Game_Stats', 'Audit_Log'
      );

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES (
        '1. Schema & 3NF Audit', 'A1.1',
        'All 12 core tables exist (InnoDB, utf8mb4)',
        '12 tables',
        CONCAT(v_cnt, ' tables matched'),
        IF(v_cnt = 12, 'PASS', 'FAIL')
    );

    -- A1.2: All 4 analytical views exist
    SELECT COUNT(*) INTO v_cnt
    FROM information_schema.VIEWS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME IN (
          'v_champion_pos_stats', 'v_team_standings',
          'v_champion_synergy', 'v_lane_matchups'
      );

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES (
        '1. Schema & 3NF Audit', 'A1.2',
        'All 4 analytical views exist',
        '4 views',
        CONCAT(v_cnt, ' views matched'),
        IF(v_cnt = 4, 'PASS', 'FAIL')
    );

    -- A1.3: Strict 3NF check — zero derived/cached metric columns in base tables
    SELECT COUNT(*) INTO v_cnt
    FROM information_schema.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME IN ('Player_Game_Stats', 'Champion', 'Team', 'Match_Series')
      AND COLUMN_NAME IN ('win', 'is_win', 'result', 'kda', 'win_rate', 'cspm', 'gpm', 'dpm');

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES (
        '1. Schema & 3NF Audit', 'A1.3',
        'Strict 3NF: zero derived win/KDA/rate columns in operational tables',
        '0 derived columns',
        CONCAT(v_cnt, ' derived columns found'),
        IF(v_cnt = 0, 'PASS', 'FAIL')
    );

    -- A1.4: Composite B-Tree indexing plan deployed (7 custom indexes + uq_pgs_game_team_pos)
    SELECT COUNT(DISTINCT INDEX_NAME) INTO v_cnt
    FROM information_schema.STATISTICS
    WHERE TABLE_SCHEMA = DATABASE()
      AND INDEX_NAME IN (
          'idx_pgs_champ_pos',
          'idx_pgs_team_game',
          'uq_pgs_game_team_pos',
          'idx_ban_champ_game',
          'idx_game_status_played',
          'idx_game_series_status',
          'idx_series_stage_status',
          'idx_audit_table_time'
      );

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES (
        '1. Schema & 3NF Audit', 'A1.4',
        'Composite B-Tree indexes deployed (7 custom + uq_pgs_game_team_pos)',
        '8 indexes',
        CONCAT(v_cnt, ' indexes found'),
        IF(v_cnt = 8, 'PASS', 'FAIL')
    );

    -- A1.5: Audit_Log range partitioning (p2024, p2025, p2026, p_future) and 0 FKs
    SELECT COUNT(*) INTO v_cnt
    FROM information_schema.PARTITIONS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'Audit_Log'
      AND PARTITION_NAME IN ('p2024', 'p2025', 'p2026', 'p_future');

    SELECT COUNT(*) INTO v_cnt2
    FROM information_schema.KEY_COLUMN_USAGE
    WHERE TABLE_SCHEMA = DATABASE()
      AND (TABLE_NAME = 'Audit_Log' OR REFERENCED_TABLE_NAME = 'Audit_Log')
      AND REFERENCED_TABLE_NAME IS NOT NULL;

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES (
        '1. Schema & 3NF Audit', 'A1.5',
        'Audit_Log yearly RANGE partitions (4) & zero FKs',
        '4 partitions, 0 FKs',
        CONCAT(v_cnt, ' partitions, ', v_cnt2, ' FKs'),
        IF(v_cnt = 4 AND v_cnt2 = 0, 'PASS', 'FAIL')
    );

    -- A1.6: Seeded Worlds 2024-2026 dataset baseline check
    SELECT COUNT(*) INTO v_cnt  FROM Tournament;
    SELECT COUNT(*) INTO v_cnt2 FROM Game;
    SELECT COUNT(*) INTO v_cnt3 FROM Player_Game_Stats;

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES (
        '1. Schema & 3NF Audit', 'A1.6',
        'Seeded Worlds 2024-2026 baseline counts (>=3 tourns, >=288 games, >=2880 PGS)',
        '>=3 / >=288 / >=2880',
        CONCAT(v_cnt, ' / ', v_cnt2, ' / ', v_cnt3),
        IF(v_cnt >= 3 AND v_cnt2 >= 288 AND v_cnt3 >= 2880, 'PASS', 'FAIL')
    );

    -- =================================================================
    -- SETUP ISOLATED SYNTHETIC FIXTURES (ALL ROLLED BACK AT END)
    -- =================================================================
    START TRANSACTION;

    SET @app_user_id = 'test_runner_task17';

    INSERT INTO System_User (username, password_hash, role)
    VALUES ('__t17_admin', '$2b$12$testHashPlaceholderForConstraintSuite000000000000000000', 'ADMIN');

    INSERT INTO Tournament (name, year, host_region, patch_version, draft_mode)
    VALUES ('__T17 Worlds 2099', 2099, 'TEST', '99.1', 'STANDARD');
    SET v_tourn_id = LAST_INSERT_ID();

    INSERT INTO Tournament_Stage (tournament_id, stage_name, format)
    VALUES (v_tourn_id, 'Knockout', 'Bo5 Single Elimination');
    SET v_stage_id = LAST_INSERT_ID();

    INSERT INTO Team (team_name, team_tag, region) VALUES ('__T17 Alpha', '__T17A', 'LCK');
    SET v_teamA_id = LAST_INSERT_ID();
    INSERT INTO Team (team_name, team_tag, region) VALUES ('__T17 Beta', '__T17B', 'LPL');
    SET v_teamB_id = LAST_INSERT_ID();
    INSERT INTO Team (team_name, team_tag, region) VALUES ('__T17 Gamma', '__T17C', 'LEC');
    SET v_teamC_id = LAST_INSERT_ID();

    -- 10 synthetic players (5 for Team A, 5 for Team B)
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_A_TOP', 'TOP'); SET v_p1_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_A_JNG', 'JNG'); SET v_p2_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_A_MID', 'MID'); SET v_p3_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_A_BOT', 'BOT'); SET v_p4_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_A_SUP', 'SUP'); SET v_p5_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_B_TOP', 'TOP'); SET v_p6_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_B_JNG', 'JNG'); SET v_p7_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_B_MID', 'MID'); SET v_p8_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_B_BOT', 'BOT'); SET v_p9_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T17_B_SUP', 'SUP'); SET v_p10_id = LAST_INSERT_ID();

    INSERT INTO Roster (tournament_id, team_id, player_id, assigned_role, is_starter) VALUES
        (v_tourn_id, v_teamA_id, v_p1_id,  'TOP', TRUE),
        (v_tourn_id, v_teamA_id, v_p2_id,  'JNG', TRUE),
        (v_tourn_id, v_teamA_id, v_p3_id,  'MID', TRUE),
        (v_tourn_id, v_teamA_id, v_p4_id,  'BOT', TRUE),
        (v_tourn_id, v_teamA_id, v_p5_id,  'SUP', TRUE),
        (v_tourn_id, v_teamB_id, v_p6_id,  'TOP', TRUE),
        (v_tourn_id, v_teamB_id, v_p7_id,  'JNG', TRUE),
        (v_tourn_id, v_teamB_id, v_p8_id,  'MID', TRUE),
        (v_tourn_id, v_teamB_id, v_p9_id,  'BOT', TRUE),
        (v_tourn_id, v_teamB_id, v_p10_id, 'SUP', TRUE);

    -- 12 synthetic champions (1..10 for picks, 11..12 for bans)
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C01', 'Fighter',  'AD');    SET v_c1_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C02', 'Fighter',  'AD');    SET v_c2_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C03', 'Mage',     'AP');    SET v_c3_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C04', 'Marksman', 'AD');    SET v_c4_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C05', 'Support',  'AP');    SET v_c5_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C06', 'Tank',     'AP');    SET v_c6_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C07', 'Assassin', 'AD');    SET v_c7_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C08', 'Mage',     'AP');    SET v_c8_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C09', 'Marksman', 'AD');    SET v_c9_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C10', 'Support',  'MIXED'); SET v_c10_id = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C11', 'Mage',     'AP');    SET v_c11_id = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T17_C12', 'Fighter',  'TRUE');  SET v_c12_id = LAST_INSERT_ID();

    -- Active IN_PROGRESS Bo5 series + baseline Game 1 (COMPLETED)
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_stage_id, 'Test QF', v_teamA_id, v_teamB_id, 5, 'IN_PROGRESS', NULL, '2099-10-20');
    SET v_series_id = LAST_INSERT_ID();

    INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
    VALUES (v_series_id, 1, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', 1800, '2099-10-20 12:00:00');
    SET v_game1_id = LAST_INSERT_ID();

    INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
    VALUES (v_game1_id, 1, v_teamA_id, v_c11_id);

    INSERT INTO Player_Game_Stats (
        game_id, player_id, team_id, champion_id, position,
        kills, deaths, assists, gold_earned, minion_kills, monster_kills, damage_to_champions, vision_score
    ) VALUES (
        v_game1_id, v_p1_id, v_teamA_id, v_c1_id, 'TOP',
        4, 1, 6, 13500, 240, 12, 21000, 34
    );

    -- =================================================================
    -- SECTION 2A: PRIMARY KEY (PK) CONSTRAINT TESTS
    -- =================================================================

    -- T2.1: Duplicate composite PK on Roster
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Roster (tournament_id, team_id, player_id, assigned_role, is_starter)
        VALUES (v_tourn_id, v_teamA_id, v_p1_id, 'TOP', TRUE);
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2A. PK Constraints', 'T2.1', 'Reject duplicate PK on Roster (tournament_id, team_id, player_id)',
            'Error 1062 (Duplicate key)', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.2: Duplicate composite PK on Game_Ban
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
        VALUES (v_game1_id, 1, v_teamB_id, v_c12_id);
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2A. PK Constraints', 'T2.2', 'Reject duplicate PK on Game_Ban (game_id, ban_turn)',
            'Error 1062 (Duplicate key)', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.3: Duplicate composite PK on Player_Game_Stats
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
        VALUES (v_game1_id, v_p1_id, v_teamA_id, v_c2_id, 'JNG');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2A. PK Constraints', 'T2.3', 'Reject duplicate PK on Player_Game_Stats (game_id, player_id)',
            'Error 1062 (Duplicate key)', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- =================================================================
    -- SECTION 2B: UNIQUE CONSTRAINT TESTS
    -- =================================================================

    -- T2.4: uq_user_username
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO System_User (username, password_hash, role)
        VALUES ('__t17_admin', '$2b$12$anotherHashValue0000000000000000000000000000000000000', 'ADMIN');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.4', 'uq_user_username: reject duplicate System_User.username',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.5: uq_tournament_year
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Tournament (name, year, host_region, patch_version, draft_mode)
        VALUES ('__T17 Dup Year', 2099, 'TEST', '99.2', 'FEARLESS');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.5', 'uq_tournament_year: reject duplicate Tournament.year',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.6: uq_stage_tournament_name
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Tournament_Stage (tournament_id, stage_name, format)
        VALUES (v_tourn_id, 'Knockout', 'Duplicate Stage');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.6', 'uq_stage_tournament_name: reject duplicate stage in same tournament',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.7: uq_team_tag
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Team (team_name, team_tag, region)
        VALUES ('__T17 Dup Tag Org', '__T17A', 'LCS');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.7', 'uq_team_tag: reject duplicate Team.team_tag',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.8: uq_champion_name
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Champion (champion_name, primary_class, damage_type)
        VALUES ('__T17_C01', 'Mage', 'AP');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.8', 'uq_champion_name: reject duplicate Champion.champion_name',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.9: uq_roster_tournament_player (player on 2 different teams in same tournament)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Roster (tournament_id, team_id, player_id, assigned_role, is_starter)
        VALUES (v_tourn_id, v_teamB_id, v_p1_id, 'TOP', FALSE);
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.9', 'uq_roster_tournament_player: reject player on two teams in same tournament',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.10: uq_game_series_number
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_series_id, 1, v_teamB_id, v_teamA_id, v_teamB_id, 'COMPLETED', 1900, '2099-10-20 13:00:00');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.10', 'uq_game_series_number: reject duplicate game_number in same series',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.11: uq_ban_game_champion (duplicate ban of same champion in same game)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
        VALUES (v_game1_id, 2, v_teamB_id, v_c11_id);
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.11', 'uq_ban_game_champion: reject duplicate champion ban in same game',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.12: uq_pgs_game_champion (duplicate champion pick in same game)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
        VALUES (v_game1_id, v_p6_id, v_teamB_id, v_c1_id, 'TOP');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.12', 'uq_pgs_game_champion: reject duplicate champion pick in same game',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- T2.13: uq_pgs_game_team_pos (two TOP laners on same team in same game)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
        VALUES (v_game1_id, v_p2_id, v_teamA_id, v_c2_id, 'TOP');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2B. UNIQUE Constraints', 'T2.13', 'uq_pgs_game_team_pos: reject duplicate lane position for same team in game',
            'Error 1062', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1062, 'PASS', 'FAIL'));

    -- =================================================================
    -- SECTION 2C: FOREIGN KEY (FK) REFERENTIAL INTEGRITY TESTS
    -- =================================================================

    -- T2.14: fk_stage_tournament
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Tournament_Stage (tournament_id, stage_name, format)
        VALUES (-999, 'Play-In', 'Bo3');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2C. FK Integrity', 'T2.14', 'fk_stage_tournament: reject non-existent tournament_id',
            'Error 1452', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1452, 'PASS', 'FAIL'));

    -- T2.15: fk_roster_player
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Roster (tournament_id, team_id, player_id, assigned_role, is_starter)
        VALUES (v_tourn_id, v_teamA_id, -999, 'TOP', FALSE);
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2C. FK Integrity', 'T2.15', 'fk_roster_player: reject non-existent player_id in Roster',
            'Error 1452', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1452, 'PASS', 'FAIL'));

    -- T2.16: fk_series_team1
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
        VALUES (v_stage_id, 'Bad FK Series', -999, v_teamB_id, 3, 'SCHEDULED', NULL, '2099-10-21');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2C. FK Integrity', 'T2.16', 'fk_series_team1: reject non-existent team1_id in Match_Series',
            'Error 1452', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1452, 'PASS', 'FAIL'));

    -- T2.17: fk_game_series
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (-999, 1, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', 1800, '2099-10-21 12:00:00');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2C. FK Integrity', 'T2.17', 'fk_game_series: reject non-existent series_id in Game',
            'Error 1452 (or trigger 1644)', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno IN (1452, 1644), 'PASS', 'FAIL'));

    -- T2.18: fk_ban_champion
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
        VALUES (v_game1_id, 3, v_teamA_id, -999);
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2C. FK Integrity', 'T2.18', 'fk_ban_champion: reject non-existent champion_id in Game_Ban',
            'Error 1452', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1452, 'PASS', 'FAIL'));

    -- T2.19: fk_pgs_champion (using valid rostered player + non-existent champion_id)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
        VALUES (v_game1_id, v_p2_id, v_teamA_id, -999, 'JNG');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2C. FK Integrity', 'T2.19', 'fk_pgs_champion: reject non-existent champion_id in Player_Game_Stats',
            'Error 1452', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1452, 'PASS', 'FAIL'));

    -- T2.20: ON DELETE RESTRICT on Team
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        DELETE FROM Team WHERE team_id = v_teamA_id;
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2C. FK Integrity', 'T2.20', 'ON DELETE RESTRICT: reject deleting referenced Team',
            'Error 1451', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Deleted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1451, 'PASS', 'FAIL'));

    -- T2.21: ON DELETE CASCADE from Game -> Game_Ban & Player_Game_Stats
    INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
    VALUES (v_series_id, 5, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', 1500, '2099-10-20 16:00:00');
    SET v_game_del_id = LAST_INSERT_ID();

    INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
    VALUES (v_game_del_id, 1, v_teamA_id, v_c12_id);
    INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
    VALUES (v_game_del_id, v_p1_id, v_teamA_id, v_c1_id, 'TOP');

    DELETE FROM Game WHERE game_id = v_game_del_id;

    SELECT COUNT(*) INTO v_cnt  FROM Game_Ban          WHERE game_id = v_game_del_id;
    SELECT COUNT(*) INTO v_cnt2 FROM Player_Game_Stats WHERE game_id = v_game_del_id;

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2C. FK Integrity', 'T2.21', 'ON DELETE CASCADE: deleting Game removes child Game_Ban & Player_Game_Stats',
            '0 bans, 0 PGS rows', CONCAT(v_cnt, ' bans, ', v_cnt2, ' PGS rows'),
            IF(v_cnt = 0 AND v_cnt2 = 0, 'PASS', 'FAIL'));

    -- =================================================================
    -- SECTION 2D: CHECK CONSTRAINTS & ENUM / DOMAIN TESTS
    -- =================================================================

    -- T2.22: chk_tournament_year
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Tournament (name, year, host_region, patch_version, draft_mode)
        VALUES ('__T17 Invalid Year', 2005, 'TEST', '1.0', 'STANDARD');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.22', 'chk_tournament_year: reject year = 2005 (outside 2011-2100)',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.23: chk_series_best_of
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
        VALUES (v_stage_id, 'Bad Bo2', v_teamA_id, v_teamB_id, 2, 'SCHEDULED', NULL, '2099-10-22');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.23', 'chk_series_best_of: reject best_of = 2 (must be 1, 3, or 5)',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.24: chk_series_distinct_teams
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
        VALUES (v_stage_id, 'Mirror Series', v_teamA_id, v_teamA_id, 3, 'SCHEDULED', NULL, '2099-10-22');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.24', 'chk_series_distinct_teams: reject team1_id = team2_id',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.25: chk_series_winner_valid
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
        VALUES (v_stage_id, 'Wrong Winner', v_teamA_id, v_teamB_id, 3, 'COMPLETED', v_teamC_id, '2099-10-22');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.25', 'chk_series_winner_valid: reject winner_id not in (team1_id, team2_id)',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.26: chk_series_winner_status (COMPLETED with NULL winner_id)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
        VALUES (v_stage_id, 'Completed No Winner', v_teamA_id, v_teamB_id, 3, 'COMPLETED', NULL, '2099-10-22');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.26', 'chk_series_winner_status: reject COMPLETED series with NULL winner_id',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.27: chk_series_winner_status (SCHEDULED with non-NULL winner_id)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
        VALUES (v_stage_id, 'Scheduled With Winner', v_teamA_id, v_teamB_id, 3, 'SCHEDULED', v_teamA_id, '2099-10-22');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.27', 'chk_series_winner_status: reject SCHEDULED series with non-NULL winner_id',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.28: chk_game_distinct_teams (blue_team_id <> red_team_id)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_series_id, 2, v_teamA_id, v_teamA_id, v_teamA_id, 'COMPLETED', 1800, '2099-10-20 13:00:00');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.28', 'chk_game_distinct_teams: reject blue_team_id = red_team_id',
            'Error 3819 (or trigger 1644)', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno IN (3819, 1644), 'PASS', 'FAIL'));

    -- T2.29: chk_game_number (outside 1..5)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_series_id, 6, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', 1800, '2099-10-20 13:00:00');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.29', 'chk_game_number: reject game_number = 6 (outside 1-5)',
            'Error 3819 (or trigger 1644)', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno IN (3819, 1644), 'PASS', 'FAIL'));

    -- T2.30: chk_game_duration (negative duration)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_series_id, 2, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', -10, '2099-10-20 13:00:00');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.30', 'chk_game_duration: reject negative duration_sec (-10)',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.31: chk_game_winner_valid (winner not playing in game)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_series_id, 2, v_teamA_id, v_teamB_id, v_teamC_id, 'COMPLETED', 1800, '2099-10-20 13:00:00');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.31', 'chk_game_winner_valid: reject winner_id not in (blue_team_id, red_team_id)',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.32: chk_game_winner_status (REMAKE with non-NULL winner_id)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_series_id, 2, v_teamA_id, v_teamB_id, v_teamA_id, 'REMAKE', 180, '2099-10-20 13:00:00');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.32', 'chk_game_winner_status: reject REMAKE game with non-NULL winner_id',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.33: chk_game_winner_status (COMPLETED with NULL winner_id)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_series_id, 2, v_teamA_id, v_teamB_id, NULL, 'COMPLETED', 1800, '2099-10-20 13:00:00');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.33', 'chk_game_winner_status: reject COMPLETED game with NULL winner_id',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.34: chk_ban_turn (outside 1..10)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
        VALUES (v_game1_id, 11, v_teamB_id, v_c12_id);
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.34', 'chk_ban_turn: reject ban_turn = 11 (outside 1-10)',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.35: chk_pgs_kills (negative box-score stat)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position, kills)
        VALUES (v_game1_id, v_p2_id, v_teamA_id, v_c2_id, 'JNG', -1);
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.35', 'chk_pgs_kills: reject negative kills (-1) in Player_Game_Stats',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T2.36: ENUM domain validation (Player.primary_role)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Player (ign, primary_role) VALUES ('__T17_BAD_ROLE', 'COACH');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2D. CHECK & Domain', 'T2.36', 'ENUM domain: reject invalid primary_role ("COACH") on Player',
            'Error 1265', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1265, 'PASS', 'FAIL'));

    -- =================================================================
    -- SECTION 3: EDGE-CASE VERIFICATION (REMAKE, WALKOVER, CANCELLED)
    -- =================================================================

    -- Remove baseline Game 1 so Tournament 2099 starts with 0 completed games for clean edge-case assertions
    DELETE FROM Game WHERE game_id = v_game1_id;

    -- 3.1 Insert a valid REMAKE game (winner_id IS NULL) + telemetry rows
    INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
    VALUES (v_series_id, 2, v_teamA_id, v_teamB_id, NULL, 'REMAKE', 180, '2099-10-20 14:00:00');
    SET v_game_rmk_id = LAST_INSERT_ID();

    -- Attempt to attach Player_Game_Stats to the REMAKE game (wrapped in case a trigger forbids PGS on REMAKE)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION BEGIN END;
        INSERT INTO Player_Game_Stats (
            game_id, player_id, team_id, champion_id, position,
            kills, deaths, assists, gold_earned, minion_kills, monster_kills, damage_to_champions, vision_score
        ) VALUES
            (v_game_rmk_id, v_p1_id, v_teamA_id, v_c1_id, 'TOP', 1, 0, 0, 2000, 20, 0, 1500, 5),
            (v_game_rmk_id, v_p2_id, v_teamA_id, v_c2_id, 'JNG', 0, 0, 1, 1800, 10, 8, 900, 4),
            (v_game_rmk_id, v_p6_id, v_teamB_id, v_c6_id, 'TOP', 0, 1, 0, 1600, 18, 0, 1100, 3);
    END;

    -- T3.1: REMAKE excluded from v_champion_pos_stats
    SELECT COUNT(*) INTO v_cnt
    FROM v_champion_pos_stats
    WHERE tournament_id = v_tourn_id;

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. Edge Cases', 'T3.1', 'REMAKE game excluded from v_champion_pos_stats',
            '0 rows for 2099', CONCAT(v_cnt, ' rows returned'),
            IF(v_cnt = 0, 'PASS', 'FAIL'));

    -- T3.2: REMAKE excluded from v_champion_synergy & v_lane_matchups
    SELECT COUNT(*) INTO v_cnt  FROM v_champion_synergy WHERE tournament_id = v_tourn_id;
    SELECT COUNT(*) INTO v_cnt2 FROM v_lane_matchups    WHERE tournament_id = v_tourn_id;

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. Edge Cases', 'T3.2', 'REMAKE game excluded from v_champion_synergy & v_lane_matchups',
            '0 synergy, 0 matchup rows', CONCAT(v_cnt, ' synergy, ', v_cnt2, ' matchup rows'),
            IF(v_cnt = 0 AND v_cnt2 = 0, 'PASS', 'FAIL'));

    -- T3.3: REMAKE excluded from v_team_standings game counts
    SELECT COALESCE(SUM(games_played), 0) INTO v_games_played
    FROM v_team_standings
    WHERE tournament_id = v_tourn_id;

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. Edge Cases', 'T3.3', 'REMAKE game excluded from v_team_standings games_played',
            '0 games_played', CONCAT(v_games_played, ' games_played'),
            IF(v_games_played = 0, 'PASS', 'FAIL'));

    -- T3.4: WALKOVER without winner_id rejected
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
        VALUES (v_stage_id, 'Invalid Walkover', v_teamA_id, v_teamB_id, 3, 'WALKOVER', NULL, '2099-10-23');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. Edge Cases', 'T3.4', 'WALKOVER series with NULL winner_id rejected by chk_series_winner_status',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T3.5: Valid WALKOVER series assigns series win/loss in v_team_standings with 0 games
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_stage_id, 'Valid Walkover', v_teamA_id, v_teamB_id, 3, 'WALKOVER', v_teamA_id, '2099-10-23');

    SELECT series_played, series_wins, series_losses, games_played
      INTO v_series_played, v_series_wins, v_series_losses, v_games_played
    FROM v_team_standings
    WHERE tournament_id = v_tourn_id AND team_id = v_teamA_id;

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. Edge Cases', 'T3.5', 'Valid WALKOVER credits winner in v_team_standings (1 series W, 0 games)',
            '1 played / 1 W / 0 L / 0 games',
            CONCAT(v_series_played, ' played / ', v_series_wins, ' W / ', v_series_losses, ' L / ', v_games_played, ' games'),
            IF(v_series_played = 1 AND v_series_wins = 1 AND v_series_losses = 0 AND v_games_played = 0, 'PASS', 'FAIL'));

    -- T3.6: CANCELLED series with non-NULL winner_id rejected
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
        VALUES (v_stage_id, 'Invalid Cancelled', v_teamA_id, v_teamB_id, 3, 'CANCELLED', v_teamA_id, '2099-10-24');
    END;
    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. Edge Cases', 'T3.6', 'CANCELLED series with non-NULL winner_id rejected by chk_series_winner_status',
            'Error 3819', IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 120)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 3819, 'PASS', 'FAIL'));

    -- T3.7: Valid CANCELLED series excluded from v_team_standings
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_stage_id, 'Valid Cancelled', v_teamA_id, v_teamB_id, 3, 'CANCELLED', NULL, '2099-10-24');

    SELECT series_played, series_wins, series_losses
      INTO v_series_played, v_series_wins, v_series_losses
    FROM v_team_standings
    WHERE tournament_id = v_tourn_id AND team_id = v_teamB_id;

    INSERT INTO tmp_t17_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. Edge Cases', 'T3.7', 'Valid CANCELLED series excluded from v_team_standings (still 1 series from Walkover)',
            '1 played / 0 W / 1 L',
            CONCAT(v_series_played, ' played / ', v_series_wins, ' W / ', v_series_losses, ' L'),
            IF(v_series_played = 1 AND v_series_wins = 0 AND v_series_losses = 1, 'PASS', 'FAIL'));

    -- Roll back all synthetic Tournament 2099 data & audit entries
    ROLLBACK;
    SET @app_user_id = NULL;
END$$

DELIMITER ;

-- =====================================================================
-- EXECUTE SUITE & DISPLAY DOCUMENTED TEST LOG
-- =====================================================================
CALL sp_run_task17_constraint_tests();

SELECT
    test_num    AS `#`,
    section     AS `Section`,
    test_id     AS `ID`,
    test_name   AS `Test Case`,
    expected    AS `Expected`,
    actual      AS `Actual`,
    status      AS `Result`
FROM tmp_t17_results
ORDER BY test_num;

SELECT
    COUNT(*)                                                AS total_tests,
    SUM(status = 'PASS')                                    AS passed,
    SUM(status = 'FAIL')                                    AS failed,
    CONCAT(ROUND(100.0 * SUM(status = 'PASS') / COUNT(*), 1), '%') AS pass_rate
FROM tmp_t17_results;

-- Clean up temporary runner objects
DROP TEMPORARY TABLE IF EXISTS tmp_t17_results;
DROP PROCEDURE IF EXISTS sp_run_task17_constraint_tests;