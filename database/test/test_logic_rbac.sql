-- =============================================================================
-- COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
-- Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
-- Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
-- File: database/tests/test_logic_rbac.sql
-- Activity 3, Task 18: Stored Procedure, Trigger & RBAC Security Validation
-- Target DBMS: MySQL 8.0+ (InnoDB, utf8mb4)
--
-- Usage (CLI or MySQL Workbench):
--   mysql -u root -p poro_worlds < database/tests/test_logic_rbac.sql
--
-- Notes:
--   1. Runs non-destructively: uses isolated synthetic Tournaments 2097 (STANDARD)
--      and 2098 (FEARLESS) and cleans up all synthetic rows + test Audit_Log entries
--      before and after execution (and on any unexpected error).
--   2. Uses ENGINE=MEMORY for the temporary results table so test logs survive
--      stored-procedure rollbacks.
--   3. Includes automated RBAC privilege assertions against mysql.* grant tables,
--      SHOW GRANTS output, and ready-to-run live poro_viewer_app denial commands.
-- =============================================================================

USE poro_worlds;

ROLLBACK;

SET NAMES utf8mb4;
SET @old_sql_safe_updates = @@SQL_SAFE_UPDATES;
SET SESSION SQL_SAFE_UPDATES = 0;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

DROP TEMPORARY TABLE IF EXISTS tmp_t18_results;
CREATE TEMPORARY TABLE tmp_t18_results (
    test_num    INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    section     VARCHAR(36)  NOT NULL,
    test_id     VARCHAR(16)  NOT NULL,
    test_name   VARCHAR(130) NOT NULL,
    expected    VARCHAR(80)  NOT NULL,
    actual      VARCHAR(160) NOT NULL,
    status      ENUM('PASS', 'FAIL') NOT NULL
) ENGINE=MEMORY DEFAULT CHARSET=utf8mb4;

DROP PROCEDURE IF EXISTS sp_t18_cleanup;
DROP PROCEDURE IF EXISTS sp_run_task18_logic_rbac_tests;

DELIMITER $$

-- -----------------------------------------------------------------------------
-- Helper: Idempotent cleanup of all synthetic Task 18 fixtures & audit logs
-- -----------------------------------------------------------------------------
CREATE PROCEDURE sp_t18_cleanup()
BEGIN
    SET @app_user_id = 'test_runner_task18';

    DELETE g FROM Game g
    JOIN Match_Series ms ON ms.series_id = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id = ms.stage_id
    JOIN Tournament t ON t.tournament_id = ts.tournament_id
    WHERE t.year IN (2097, 2098);

    DELETE ms FROM Match_Series ms
    JOIN Tournament_Stage ts ON ts.stage_id = ms.stage_id
    JOIN Tournament t ON t.tournament_id = ts.tournament_id
    WHERE t.year IN (2097, 2098);

    DELETE r FROM Roster r
    JOIN Tournament t ON t.tournament_id = r.tournament_id
    WHERE t.year IN (2097, 2098);

    DELETE ts FROM Tournament_Stage ts
    JOIN Tournament t ON t.tournament_id = ts.tournament_id
    WHERE t.year IN (2097, 2098);

    DELETE FROM Tournament WHERE year IN (2097, 2098);
    DELETE FROM Player WHERE ign LIKE '__T18_%';
    DELETE FROM Team WHERE team_tag IN ('__T18A', '__T18B', '__T18C');
    DELETE FROM Champion WHERE champion_name LIKE '__T18_%';

    -- Purge audit rows created by our test actors (including those from cleanup above)
    DELETE FROM Audit_Log
    WHERE changed_by IN ('__t18_admin_actor', 'test_runner_task18')
       OR (changed_by = CURRENT_USER() AND JSON_UNQUOTE(JSON_EXTRACT(details, '$.series_round')) LIKE '__T18_%');

    SET @app_user_id = NULL;
END$$

