# MLB Home-Field Advantage (SQL Rebuild)

A PostgreSQL rebuild of a Python/Excel-based MLB home-field advantage analysis, using raw Retrosheet game logs and the Lahman Database as source data. This project follows the same pipeline philosophy as [`cfb-sustained-win-rate`](https://github.com/patrickwconn/cfb-sustained-win-rate): build the metric from raw source data using CTEs and window functions, validating every stage against a known output.

Original analysis published on LinkedIn and visualized on https://public.tableau.com/app/profile/patrick.w.conn/viz/MLBHome-FieldAdvantage/MLBHomeAdvantage.

## Overview

Home-field advantage in baseball is commonly attributed to crowd effects, travel fatigue, and — in a few notable cases — physical park conditions (most famously Coors Field's altitude). This project measures it directly and simply: for each MLB franchise, compute **Home Win% − Road Win%** across the 2000–2025 seasons (2020 excluded due to the COVID-shortened, largely fan-less schedule, which distorts any "home advantage" signal built on crowd/travel effects).

The original version of this analysis was built in Python from Retrosheet game logs and the Lahman Database, with results validated by hand in Excel. This repo rebuilds the same metric end-to-end in SQL, with each pipeline stage validated against that original Excel output.

## Metric Definition

For each team:

```
Home Field Advantage = Home Win% − Road Win%
```

computed across all regular-season games from 2000–2025, excluding the 2020 season. A positive value indicates the team won a higher share of home games than road games over that window.

## Data Sources

- **Retrosheet Game Logs** (2000–2025, excluding 2020): one row per game, including date, home/away teams, scores, and park ID. Source: [retrosheet.org/gamelogs](https://www.retrosheet.org/gamelogs). Retrosheet's 161-field game log spec is documented at `retrosheet.org/gamelogs/glfields.txt`.
- **Lahman Database**: used for franchise reference data (`Teams.csv`, `TeamsFranchises.csv`), supporting franchise identity/lineage documentation.

> The information used here was obtained free of charge from and is copyrighted by Retrosheet. Interested parties may contact Retrosheet at "www.retrosheet.org".

## Franchise Identity Note

Three MLB franchises changed team codes within the 2000–2025 window:

| Old Code | New Code | Year | Type |
|---|---|---|---|
| MON (Montreal Expos) | WAS (Washington Nationals) | 2005 | Relocation |
| FLO (Florida Marlins) | MIA (Miami Marlins) | 2012 | Rebrand |
| OAK (Oakland Athletics) | ATH (Athletics, Sacramento) | 2025 | Relocation |

**Design decision:** matching the original Excel/LinkedIn analysis, these are kept as **separate team identities** in the final output rather than collapsed into a single franchise line — MON and WAS, FLO and MIA, and OAK and ATH are each their own row. A `franchise_lineage` reference table documents the relationships explicitly (old code, new code, transition year, transition type) without merging their underlying stats, satisfying the need to "handle" relocations as a deliberate, documented design choice rather than a silent data merge.

One consequence of this choice: `ATH` (Sacramento, 2025 only — roughly half a season of home games in a minor-league park) shows a small **negative** home-field advantage in isolation, purely due to sample size. The combined Oakland + Sacramento Athletics history remains positive, consistent with the original analysis's finding that all 30 current franchises show positive home-field advantage. This is noted here explicitly since it is the one deviation from that original claim once the data is split at this finer grain — and it's a legitimate illustration of how career-level aggregation smooths over short-sample noise that a single fragmented season can't.

Retaining `home_park_id` at the individual-game level (rather than only at the franchise level) also keeps this pipeline ready for Phase 2, where ballpark-specific attributes (altitude, dimensions, stadium type, capacity) need to join at the *stadium* level, not the franchise level — Olympic Stadium and Nationals Park are physically different parks despite being "the same franchise" under the identity collapse a simpler pipeline might have used.

## Pipeline Steps

### Step 1 — Raw Data Load (`raw_games`)

Retrosheet game logs are semicolon/comma-delimited text files with no header row and 161 fields per game, fixed by Retrosheet's published spec. Only ~14 of those fields are meaningfully named here (date, teams, scores, park ID, etc.); the remainder are box-score detail not needed for this metric and are loaded as generic placeholder columns to preserve exact column alignment with the source file.

```sql
CREATE TABLE raw_games (
    game_date             VARCHAR(8),
    game_number            VARCHAR(1),
    day_of_week            VARCHAR(3),
    visiting_team           VARCHAR(3),
    visiting_league          VARCHAR(2),
    visiting_game_number       INTEGER,
    home_team              VARCHAR(3),
    home_league             VARCHAR(2),
    home_game_number          INTEGER,
    visiting_score           INTEGER,
    home_score             INTEGER,
    game_length_outs          INTEGER,
    day_night              VARCHAR(1),
    completion_info           VARCHAR(50),
    field_15 VARCHAR, -- ... field_161 VARCHAR (147 generic placeholder columns,
                       -- see full DDL in repo; unused fields include linescores,
                       -- pitcher/umpire IDs, attendance, etc.)
);
```

Season files (`GL2000.TXT` ... `GL2025.TXT`, excluding `GL2020.TXT`) were concatenated into a single CSV and loaded via pgAdmin4's Import/Export GUI tool.

**Validation:**
```sql
SELECT COUNT(*) FROM raw_games;                                                  -- 60,736
SELECT COUNT(*) FROM raw_games WHERE home_team IS NULL OR visiting_team IS NULL; -- 0
SELECT COUNT(*) FROM raw_games WHERE home_score = visiting_score;                -- 6 (suspended/protested games)
```
Row count matched the source file's line count exactly. Team columns are fully populated, and the small number of tied results is consistent with rare suspended or protested games in MLB's historical record.

### Step 2 — Franchise Identity Reference (`franchise_lineage`)

```sql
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
```

This table is a reference/lookup only — it documents the relationships between historical and current team codes without merging or collapsing any stats. See the Franchise Identity Note above for the full reasoning.

### Step 3 — Home/Road Reshape (`team_games`)

Each game produces two rows — one from the home team's perspective, one from the away team's — via `UNION ALL`, mirroring the reshape pattern used in `cfb-sustained-win-rate`.

```sql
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
```

`park_id` is carried forward here (Retrosheet field 17) even though it's unused until Phase 2 — this keeps the ballpark join point ready without needing to re-derive it later.

**Validation:**
```sql
SELECT COUNT(*) FROM team_games;                       -- 121,472 (exactly 2x raw_games)
SELECT COUNT(*) FROM team_games WHERE home_away = 'H'; -- 60,736
SELECT COUNT(*) FROM team_games WHERE home_away = 'R'; -- 60,736
```
Exact 2x row count and even home/road split confirm the reshape didn't drop or duplicate any games.

### Step 4 — Home/Road Win Percentage by Team (`team_home_road_wp`)

Career-level (2000–2025) aggregation of home and road win percentage per team, with the home-field advantage metric derived as their difference.

```sql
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
```

`NULLIF` guards against a divide-by-zero error for any team with zero home or road games in the window (not expected here, but defensive practice).

The same aggregation logic works at the season level by adding a `WHERE game_date LIKE '2023%'`-style filter (exploiting `game_date`'s fixed `YYYYMMDD` string format) — used below for a season-level validation check, and a pattern Phase 2's payroll/attendance joins will likely need.

**Validation against original Excel output:**

```sql
SELECT team, home_games, home_wp, road_games, road_wp, (home_wp - road_wp) AS home_field_advantage
FROM team_home_road_wp
WHERE team = 'COL';
```
Result: **+0.1538** home-field advantage for Colorado — matching the original published figure of **+.154** almost exactly.

A full-table scan confirmed only `ATH` (see Franchise Identity Note above) returned a negative value; all other team codes, including the split `MON`/`WAS`, `FLO`/`MIA`, and `OAK` fragments, were positive — consistent with the original analysis's "all 30 teams positive" finding once ATH's sample-size explanation is accounted for.

A second, independent check at the season level (Houston Astros, 2023) confirmed both win totals and win percentage matched the Excel file exactly, validating that the pipeline holds up at both career and single-season granularity.

## SQL vs. Python/Excel

The original analysis was built in Python (using Retrosheet and Lahman data) with output validated by hand in Excel. This SQL rebuild reproduces the same metric using CTEs, `UNION ALL` reshaping, and conditional aggregation entirely within PostgreSQL — no intermediate scripting language required. It also extends the original in one respect: the 2025 Athletics relocation to Sacramento (`ATH`) postdates the original Excel file, so this pipeline reflects a more current and slightly more granular franchise breakdown than the original analysis.

## Skills Demonstrated

- Raw, fixed-width/delimited file ingestion into PostgreSQL, including handling a 161-field external data spec
- `UNION ALL` reshaping to convert a wide, game-level table into a long, team-perspective table
- Conditional aggregation (`CASE`/`SUM`) for win percentage calculations
- Defensive SQL (`NULLIF`) against divide-by-zero
- Reference/lookup table design (`franchise_lineage`) to document real-world data-identity edge cases without corrupting aggregation logic
- Multi-stage pipeline validation against an independently produced (Excel/Python) output, at both career and season grain

## Next Steps (Phase 2)

- Join ballpark attributes (altitude, dimensions, stadium type, capacity) via `park_id`, already carried through the pipeline from `raw_games` → `team_games`
- Join payroll and attendance data (season-level) to help explain variance in home-field advantage across teams
- Investigate whether the Colorado/Coors Field altitude effect holds up as an outlier once other ballpark features are controlled for
