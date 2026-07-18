-- ============================================================
-- MLB Home-Field Advantage
-- PostgreSQL rebuild of a Python/Excel-based analysis using
-- Retrosheet game logs (2000-2025, excluding 2020) and the
-- Lahman Database.
--
-- Metric: Home Win% - Road Win%, per team
-- ============================================================


-- ============================================================
-- STEP 1: Raw Data Load (raw_games)
-- ============================================================
-- Retrosheet game logs are delimited text files with no header
-- row, 161 fields per game. Only the fields needed for this
-- metric are meaningfully named; the remainder are box-score
-- detail loaded as generic placeholder columns to preserve
-- exact column alignment with the source file.

CREATE TABLE raw_games (
    game_date               VARCHAR(8),
    game_number             VARCHAR(1),
    day_of_week             VARCHAR(3),
    visiting_team            VARCHAR(3),
    visiting_league           VARCHAR(2),
    visiting_game_number        INTEGER,
    home_team               VARCHAR(3),
    home_league              VARCHAR(2),
    home_game_number           INTEGER,
    visiting_score            INTEGER,
    home_score              INTEGER,
    game_length_outs           INTEGER,
    day_night               VARCHAR(1),
    completion_info            VARCHAR(50),
    field_15 VARCHAR, field_16 VARCHAR, field_17 VARCHAR, field_18 VARCHAR,
    field_19 VARCHAR, field_20 VARCHAR, field_21 VARCHAR, field_22 VARCHAR,
    field_23 VARCHAR, field_24 VARCHAR, field_25 VARCHAR, field_26 VARCHAR,
    field_27 VARCHAR, field_28 VARCHAR, field_29 VARCHAR, field_30 VARCHAR,
    field_31 VARCHAR, field_32 VARCHAR, field_33 VARCHAR, field_34 VARCHAR,
    field_35 VARCHAR, field_36 VARCHAR, field_37 VARCHAR, field_38 VARCHAR,
    field_39 VARCHAR, field_40 VARCHAR, field_41 VARCHAR, field_42 VARCHAR,
    field_43 VARCHAR, field_44 VARCHAR, field_45 VARCHAR, field_46 VARCHAR,
    field_47 VARCHAR, field_48 VARCHAR, field_49 VARCHAR, field_50 VARCHAR,
    field_51 VARCHAR, field_52 VARCHAR, field_53 VARCHAR, field_54 VARCHAR,
    field_55 VARCHAR, field_56 VARCHAR, field_57 VARCHAR, field_58 VARCHAR,
    field_59 VARCHAR, field_60 VARCHAR, field_61 VARCHAR, field_62 VARCHAR,
    field_63 VARCHAR, field_64 VARCHAR, field_65 VARCHAR, field_66 VARCHAR,
    field_67 VARCHAR, field_68 VARCHAR, field_69 VARCHAR, field_70 VARCHAR,
    field_71 VARCHAR, field_72 VARCHAR, field_73 VARCHAR, field_74 VARCHAR,
    field_75 VARCHAR, field_76 VARCHAR, field_77 VARCHAR, field_78 VARCHAR,
    field_79 VARCHAR, field_80 VARCHAR, field_81 VARCHAR, field_82 VARCHAR,
    field_83 VARCHAR, field_84 VARCHAR, field_85 VARCHAR, field_86 VARCHAR,
    field_87 VARCHAR, field_88 VARCHAR, field_89 VARCHAR, field_90 VARCHAR,
    field_91 VARCHAR, field_92 VARCHAR, field_93 VARCHAR, field_94 VARCHAR,
    field_95 VARCHAR, field_96 VARCHAR, field_97 VARCHAR, field_98 VARCHAR,
    field_99 VARCHAR, field_100 VARCHAR, field_101 VARCHAR, field_102 VARCHAR,
    field_103 VARCHAR, field_104 VARCHAR, field_105 VARCHAR, field_106 VARCHAR,
    field_107 VARCHAR, field_108 VARCHAR, field_109 VARCHAR, field_110 VARCHAR,
    field_111 VARCHAR, field_112 VARCHAR, field_113 VARCHAR, field_114 VARCHAR,
    field_115 VARCHAR, field_116 VARCHAR, field_117 VARCHAR, field_118 VARCHAR,
    field_119 VARCHAR, field_120 VARCHAR, field_121 VARCHAR, field_122 VARCHAR,
    field_123 VARCHAR, field_124 VARCHAR, field_125 VARCHAR, field_126 VARCHAR,
    field_127 VARCHAR, field_128 VARCHAR, field_129 VARCHAR, field_130 VARCHAR,
    field_131 VARCHAR, field_132 VARCHAR, field_133 VARCHAR, field_134 VARCHAR,
    field_135 VARCHAR, field_136 VARCHAR, field_137 VARCHAR, field_138 VARCHAR,
    field_139 VARCHAR, field_140 VARCHAR, field_141 VARCHAR, field_142 VARCHAR,
    field_143 VARCHAR, field_144 VARCHAR, field_145 VARCHAR, field_146 VARCHAR,
    field_147 VARCHAR, field_148 VARCHAR, field_149 VARCHAR, field_150 VARCHAR,
    field_151 VARCHAR, field_152 VARCHAR, field_153 VARCHAR, field_154 VARCHAR,
    field_155 VARCHAR, field_156 VARCHAR, field_157 VARCHAR, field_158 VARCHAR,
    field_159 VARCHAR, field_160 VARCHAR, field_161 VARCHAR
);

-- Load: season files (GL2000.TXT ... GL2025.TXT, excluding GL2020.TXT)
-- concatenated into a single CSV and loaded via pgAdmin4's Import/Export
-- tool (Header: No, since the source file has no header row).