-- -----------------------------------------------------------------------------
-- Main Runner: Task 18 Stored Procedure, Trigger & RBAC Validation Suite
-- -----------------------------------------------------------------------------
CREATE PROCEDURE sp_run_task18_logic_rbac_tests()
BEGIN
    -- Diagnostic variables
    DECLARE v_failed    BOOLEAN DEFAULT FALSE;
    DECLARE v_errno     INT DEFAULT 0;
    DECLARE v_sqlstate  VARCHAR(10) DEFAULT '';
    DECLARE v_msg       VARCHAR(255) DEFAULT '';

    -- Verification counters & status holders
    DECLARE v_cnt       INT DEFAULT 0;
    DECLARE v_cnt2      INT DEFAULT 0;
    DECLARE v_cnt3      INT DEFAULT 0;
    DECLARE v_cnt4      INT DEFAULT 0;
    DECLARE v_status    VARCHAR(20) DEFAULT NULL;
    DECLARE v_winner    INT DEFAULT NULL;
    DECLARE v_out_gid   INT DEFAULT NULL;
    DECLARE v_actor     VARCHAR(100) DEFAULT NULL;

    -- Fixture IDs
    DECLARE v_t2097_id      INT DEFAULT NULL; -- STANDARD draft
    DECLARE v_t2098_id      INT DEFAULT NULL; -- FEARLESS draft
    DECLARE v_st2097_id     INT DEFAULT NULL;
    DECLARE v_st2098_id     INT DEFAULT NULL;
    DECLARE v_teamA_id      INT DEFAULT NULL;
    DECLARE v_teamB_id      INT DEFAULT NULL;
    DECLARE v_teamC_id      INT DEFAULT NULL;

    -- 10 rostered players + 1 sub + 1 unrostered outsider
    DECLARE v_p1_id  INT DEFAULT NULL;
    DECLARE v_p2_id  INT DEFAULT NULL;
    DECLARE v_p3_id  INT DEFAULT NULL;
    DECLARE v_p4_id  INT DEFAULT NULL;
    DECLARE v_p5_id  INT DEFAULT NULL;
    DECLARE v_p6_id  INT DEFAULT NULL;
    DECLARE v_p7_id  INT DEFAULT NULL;
    DECLARE v_p8_id  INT DEFAULT NULL;
    DECLARE v_p9_id  INT DEFAULT NULL;
    DECLARE v_p10_id INT DEFAULT NULL;
    DECLARE v_psub_id INT DEFAULT NULL;
    DECLARE v_pout_id INT DEFAULT NULL;

    -- 12 synthetic champions (C01..C10 picks, C11..C12 bans)
    DECLARE v_c1_id  INT DEFAULT NULL;
    DECLARE v_c2_id  INT DEFAULT NULL;
    DECLARE v_c3_id  INT DEFAULT NULL;
    DECLARE v_c4_id  INT DEFAULT NULL;
    DECLARE v_c5_id  INT DEFAULT NULL;
    DECLARE v_c6_id  INT DEFAULT NULL;
    DECLARE v_c7_id  INT DEFAULT NULL;
    DECLARE v_c8_id  INT DEFAULT NULL;
    DECLARE v_c9_id  INT DEFAULT NULL;
    DECLARE v_c10_id INT DEFAULT NULL;
    DECLARE v_c11_id INT DEFAULT NULL;
    DECLARE v_c12_id INT DEFAULT NULL;

    -- Series & Game IDs
    DECLARE v_s_atom_id     INT DEFAULT NULL;
    DECLARE v_s_bo1_id      INT DEFAULT NULL;
    DECLARE v_s_bo3_id      INT DEFAULT NULL;
    DECLARE v_s_bo5_id      INT DEFAULT NULL;
    DECLARE v_s_walk_id     INT DEFAULT NULL;
    DECLARE v_s_fear_id     INT DEFAULT NULL;
    DECLARE v_s_audit_id    INT DEFAULT NULL;
    DECLARE v_g_fear1_id    INT DEFAULT NULL;
    DECLARE v_g_fear2_id    INT DEFAULT NULL;
    DECLARE v_g_audit_id    INT DEFAULT NULL;

    -- Reusable JSON payloads
    DECLARE v_bans_valid    JSON;
    DECLARE v_stats_valid   JSON;
    DECLARE v_stats_bad_cnt JSON;
    DECLARE v_stats_bad_ros JSON;
    DECLARE v_stats_bad_pos JSON;

    -- Safety net: clean up synthetic fixtures if an unexpected error escapes
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        CALL sp_t18_cleanup();
        RESIGNAL;
    END;

    -- Clean any leftover synthetic data from a prior interrupted run
    CALL sp_t18_cleanup();

    SET @app_user_id = 'test_runner_task18';

    -- =========================================================================
    -- SETUP ISOLATED SYNTHETIC FIXTURES (Tournaments 2097 STANDARD, 2098 FEARLESS)
    -- =========================================================================
    INSERT INTO Tournament (name, year, host_region, patch_version, draft_mode)
    VALUES ('__T18 Standard 2097', 2097, 'TEST', '97.1', 'STANDARD');
    SET v_t2097_id = LAST_INSERT_ID();

    INSERT INTO Tournament (name, year, host_region, patch_version, draft_mode)
    VALUES ('__T18 Fearless 2098', 2098, 'TEST', '98.1', 'FEARLESS');
    SET v_t2098_id = LAST_INSERT_ID();

    INSERT INTO Tournament_Stage (tournament_id, stage_name, format)
    VALUES (v_t2097_id, 'Knockout', 'Test Stage Standard');
    SET v_st2097_id = LAST_INSERT_ID();

    INSERT INTO Tournament_Stage (tournament_id, stage_name, format)
    VALUES (v_t2098_id, 'Knockout', 'Test Stage Fearless');
    SET v_st2098_id = LAST_INSERT_ID();

    INSERT INTO Team (team_name, team_tag, region) VALUES ('__T18 Alpha', '__T18A', 'LCK');
    SET v_teamA_id = LAST_INSERT_ID();
    INSERT INTO Team (team_name, team_tag, region) VALUES ('__T18 Beta', '__T18B', 'LPL');
    SET v_teamB_id = LAST_INSERT_ID();
    INSERT INTO Team (team_name, team_tag, region) VALUES ('__T18 Gamma', '__T18C', 'LEC');
    SET v_teamC_id = LAST_INSERT_ID();

    INSERT INTO Player (ign, primary_role) VALUES ('__T18_A_TOP', 'TOP'); SET v_p1_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_A_JNG', 'JNG'); SET v_p2_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_A_MID', 'MID'); SET v_p3_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_A_BOT', 'BOT'); SET v_p4_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_A_SUP', 'SUP'); SET v_p5_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_B_TOP', 'TOP'); SET v_p6_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_B_JNG', 'JNG'); SET v_p7_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_B_MID', 'MID'); SET v_p8_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_B_BOT', 'BOT'); SET v_p9_id   = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_B_SUP', 'SUP'); SET v_p10_id  = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_A_SUB', 'TOP'); SET v_psub_id = LAST_INSERT_ID();
    INSERT INTO Player (ign, primary_role) VALUES ('__T18_OUT',   'MID'); SET v_pout_id = LAST_INSERT_ID();

    -- Register 10 starters in BOTH 2097 and 2098 (leave v_psub_id & v_pout_id unrostered initially)
    INSERT INTO Roster (tournament_id, team_id, player_id, assigned_role, is_starter) VALUES
        (v_t2097_id, v_teamA_id, v_p1_id,  'TOP', TRUE),
        (v_t2097_id, v_teamA_id, v_p2_id,  'JNG', TRUE),
        (v_t2097_id, v_teamA_id, v_p3_id,  'MID', TRUE),
        (v_t2097_id, v_teamA_id, v_p4_id,  'BOT', TRUE),
        (v_t2097_id, v_teamA_id, v_p5_id,  'SUP', TRUE),
        (v_t2097_id, v_teamB_id, v_p6_id,  'TOP', TRUE),
        (v_t2097_id, v_teamB_id, v_p7_id,  'JNG', TRUE),
        (v_t2097_id, v_teamB_id, v_p8_id,  'MID', TRUE),
        (v_t2097_id, v_teamB_id, v_p9_id,  'BOT', TRUE),
        (v_t2097_id, v_teamB_id, v_p10_id, 'SUP', TRUE),
        (v_t2098_id, v_teamA_id, v_p1_id,  'TOP', TRUE),
        (v_t2098_id, v_teamA_id, v_p2_id,  'JNG', TRUE),
        (v_t2098_id, v_teamA_id, v_p3_id,  'MID', TRUE),
        (v_t2098_id, v_teamA_id, v_p4_id,  'BOT', TRUE),
        (v_t2098_id, v_teamA_id, v_p5_id,  'SUP', TRUE),
        (v_t2098_id, v_teamB_id, v_p6_id,  'TOP', TRUE),
        (v_t2098_id, v_teamB_id, v_p7_id,  'JNG', TRUE),
        (v_t2098_id, v_teamB_id, v_p8_id,  'MID', TRUE),
        (v_t2098_id, v_teamB_id, v_p9_id,  'BOT', TRUE),
        (v_t2098_id, v_teamB_id, v_p10_id, 'SUP', TRUE);

    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C01', 'Fighter',  'AD');    SET v_c1_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C02', 'Fighter',  'AD');    SET v_c2_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C03', 'Mage',     'AP');    SET v_c3_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C04', 'Marksman', 'AD');    SET v_c4_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C05', 'Support',  'AP');    SET v_c5_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C06', 'Tank',     'AP');    SET v_c6_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C07', 'Assassin', 'AD');    SET v_c7_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C08', 'Mage',     'AP');    SET v_c8_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C09', 'Marksman', 'AD');    SET v_c9_id  = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C10', 'Support',  'MIXED'); SET v_c10_id = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C11', 'Mage',     'AP');    SET v_c11_id = LAST_INSERT_ID();
    INSERT INTO Champion (champion_name, primary_class, damage_type) VALUES ('__T18_C12', 'Fighter',  'TRUE');  SET v_c12_id = LAST_INSERT_ID();

    -- Build reusable JSON payloads
    SET v_bans_valid = JSON_ARRAY(
        JSON_OBJECT('ban_turn', 1, 'team_id', v_teamA_id, 'champion_id', v_c11_id),
        JSON_OBJECT('ban_turn', 2, 'team_id', v_teamB_id, 'champion_id', v_c12_id)
    );

    SET v_stats_valid = JSON_ARRAY(
        JSON_OBJECT('player_id', v_p1_id,  'team_id', v_teamA_id, 'champion_id', v_c1_id,  'position', 'TOP', 'kills', 4, 'deaths', 1, 'assists', 5, 'gold_earned', 13000, 'minion_kills', 240, 'monster_kills', 8,  'damage_to_champions', 21000, 'vision_score', 30),
        JSON_OBJECT('player_id', v_p2_id,  'team_id', v_teamA_id, 'champion_id', v_c2_id,  'position', 'JNG', 'kills', 3, 'deaths', 2, 'assists', 9, 'gold_earned', 11500, 'minion_kills', 30,  'monster_kills', 180,'damage_to_champions', 15000, 'vision_score', 42),
        JSON_OBJECT('player_id', v_p3_id,  'team_id', v_teamA_id, 'champion_id', v_c3_id,  'position', 'MID', 'kills', 6, 'deaths', 1, 'assists', 7, 'gold_earned', 14200, 'minion_kills', 265, 'monster_kills', 10, 'damage_to_champions', 28000, 'vision_score', 28),
        JSON_OBJECT('player_id', v_p4_id,  'team_id', v_teamA_id, 'champion_id', v_c4_id,  'position', 'BOT', 'kills', 5, 'deaths', 0, 'assists', 6, 'gold_earned', 15000, 'minion_kills', 290, 'monster_kills', 12, 'damage_to_champions', 26000, 'vision_score', 25),
        JSON_OBJECT('player_id', v_p5_id,  'team_id', v_teamA_id, 'champion_id', v_c5_id,  'position', 'SUP', 'kills', 0, 'deaths', 2, 'assists', 14,'gold_earned', 8200,  'minion_kills', 35,  'monster_kills', 0,  'damage_to_champions', 7500,  'vision_score', 78),
        JSON_OBJECT('player_id', v_p6_id,  'team_id', v_teamB_id, 'champion_id', v_c6_id,  'position', 'TOP', 'kills', 1, 'deaths', 4, 'assists', 2, 'gold_earned', 10200, 'minion_kills', 210, 'monster_kills', 4,  'damage_to_champions', 14000, 'vision_score', 24),
        JSON_OBJECT('player_id', v_p7_id,  'team_id', v_teamB_id, 'champion_id', v_c7_id,  'position', 'JNG', 'kills', 2, 'deaths', 4, 'assists', 3, 'gold_earned', 9800,  'minion_kills', 25,  'monster_kills', 155,'damage_to_champions', 11000, 'vision_score', 36),
        JSON_OBJECT('player_id', v_p8_id,  'team_id', v_teamB_id, 'champion_id', v_c8_id,  'position', 'MID', 'kills', 2, 'deaths', 3, 'assists', 2, 'gold_earned', 11000, 'minion_kills', 235, 'monster_kills', 6,  'damage_to_champions', 18000, 'vision_score', 22),
        JSON_OBJECT('player_id', v_p9_id,  'team_id', v_teamB_id, 'champion_id', v_c9_id,  'position', 'BOT', 'kills', 1, 'deaths', 4, 'assists', 3, 'gold_earned', 11400, 'minion_kills', 250, 'monster_kills', 4,  'damage_to_champions', 17500, 'vision_score', 20),
        JSON_OBJECT('player_id', v_p10_id, 'team_id', v_teamB_id, 'champion_id', v_c10_id, 'position', 'SUP', 'kills', 0, 'deaths', 3, 'assists', 5, 'gold_earned', 7100,  'minion_kills', 28,  'monster_kills', 0,  'damage_to_champions', 6000,  'vision_score', 65)
    );

    -- Invalid payload: only 2 players instead of 10
    SET v_stats_bad_cnt = JSON_ARRAY(
        JSON_OBJECT('player_id', v_p1_id, 'team_id', v_teamA_id, 'champion_id', v_c1_id, 'position', 'TOP'),
        JSON_OBJECT('player_id', v_p6_id, 'team_id', v_teamB_id, 'champion_id', v_c6_id, 'position', 'TOP')
    );

    -- Invalid payload: 10 rows, but 10th player is unrostered outsider (fails mid-transaction after Game & Game_Ban insert)
    SET v_stats_bad_ros = JSON_SET(v_stats_valid, '$[9].player_id', v_pout_id);

    -- Invalid payload: 10 rows, but Team A has two TOP players and zero SUP
    SET v_stats_bad_pos = JSON_SET(v_stats_valid, '$[4].position', 'TOP');

    -- =========================================================================
    -- SECTION 1: STORED PROCEDURE ATOMICITY & AUTO-COMPLETION (Bo1, Bo3, Bo5)
    -- =========================================================================

    -- L1.1: sp_record_game_result rejects COMPLETED game with != 10 players
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_st2097_id, '__T18_Atomicity', v_teamA_id, v_teamB_id, 3, 'SCHEDULED', NULL, '2097-10-01');
    SET v_s_atom_id = LAST_INSERT_ID();

    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0; SET v_out_gid = NULL;
        CALL sp_record_game_result(
            v_s_atom_id, 1, v_teamA_id, v_teamB_id, v_teamA_id,
            'COMPLETED', 1800, '2097-10-01 12:00:00', v_bans_valid, v_stats_bad_cnt, v_out_gid
        );
    END;
    SELECT COUNT(*) INTO v_cnt FROM Game WHERE series_id = v_s_atom_id;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('1. Stored Procedures', 'L1.1', 'sp_record_game_result rejects COMPLETED game with 2 players (not 10)',
            'Error 1644 & 0 Game rows',
            IF(v_failed, CONCAT('Error ', v_errno, ', ', v_cnt, ' Game rows'), CONCAT('Succeeded (UNEXPECTED), ', v_cnt, ' rows')),
            IF(v_failed AND v_errno = 1644 AND v_cnt = 0, 'PASS', 'FAIL'));

    -- L1.2: ACID rollback atomicity (Game + Game_Ban rolled back when 10th PGS row fails roster trigger)
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0; SET v_out_gid = NULL;
        CALL sp_record_game_result(
            v_s_atom_id, 1, v_teamA_id, v_teamB_id, v_teamA_id,
            'COMPLETED', 1800, '2097-10-01 12:30:00', v_bans_valid, v_stats_bad_ros, v_out_gid
        );
    END;
    SELECT COUNT(*) INTO v_cnt FROM Game WHERE series_id = v_s_atom_id;
    SELECT COUNT(*) INTO v_cnt2 FROM Game_Ban gb JOIN Game g ON g.game_id = gb.game_id WHERE g.series_id = v_s_atom_id;
    SELECT COUNT(*) INTO v_cnt3 FROM Player_Game_Stats pgs JOIN Game g ON g.game_id = pgs.game_id WHERE g.series_id = v_s_atom_id;
    SELECT status INTO v_status FROM Match_Series WHERE series_id = v_s_atom_id;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('1. Stored Procedures', 'L1.2', 'sp_record_game_result rolls back Game, Bans & Stats atomically on trigger error',
            'Err 1644; 0/0/0 rows; SCHEDULED',
            CONCAT('Err ', v_errno, '; ', v_cnt, '/', v_cnt2, '/', v_cnt3, ' rows; ', v_status),
            IF(v_failed AND v_errno = 1644 AND v_cnt = 0 AND v_cnt2 = 0 AND v_cnt3 = 0 AND v_status = 'SCHEDULED', 'PASS', 'FAIL'));

    -- L1.3: Invalid role counts (2 TOPs on Team A) rejected & rolled back atomically
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0; SET v_out_gid = NULL;
        CALL sp_record_game_result(
            v_s_atom_id, 1, v_teamA_id, v_teamB_id, v_teamA_id,
            'COMPLETED', 1800, '2097-10-01 13:00:00', v_bans_valid, v_stats_bad_pos, v_out_gid
        );
    END;
    SELECT COUNT(*) INTO v_cnt FROM Game WHERE series_id = v_s_atom_id;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('1. Stored Procedures', 'L1.3', 'sp_record_game_result blocks invalid role counts (2 TOPs) & rolls back',
            'Error 1062 & 0 Game rows',
            CONCAT('Error ', v_errno, ', ', v_cnt, ' Game rows'),
            IF(v_failed AND v_errno = 1062 AND v_cnt = 0, 'PASS', 'FAIL'));

    -- L1.4: Bo1 automatic Match_Series completion (1 win = CEIL(1/2))
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_st2097_id, '__T18_Bo1', v_teamA_id, v_teamB_id, 1, 'SCHEDULED', NULL, '2097-10-02');
    SET v_s_bo1_id = LAST_INSERT_ID();

    CALL sp_record_game_result(
        v_s_bo1_id, 1, v_teamA_id, v_teamB_id, v_teamA_id,
        'COMPLETED', 1850, '2097-10-02 12:00:00', v_bans_valid, v_stats_valid, v_out_gid
    );
    SELECT status, winner_id INTO v_status, v_winner FROM Match_Series WHERE series_id = v_s_bo1_id;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('1. Stored Procedures', 'L1.4', 'Bo1 auto-completion: 1 win sets Match_Series to COMPLETED + winner_id',
            CONCAT('COMPLETED, winner=', v_teamA_id),
            CONCAT(v_status, ', winner=', COALESCE(v_winner, 'NULL')),
            IF(v_status = 'COMPLETED' AND v_winner = v_teamA_id, 'PASS', 'FAIL'));

    -- L1.5: Bo3 progression (REMAKE ignored, 1-0 stays IN_PROGRESS, 2-0 auto-completes)
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_st2097_id, '__T18_Bo3', v_teamA_id, v_teamB_id, 3, 'SCHEDULED', NULL, '2097-10-03');
    SET v_s_bo3_id = LAST_INSERT_ID();

    -- G1: REMAKE -> must stay IN_PROGRESS, winner NULL
    CALL sp_record_game_result(
        v_s_bo3_id, 1, v_teamA_id, v_teamB_id, NULL,
        'REMAKE', 180, '2097-10-03 12:00:00', JSON_ARRAY(), JSON_ARRAY(), v_out_gid
    );
    SELECT status, winner_id INTO v_status, v_winner FROM Match_Series WHERE series_id = v_s_bo3_id;
    SET v_cnt = IF(v_status = 'IN_PROGRESS' AND v_winner IS NULL, 1, 0);

    -- G2: Team A wins (1-0) -> must stay IN_PROGRESS, winner NULL
    CALL sp_record_game_result(
        v_s_bo3_id, 2, v_teamA_id, v_teamB_id, v_teamA_id,
        'COMPLETED', 1900, '2097-10-03 13:00:00', v_bans_valid, v_stats_valid, v_out_gid
    );
    SELECT status, winner_id INTO v_status, v_winner FROM Match_Series WHERE series_id = v_s_bo3_id;
    SET v_cnt2 = IF(v_status = 'IN_PROGRESS' AND v_winner IS NULL, 1, 0);

    -- G3: Team A wins (2-0 = CEIL(3/2)) -> must auto-complete
    CALL sp_record_game_result(
        v_s_bo3_id, 3, v_teamB_id, v_teamA_id, v_teamA_id,
        'COMPLETED', 1950, '2097-10-03 14:00:00', v_bans_valid, v_stats_valid, v_out_gid
    );
    SELECT status, winner_id INTO v_status, v_winner FROM Match_Series WHERE series_id = v_s_bo3_id;
    SET v_cnt3 = IF(v_status = 'COMPLETED' AND v_winner = v_teamA_id, 1, 0);

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('1. Stored Procedures', 'L1.5', 'Bo3 lifecycle: REMAKE excluded, 1-0 IN_PROGRESS, 2-0 auto-COMPLETED',
            '3/3 checkpoints passed',
            CONCAT((v_cnt + v_cnt2 + v_cnt3), '/3 checkpoints (final=', v_status, ')'),
            IF(v_cnt = 1 AND v_cnt2 = 1 AND v_cnt3 = 1, 'PASS', 'FAIL'));

    -- L1.6: Bo5 progression (2-0 stays IN_PROGRESS, 3-0 = CEIL(5/2) auto-completes)
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_st2097_id, '__T18_Bo5', v_teamA_id, v_teamB_id, 5, 'SCHEDULED', NULL, '2097-10-04');
    SET v_s_bo5_id = LAST_INSERT_ID();

    CALL sp_record_game_result(v_s_bo5_id, 1, v_teamA_id, v_teamB_id, v_teamB_id, 'COMPLETED', 1800, '2097-10-04 12:00:00', v_bans_valid, v_stats_valid, v_out_gid);
    CALL sp_record_game_result(v_s_bo5_id, 2, v_teamB_id, v_teamA_id, v_teamB_id, 'COMPLETED', 1820, '2097-10-04 13:00:00', v_bans_valid, v_stats_valid, v_out_gid);
    SELECT status, winner_id INTO v_status, v_winner FROM Match_Series WHERE series_id = v_s_bo5_id;
    SET v_cnt = IF(v_status = 'IN_PROGRESS' AND v_winner IS NULL, 1, 0);

    CALL sp_record_game_result(v_s_bo5_id, 3, v_teamA_id, v_teamB_id, v_teamB_id, 'COMPLETED', 1840, '2097-10-04 14:00:00', v_bans_valid, v_stats_valid, v_out_gid);
    SELECT status, winner_id INTO v_status, v_winner FROM Match_Series WHERE series_id = v_s_bo5_id;
    SET v_cnt2 = IF(v_status = 'COMPLETED' AND v_winner = v_teamB_id, 1, 0);

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('1. Stored Procedures', 'L1.6', 'Bo5 lifecycle: 2-0 stays IN_PROGRESS, 3-0 auto-COMPLETED (Team B)',
            '2/2 checkpoints passed',
            CONCAT((v_cnt + v_cnt2), '/2 checkpoints (final=', v_status, ', winner=', COALESCE(v_winner, 'NULL'), ')'),
            IF(v_cnt = 1 AND v_cnt2 = 1, 'PASS', 'FAIL'));

    -- L1.7: sp_add_roster_entry blocks duplicate starter in same role, allows substitute
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        CALL sp_add_roster_entry(v_t2097_id, v_teamA_id, v_psub_id, 'TOP', TRUE);
    END;
    SET v_cnt = IF(v_failed AND v_errno = 1644, 1, 0);

    CALL sp_add_roster_entry(v_t2097_id, v_teamA_id, v_psub_id, 'TOP', FALSE);
    SELECT COUNT(*) INTO v_cnt2 FROM Roster
    WHERE tournament_id = v_t2097_id AND team_id = v_teamA_id AND player_id = v_psub_id AND is_starter = FALSE;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('1. Stored Procedures', 'L1.7', 'sp_add_roster_entry blocks duplicate starter, accepts substitute',
            'Err 1644 for dup starter; sub inserted',
            CONCAT('dup_starter_err=', v_errno, ', sub_rows=', v_cnt2),
            IF(v_cnt = 1 AND v_cnt2 = 1, 'PASS', 'FAIL'));

    -- L1.8: sp_update_match_series_status sets WALKOVER & blocks subsequent edits
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_st2097_id, '__T18_Walkover', v_teamA_id, v_teamB_id, 3, 'SCHEDULED', NULL, '2097-10-05');
    SET v_s_walk_id = LAST_INSERT_ID();

    CALL sp_update_match_series_status(v_s_walk_id, 'WALKOVER', v_teamA_id);
    SELECT status, winner_id INTO v_status, v_winner FROM Match_Series WHERE series_id = v_s_walk_id;
    SET v_cnt = IF(v_status = 'WALKOVER' AND v_winner = v_teamA_id, 1, 0);

    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        CALL sp_update_match_series_status(v_s_walk_id, 'CANCELLED', NULL);
    END;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('1. Stored Procedures', 'L1.8', 'sp_update_match_series_status applies WALKOVER & blocks later edits',
            'WALKOVER set; 2nd edit Err 1644',
            CONCAT('walkover_ok=', v_cnt, ', 2nd_edit_err=', v_errno),
            IF(v_cnt = 1 AND v_failed AND v_errno = 1644, 'PASS', 'FAIL'));

    -- =========================================================================
    -- SECTION 2: VALIDATION TRIGGERS & AUDIT_LOG ATTRIBUTION
    -- =========================================================================

    -- Setup Fearless Draft Bo3 series (2098) with Game 1 (COMPLETED) and Game 2 (COMPLETED)
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_st2098_id, '__T18_Fearless', v_teamA_id, v_teamB_id, 3, 'IN_PROGRESS', NULL, '2098-10-10');
    SET v_s_fear_id = LAST_INSERT_ID();

    INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
    VALUES (v_s_fear_id, 1, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', 1800, '2098-10-10 12:00:00');
    SET v_g_fear1_id = LAST_INSERT_ID();

    INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
    VALUES (v_g_fear1_id, 1, v_teamA_id, v_c11_id);

    INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
    VALUES (v_g_fear1_id, v_p1_id, v_teamA_id, v_c1_id, 'TOP');

    -- L2.1: trg_pgs_bi_validate blocks non-roster player
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
        VALUES (v_g_fear1_id, v_pout_id, v_teamA_id, v_c3_id, 'MID');
    END;
    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.1', 'trg_pgs_bi_validate: reject non-roster player in Player_Game_Stats',
            'Error 1644 (Roster eligibility)',
            IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 110)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1644, 'PASS', 'FAIL'));

    -- L2.2: trg_pgs_bi_validate blocks picking an already banned champion
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
        VALUES (v_g_fear1_id, v_p2_id, v_teamA_id, v_c11_id, 'JNG');
    END;
    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.2', 'trg_pgs_bi_validate: reject picking a champion already banned in same game',
            'Error 1644 (Draft conflict)',
            IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 110)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1644, 'PASS', 'FAIL'));

    -- L2.3: trg_game_ban_bi_validate blocks banning an already picked champion
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
        VALUES (v_g_fear1_id, 2, v_teamB_id, v_c1_id);
    END;
    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.3', 'trg_game_ban_bi_validate: reject banning a champion already picked in same game',
            'Error 1644 (Draft conflict)',
            IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 110)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1644, 'PASS', 'FAIL'));

    -- L2.4: trg_pgs_bi_validate enforces Fearless Draft (blocks repeat pick in Game 2 of 2098 FEARLESS series)
    INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
    VALUES (v_s_fear_id, 2, v_teamB_id, v_teamA_id, v_teamB_id, 'COMPLETED', 1900, '2098-10-10 13:00:00');
    SET v_g_fear2_id = LAST_INSERT_ID();

    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        -- C1 was already picked in Game 1 of this FEARLESS series
        INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position)
        VALUES (v_g_fear2_id, v_p6_id, v_teamB_id, v_c1_id, 'TOP');
    END;
    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.4', 'trg_pgs_bi_validate: Fearless Draft blocks repeat champion pick in Game 2',
            'Error 1644 (Fearless violation)',
            IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 110)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1644, 'PASS', 'FAIL'));

    -- L2.5: trg_series_bu_validate blocks modifying an already COMPLETED Match_Series
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        UPDATE Match_Series
           SET status = 'IN_PROGRESS', winner_id = NULL
         WHERE series_id = v_s_bo1_id;
    END;
    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.5', 'trg_series_bu_validate: block editing finalized COMPLETED Match_Series',
            'Error 1644 (Finalized series)',
            IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 110)), 'Updated (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1644, 'PASS', 'FAIL'));

    -- L2.6: trg_game_bi_validate blocks adding a Game to a finalized Match_Series
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_s_bo3_id, 4, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', 1800, '2097-10-03 15:00:00');
    END;
    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.6', 'trg_game_bi_validate: block inserting Game into finalized Match_Series',
            'Error 1644 (Finalized series)',
            IF(v_failed, CONCAT('Error ', v_errno, ': ', LEFT(v_msg, 110)), 'Inserted (UNEXPECTED)'),
            IF(v_failed AND v_errno = 1644, 'PASS', 'FAIL'));

    -- L2.7: trg_game_bi_validate blocks game_number > best_of & non-series team
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_s_fear_id, 4, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', 1800, '2098-10-10 15:00:00');
    END;
    SET v_cnt = IF(v_failed AND v_errno = 1644, 1, 0);

    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_sqlstate = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            SET v_failed = TRUE;
        END;
        SET v_failed = FALSE; SET v_errno = 0;
        INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
        VALUES (v_s_fear_id, 3, v_teamA_id, v_teamC_id, v_teamA_id, 'COMPLETED', 1800, '2098-10-10 15:00:00');
    END;
    SET v_cnt2 = IF(v_failed AND v_errno = 1644, 1, 0);

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.7', 'trg_game_bi_validate: block game_number > best_of and non-series team',
            '2/2 rejections (Err 1644)',
            CONCAT((v_cnt + v_cnt2), '/2 rejections'),
            IF(v_cnt = 1 AND v_cnt2 = 1, 'PASS', 'FAIL'));

    -- L2.8: Audit_Log records @app_user_id accurately across Match_Series, Game, Roster, PGS
    SET @app_user_id = '__t18_admin_actor';

    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_st2097_id, '__T18_AuditSeries', v_teamA_id, v_teamB_id, 3, 'IN_PROGRESS', NULL, '2097-10-06');
    SET v_s_audit_id = LAST_INSERT_ID();

    INSERT INTO Game (series_id, game_number, blue_team_id, red_team_id, winner_id, status, duration_sec, played_at)
    VALUES (v_s_audit_id, 1, v_teamA_id, v_teamB_id, v_teamA_id, 'COMPLETED', 1750, '2097-10-06 12:00:00');
    SET v_g_audit_id = LAST_INSERT_ID();

    UPDATE Roster SET is_starter = FALSE
    WHERE tournament_id = v_t2097_id AND team_id = v_teamA_id AND player_id = v_p1_id;

    INSERT INTO Player_Game_Stats (game_id, player_id, team_id, champion_id, position, kills)
    VALUES (v_g_audit_id, v_p1_id, v_teamA_id, v_c1_id, 'TOP', 2);
    UPDATE Player_Game_Stats SET kills = 5 WHERE game_id = v_g_audit_id AND player_id = v_p1_id;

    SELECT COUNT(DISTINCT table_name) INTO v_cnt
    FROM Audit_Log
    WHERE changed_by = '__t18_admin_actor'
      AND table_name IN ('Match_Series', 'Game', 'Roster', 'Player_Game_Stats');

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.8', 'Audit_Log logs @app_user_id across Match_Series, Game, Roster & PGS',
            '4 audited tables',
            CONCAT(v_cnt, ' tables logged for __t18_admin_actor'),
            IF(v_cnt = 4, 'PASS', 'FAIL'));

    -- L2.9: Audit_Log falls back to CURRENT_USER() when @app_user_id IS NULL
    SET @app_user_id = NULL;
    INSERT INTO Match_Series (stage_id, series_round, team1_id, team2_id, best_of, status, winner_id, scheduled_date)
    VALUES (v_st2097_id, '__T18_FallbackAudit', v_teamA_id, v_teamB_id, 1, 'SCHEDULED', NULL, '2097-10-07');
    SET v_s_audit_id = LAST_INSERT_ID();

    SELECT changed_by INTO v_actor
    FROM Audit_Log
    WHERE table_name = 'Match_Series' AND record_id = CAST(v_s_audit_id AS CHAR(64)) AND action_type = 'INSERT'
    ORDER BY log_id DESC LIMIT 1;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('2. Triggers & Audit', 'L2.9', 'Audit_Log falls back to CURRENT_USER() when @app_user_id is NULL',
            CURRENT_USER(),
            COALESCE(v_actor, 'NULL'),
            IF(v_actor = CURRENT_USER(), 'PASS', 'FAIL'));

    -- =========================================================================
    -- SECTION 3: RBAC SECURITY ISOLATION (mysql.* GRANT CATALOG AUDIT)
    -- =========================================================================

    -- R3.1: Both roles & service accounts exist with default roles properly bound
    SELECT COUNT(*) INTO v_cnt
    FROM mysql.user
    WHERE (User = 'worlds_admin' AND Host = '%')
       OR (User = 'public_viewer' AND Host = '%')
       OR (User = 'poro_admin_app' AND Host = 'localhost')
       OR (User = 'poro_viewer_app' AND Host = 'localhost');

    SELECT COUNT(*) INTO v_cnt2
    FROM mysql.default_roles
    WHERE (USER = 'poro_admin_app'  AND HOST = 'localhost' AND DEFAULT_ROLE_USER = 'worlds_admin')
       OR (USER = 'poro_viewer_app' AND HOST = 'localhost' AND DEFAULT_ROLE_USER = 'public_viewer');

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. RBAC Security', 'R3.1', 'Roles (worlds_admin, public_viewer) & app accounts bound via DEFAULT ROLE',
            '4 principals, 2 default bindings',
            CONCAT(v_cnt, ' principals, ', v_cnt2, ' default bindings'),
            IF(v_cnt = 4 AND v_cnt2 = 2, 'PASS', 'FAIL'));

    -- R3.2: public_viewer has SELECT on 10 public tables + 4 views and ZERO write privileges
    SELECT COUNT(*) INTO v_cnt
    FROM mysql.tables_priv
    WHERE User = 'public_viewer'
      AND LOWER(Db) = 'poro_worlds'
      AND FIND_IN_SET('Select', Table_priv) > 0;

    SELECT COUNT(*) INTO v_cnt2
    FROM mysql.tables_priv
    WHERE User = 'public_viewer'
      AND LOWER(Db) = 'poro_worlds'
      AND (
          FIND_IN_SET('Insert', Table_priv) > 0
          OR FIND_IN_SET('Update', Table_priv) > 0
          OR FIND_IN_SET('Delete', Table_priv) > 0
      );

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. RBAC Security', 'R3.2', 'public_viewer: SELECT on 14 public tables/views & ZERO INSERT/UPDATE/DELETE',
            '14 SELECT grants, 0 write grants',
            CONCAT(v_cnt, ' SELECT grants, ', v_cnt2, ' write grants'),
            IF(v_cnt = 14 AND v_cnt2 = 0, 'PASS', 'FAIL'));

    -- R3.3: public_viewer has ZERO access to System_User, Audit_Log, and stored procedures
    SELECT COUNT(*) INTO v_cnt
    FROM mysql.tables_priv
    WHERE User IN ('public_viewer', 'poro_viewer_app')
      AND LOWER(Db) = 'poro_worlds'
      AND LOWER(Table_name) IN ('system_user', 'audit_log');

    SELECT COUNT(*) INTO v_cnt2
    FROM mysql.procs_priv
    WHERE User IN ('public_viewer', 'poro_viewer_app')
      AND LOWER(Db) = 'poro_worlds';

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. RBAC Security', 'R3.3', 'public_viewer denied System_User, Audit_Log & stored procedure EXECUTE',
            '0 sensitive table grants, 0 proc grants',
            CONCAT(v_cnt, ' sensitive grants, ', v_cnt2, ' proc grants'),
            IF(v_cnt = 0 AND v_cnt2 = 0, 'PASS', 'FAIL'));

    -- R3.4: worlds_admin has CRUD on 11 tables, SELECT on 4 views, EXECUTE on 3 procedures
    SELECT COUNT(*) INTO v_cnt
    FROM mysql.tables_priv
    WHERE User = 'worlds_admin'
      AND LOWER(Db) = 'poro_worlds'
      AND LOWER(Table_name) <> 'audit_log'
      AND FIND_IN_SET('Select', Table_priv) > 0
      AND FIND_IN_SET('Insert', Table_priv) > 0
      AND FIND_IN_SET('Update', Table_priv) > 0
      AND FIND_IN_SET('Delete', Table_priv) > 0;

    SELECT COUNT(*) INTO v_cnt2
    FROM mysql.procs_priv
    WHERE User = 'worlds_admin'
      AND LOWER(Db) = 'poro_worlds'
      AND FIND_IN_SET('Execute', Proc_priv) > 0;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. RBAC Security', 'R3.4', 'worlds_admin: full CRUD on 11 operational tables & EXECUTE on 3 procedures',
            '11 CRUD tables, 3 EXECUTE procs',
            CONCAT(v_cnt, ' CRUD tables, ', v_cnt2, ' EXECUTE procs'),
            IF(v_cnt = 11 AND v_cnt2 = 3, 'PASS', 'FAIL'));

    -- R3.5: worlds_admin is strictly APPEND-ONLY on Audit_Log (SELECT/INSERT only; NO UPDATE/DELETE)
    SELECT COUNT(*) INTO v_cnt
    FROM mysql.tables_priv
    WHERE User = 'worlds_admin'
      AND LOWER(Db) = 'poro_worlds'
      AND LOWER(Table_name) = 'audit_log'
      AND FIND_IN_SET('Select', Table_priv) > 0
      AND FIND_IN_SET('Insert', Table_priv) > 0
      AND FIND_IN_SET('Update', Table_priv) = 0
      AND FIND_IN_SET('Delete', Table_priv) = 0;

    INSERT INTO tmp_t18_results (section, test_id, test_name, expected, actual, status)
    VALUES ('3. RBAC Security', 'R3.5', 'worlds_admin: Audit_Log is strictly append-only (SELECT/INSERT, no UPDATE/DELETE)',
            '1 append-only grant row',
            CONCAT(v_cnt, ' matching append-only grant row'),
            IF(v_cnt = 1, 'PASS', 'FAIL'));

    -- Clean up all synthetic Task 18 fixtures & test Audit_Log entries
    CALL sp_t18_cleanup();
END$$

DELIMITER ;

-- =============================================================================
-- EXECUTE SUITE & DISPLAY DOCUMENTED TEST LOG
-- =============================================================================
CALL sp_run_task18_logic_rbac_tests();

SELECT
    test_num    AS `#`,
    section     AS `Section`,
    test_id     AS `ID`,
    test_name   AS `Test Case`,
    expected    AS `Expected`,
    actual      AS `Actual`,
    status      AS `Result`
FROM tmp_t18_results
ORDER BY test_num;

SELECT
    COUNT(*)                                                       AS total_tests,
    SUM(status = 'PASS')                                           AS passed,
    SUM(status = 'FAIL')                                           AS failed,
    CONCAT(ROUND(100.0 * SUM(status = 'PASS') / COUNT(*), 1), '%') AS pass_rate
FROM tmp_t18_results;

-- Effective grants snapshot for report & demo evidence
SHOW GRANTS FOR 'poro_viewer_app'@'localhost' USING 'public_viewer';
SHOW GRANTS FOR 'poro_admin_app'@'localhost'  USING 'worlds_admin';

-- Clean up temporary runner objects & restore session setting
DROP TEMPORARY TABLE IF EXISTS tmp_t18_results;
DROP PROCEDURE IF EXISTS sp_run_task18_logic_rbac_tests;
DROP PROCEDURE IF EXISTS sp_t18_cleanup;
SET SESSION SQL_SAFE_UPDATES = @old_sql_safe_updates;