-- Validation
SELECT COUNT(*) FROM raw_games;                                                  -- expect 60,736
SELECT COUNT(*) FROM raw_games WHERE home_team IS NULL OR visiting_team IS NULL; -- expect 0
SELECT COUNT(*) FROM raw_games WHERE home_score = visiting_score;                -- expect 6 (suspended/protested games)


-- ============================================================
-- STEP 2: Franchise Identity Reference (franchise_lineage)
-- ============================================================
-- Documents franchises that changed team codes within the
-- 2000-2025 window. This table is a reference/lookup only --
-- it does not merge or collapse stats for these franchises.
-- MON/WAS, FLO/MIA, and OAK/ATH are kept as separate team
-- identities throughout this pipeline, matching the grain of
-- the original Excel/LinkedIn analysis.

CREATE TABLE franchise_lineage (
    old_code            VARCHAR(3),
    new_code            VARCHAR(3),
    transition_year        INTEGER,
    transition_type        VARCHAR(30)
);

INSERT INTO franchise_lineage (old_code, new_code, transition_year, transition_type)
VALUES
    ('MON', 'WAS', 2005, 'relocation'),
    ('FLO', 'MIA', 2012, 'rebrand'),
    ('OAK', 'ATH', 2025, 'relocation');


-- ============================================================
-- STEP 3: Home/Road Reshape (team_games)
-- ============================================================
-- Each game produces two rows -- one from the home team's
-- perspective, one from the away team's -- via UNION ALL.
-- park_id (Retrosheet field 17) is carried forward here for
-- use in Phase 2's ballpark-attribute join.

CREATE TABLE team_games AS
SELECT
    game_date,
    home_team AS team,
    home_score AS team_score,
    visiting_team AS opponent,
    visiting_score AS opponent_score,
    'H' AS home_away,
    CASE WHEN home_score > visiting_score THEN 1 ELSE 0 END AS win,
    field_17 AS park_id
FROM raw_games
UNION ALL
SELECT
    game_date,
    visiting_team AS team,
    visiting_score AS team_score,
    home_team AS opponent,
    home_score AS opponent_score,
    'R' AS home_away,
    CASE WHEN visiting_score > home_score THEN 1 ELSE 0 END AS win,
    field_17 AS park_id
FROM raw_games;

-- Validation
SELECT COUNT(*) FROM team_games;                       -- expect 121,472 (exactly 2x raw_games)
SELECT COUNT(*) FROM team_games WHERE home_away = 'H'; -- expect 60,736
SELECT COUNT(*) FROM team_games WHERE home_away = 'R'; -- expect 60,736


-- ============================================================
-- STEP 4: Home/Road Win Percentage by Team (team_home_road_wp)
-- ============================================================
-- Career-level (2000-2025) aggregation of home and road win
-- percentage per team. Home Field Advantage = home_wp - road_wp.
-- NULLIF guards against divide-by-zero for any team with zero
-- home or road games in the window.

CREATE TABLE team_home_road_wp AS
SELECT
    team,
    SUM(CASE WHEN home_away = 'H' THEN 1 ELSE 0 END) AS home_games,
    SUM(CASE WHEN home_away = 'H' THEN win ELSE 0 END) AS home_wins,
    CAST(SUM(CASE WHEN home_away = 'H' THEN win ELSE 0 END) AS FLOAT)
        / NULLIF(SUM(CASE WHEN home_away = 'H' THEN 1 ELSE 0 END), 0) AS home_wp,
    SUM(CASE WHEN home_away = 'R' THEN 1 ELSE 0 END) AS road_games,
    SUM(CASE WHEN home_away = 'R' THEN win ELSE 0 END) AS road_wins,
    CAST(SUM(CASE WHEN home_away = 'R' THEN win ELSE 0 END) AS FLOAT)
        / NULLIF(SUM(CASE WHEN home_away = 'R' THEN 1 ELSE 0 END), 0) AS road_wp
FROM team_games
GROUP BY team;

-- Final output: home field advantage per team, ranked descending
SELECT
    team,
    home_games,
    home_wp,
    road_games,
    road_wp,
    (home_wp - road_wp) AS home_field_advantage
FROM team_home_road_wp
ORDER BY home_field_advantage DESC;

-- Validation against original Excel output: Colorado anchor check
-- Expect home_field_advantage ~ +0.154
SELECT
    team, home_games, home_wp, road_games, road_wp,
    (home_wp - road_wp) AS home_field_advantage
FROM team_home_road_wp
WHERE team = 'COL';

-- Validation: season-level check (Houston Astros, 2023), confirms
-- the same aggregation logic works filtered to a single season by
-- exploiting game_date's fixed YYYYMMDD string format
SELECT
    team,
    SUM(CASE WHEN home_away = 'H' THEN 1 ELSE 0 END) AS home_games,
    SUM(CASE WHEN home_away = 'H' THEN win ELSE 0 END) AS home_wins,
    CAST(SUM(CASE WHEN home_away = 'H' THEN win ELSE 0 END) AS FLOAT)
        / NULLIF(SUM(CASE WHEN home_away = 'H' THEN 1 ELSE 0 END), 0) AS home_wp,
    SUM(CASE WHEN home_away = 'R' THEN 1 ELSE 0 END) AS road_games,
    SUM(CASE WHEN home_away = 'R' THEN win ELSE 0 END) AS road_wins,
    CAST(SUM(CASE WHEN home_away = 'R' THEN win ELSE 0 END) AS FLOAT)
        / NULLIF(SUM(CASE WHEN home_away = 'R' THEN 1 ELSE 0 END), 0) AS road_wp
FROM team_games
WHERE team = 'HOU'
  AND game_date LIKE '2023%'
GROUP BY team;