-- =============================================================================
-- LIVE CONNECTION RBAC DENIAL COMMANDS (Run from terminal as poro_viewer_app)
-- Expected on every command below: ERROR 1142 (42000): ... command denied
-- =============================================================================
-- 1) Block reading System_User (password hashes):
--    mysql -u poro_viewer_app -pPoroViewer#2026! poro_worlds -e "SELECT * FROM System_User;"
--
-- 2) Block reading Audit_Log:
--    mysql -u poro_viewer_app -pPoroViewer#2026! poro_worlds -e "SELECT * FROM Audit_Log LIMIT 5;"
--
-- 3) Block INSERT / UPDATE / DELETE on public tables:
--    mysql -u poro_viewer_app -pPoroViewer#2026! poro_worlds -e "INSERT INTO Team (team_name, team_tag, region) VALUES ('Hack', 'HCK', 'LCK');"
--    mysql -u poro_viewer_app -pPoroViewer#2026! poro_worlds -e "UPDATE Team SET region = 'NA' WHERE team_id = 1;"
--    mysql -u poro_viewer_app -pPoroViewer#2026! poro_worlds -e "DELETE FROM Team WHERE team_id = 1;"
--
-- 4) Block EXECUTE on stored procedures:
--    mysql -u poro_viewer_app -pPoroViewer#2026! poro_worlds -e "CALL sp_update_match_series_status(1, 'CANCELLED', NULL);"
--
-- 5) Verify worlds_admin cannot tamper with Audit_Log (DELETE denied):
--    mysql -u poro_admin_app -pPoroAdmin#2026! poro_worlds -e "DELETE FROM Audit_Log LIMIT 1;"