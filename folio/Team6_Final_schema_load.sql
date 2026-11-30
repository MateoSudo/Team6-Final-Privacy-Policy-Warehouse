-- Team 6 Final project. Folio schema_load.sql
-- Builds and loads the warehouse on a clean MySQL 8 database with local_infile.
-- Run the mysql client from the directory that holds:
--   working_sites.csv, working_snapshots.csv,
--   working_annotations.csv, working_text_hash.csv
-- Example:
--   mysql -uroot -p --local-infile=1 team6 < schema_load.sql
-- Modular sources remain in Code/mysql/schema.sql and load.sql.

-- Team 6, Milestone 2. MySQL 8.
-- Grain of fact_policy_snapshot: one row per privacy-policy snapshot
-- for a site, identified by the site and the capture date.
-- Grain of fact_parameter_annotation: one row per GKC-CI parameter
-- on an annotated snapshot.
-- dim_date and dim_site are conformed across the two facts.
-- Family stays a column of dim_parameter, so the model is not snowflaked.
-- Run this file on an empty database. It drops its own tables first so a
-- rerun starts from the same empty state.

SET NAMES utf8mb4;
SET FOREIGN_KEY_CHECKS = 0;

DROP TABLE IF EXISTS etl_reject;
DROP TABLE IF EXISTS sum_snapshot_year;
DROP TABLE IF EXISTS fact_parameter_annotation;
DROP TABLE IF EXISTS fact_policy_snapshot;
DROP TABLE IF EXISTS bridge_site_category;
DROP TABLE IF EXISTS dim_group;
DROP TABLE IF EXISTS dim_parameter;
DROP TABLE IF EXISTS dim_ease;
DROP TABLE IF EXISTS dim_category;
DROP TABLE IF EXISTS dim_site;
DROP TABLE IF EXISTS dim_date;
DROP TABLE IF EXISTS staging_text_hash;
DROP TABLE IF EXISTS staging_annotation;
DROP TABLE IF EXISTS staging_snapshot;
DROP TABLE IF EXISTS staging_site;

SET FOREIGN_KEY_CHECKS = 1;

CREATE TABLE staging_site (
    site_id      INT NOT NULL,
    domain       VARCHAR(255) NOT NULL,
    norm         VARCHAR(255) NOT NULL,
    categories   VARCHAR(500) NOT NULL,
    n_snapshots  INT NOT NULL,
    gkc_groups   VARCHAR(255) NULL,
    PRIMARY KEY (site_id)
) ENGINE=InnoDB;

CREATE TABLE staging_snapshot (
    snapshot_id            INT NOT NULL,
    site_id                INT NOT NULL,
    domain                 VARCHAR(255) NOT NULL,
    categories             VARCHAR(500) NULL,
    release_year           SMALLINT NOT NULL,
    phase                  CHAR(1) NOT NULL,
    capture_stamp          CHAR(14) NOT NULL,
    capture_year           SMALLINT NOT NULL,
    capture_month          SMALLINT NOT NULL,
    capture_day            SMALLINT NOT NULL,
    capture_quarter        SMALLINT NOT NULL,
    file_type              VARCHAR(16) NOT NULL,
    parked_domain          TINYINT NOT NULL,
    cross_domain_redirect  TINYINT NOT NULL,
    classifier_probability DOUBLE NOT NULL,
    source_rank            INT NULL,
    flesch_kincaid         DOUBLE NULL,
    flesch_ease            VARCHAR(32) NULL,
    policy_length          INT NOT NULL,
    sha1                   CHAR(40) NOT NULL,
    text_changed           TINYINT NOT NULL,
    gkc_file               VARCHAR(255) NULL,
    PRIMARY KEY (snapshot_id)
) ENGINE=InnoDB;

CREATE TABLE staging_annotation (
    load_order       INT NOT NULL AUTO_INCREMENT,
    snapshot_id      INT NOT NULL,
    gkc_file         VARCHAR(255) NOT NULL,
    gkc_group        VARCHAR(64) NOT NULL,
    parameter_name   VARCHAR(64) NOT NULL,
    family           VARCHAR(64) NOT NULL,
    sentence_prompts INT NOT NULL,
    valued           INT NOT NULL,
    na_count         INT NOT NULL,
    malformed        INT NOT NULL,
    tag_mismatch     INT NOT NULL,
    PRIMARY KEY (load_order)
) ENGINE=InnoDB;

-- SHA-1 of the normalized policy text, one row per snapshot, written by
-- Code/normalize_text.py. The text itself is never loaded.
CREATE TABLE staging_text_hash (
    snapshot_id INT NOT NULL,
    norm_sha1   CHAR(40) NOT NULL,
    PRIMARY KEY (snapshot_id)
) ENGINE=InnoDB;

-- Date hierarchy: day -> month -> quarter -> half -> year.
-- Quarters nest inside half-years (A = Jan-Jun, B = Jul-Dec), matching
-- the Princeton-Leuven phase split. year_month, year_quarter, and year_half
-- are year-qualified hierarchy members; month_num and quarter_num alone
-- repeat every year and do not roll up on their own.
-- Type 0: generated once from the calendar range 1998-01-01 to 2019-12-31,
-- not from the capture dates in the facts, and never updated.
-- date_key -1 is the Unknown member. full_date is the natural key.
CREATE TABLE dim_date (
    date_key     INT NOT NULL AUTO_INCREMENT,
    full_date    DATE NULL,
    day_of_month SMALLINT NOT NULL,
    month_num    SMALLINT NOT NULL,
    month_name   VARCHAR(16) NOT NULL,
    quarter_num  SMALLINT NOT NULL,
    half_phase   CHAR(1) NOT NULL,
    cal_year     SMALLINT NOT NULL,
    `year_month` INT NOT NULL,
    `year_quarter` INT NOT NULL,
    `year_half`  CHAR(5) NOT NULL,
    PRIMARY KEY (date_key),
    UNIQUE KEY uq_date_full (full_date)
) ENGINE=InnoDB;

-- Type 2 on file_type. A new file type closes the open row and inserts
-- another. effective_date, end_date, and is_current are the Type 2 columns.
-- domain is Type 1: a corrected spelling overwrites every version.
-- site_key -1 is the Unknown member. site_id is the natural key.
CREATE TABLE dim_site (
    site_key       INT NOT NULL AUTO_INCREMENT,
    site_id        INT NULL,
    domain         VARCHAR(255) NOT NULL,
    file_type      VARCHAR(16) NOT NULL,
    effective_date DATE NOT NULL,
    end_date       DATE NOT NULL,
    is_current     TINYINT NOT NULL,
    PRIMARY KEY (site_key),
    UNIQUE KEY uq_site_version (site_id, effective_date)
) ENGINE=InnoDB;

-- Category names split out of the semicolon-packed source string.
-- Type 1: a corrected name overwrites the row.
-- category_key -1 is the Unknown member.
CREATE TABLE dim_category (
    category_key  INT NOT NULL AUTO_INCREMENT,
    category_name VARCHAR(64) NOT NULL,
    PRIMARY KEY (category_key),
    UNIQUE KEY uq_category_name (category_name)
) ENGINE=InnoDB;

-- One row per site version and category. weight is 1/n so a weighted
-- sum counts each snapshot once. This is a bridge, not a fact.
-- Category membership is Type 1: the source holds one undated category
-- string per site, so there is no category history to version.
CREATE TABLE bridge_site_category (
    site_key     INT NOT NULL,
    category_key INT NOT NULL,
    weight       DECIMAL(10, 8) NOT NULL,
    PRIMARY KEY (site_key, category_key),
    CONSTRAINT fk_bridge_site FOREIGN KEY (site_key) REFERENCES dim_site (site_key),
    CONSTRAINT fk_bridge_category FOREIGN KEY (category_key) REFERENCES dim_category (category_key)
) ENGINE=InnoDB;

-- The word form of readability. The number stays a fact measure.
-- Type 0: codes and labels are fixed, loaded once, and never updated.
-- ease_code is the natural key. ease_label is a display attribute.
-- ease_key -1, code UNKNOWN, receives a blank source value.
CREATE TABLE dim_ease (
    ease_key   INT NOT NULL AUTO_INCREMENT,
    ease_code  VARCHAR(32) NOT NULL,
    ease_label VARCHAR(32) NOT NULL,
    PRIMARY KEY (ease_key),
    UNIQUE KEY uq_ease_code (ease_code)
) ENGINE=InnoDB;

-- Hierarchy: parameter -> family. family is a column, not a snowflaked table.
-- Type 0: the GKC-CI parameter set is fixed. parameter_key -1 is Unknown.
CREATE TABLE dim_parameter (
    parameter_key  INT NOT NULL AUTO_INCREMENT,
    parameter_name VARCHAR(64) NOT NULL,
    family         VARCHAR(64) NOT NULL,
    PRIMARY KEY (parameter_key),
    UNIQUE KEY uq_parameter_name (parameter_name)
) ENGINE=InnoDB;

-- The folder a GKC-CI file was read from. Type 0: codes and names are fixed.
-- group_code is the natural key. group_name is a display attribute.
-- group_key -1 is Unknown.
CREATE TABLE dim_group (
    group_key  INT NOT NULL AUTO_INCREMENT,
    group_code VARCHAR(64) NOT NULL,
    group_name VARCHAR(64) NOT NULL,
    PRIMARY KEY (group_key),
    UNIQUE KEY uq_group_code (group_code)
) ENGINE=InnoDB;

-- Degenerate dimensions: snapshot_id, sha1, and norm_sha1.
-- Every foreign key is NOT NULL. A missing member uses the Unknown row.
-- text_changed compares the raw sha1 with the site's previous capture.
-- substantive_change compares the normalized-text hash the same way.
-- A formatting-only change is text_changed - substantive_change.
CREATE TABLE fact_policy_snapshot (
    snapshot_id            INT NOT NULL,
    site_key               INT NOT NULL,
    date_key               INT NOT NULL,
    ease_key               INT NOT NULL,
    sha1                   CHAR(40) NOT NULL,
    norm_sha1              CHAR(40) NOT NULL,
    policy_length          INT NOT NULL,
    flesch_kincaid         DOUBLE NULL,
    alexa_rank             INT NULL,
    classifier_probability DOUBLE NOT NULL,
    text_changed           TINYINT NOT NULL,
    substantive_change     TINYINT NOT NULL,
    cross_domain_redirect  TINYINT NOT NULL,
    parked_domain          TINYINT NOT NULL,
    annotated              TINYINT NOT NULL,
    PRIMARY KEY (snapshot_id),
    CONSTRAINT fk_snap_site FOREIGN KEY (site_key) REFERENCES dim_site (site_key),
    CONSTRAINT fk_snap_date FOREIGN KEY (date_key) REFERENCES dim_date (date_key),
    CONSTRAINT fk_snap_ease FOREIGN KEY (ease_key) REFERENCES dim_ease (ease_key)
) ENGINE=InnoDB;

CREATE TABLE fact_parameter_annotation (
    snapshot_id      INT NOT NULL,
    parameter_key    INT NOT NULL,
    site_key         INT NOT NULL,
    date_key         INT NOT NULL,
    group_key        INT NOT NULL,
    sentence_prompts INT NOT NULL,
    valued           INT NOT NULL,
    na_count         INT NOT NULL,
    malformed        INT NOT NULL,
    tag_mismatch     INT NOT NULL,
    PRIMARY KEY (snapshot_id, parameter_key),
    CONSTRAINT fk_ann_snapshot FOREIGN KEY (snapshot_id) REFERENCES fact_policy_snapshot (snapshot_id),
    CONSTRAINT fk_ann_parameter FOREIGN KEY (parameter_key) REFERENCES dim_parameter (parameter_key),
    CONSTRAINT fk_ann_site FOREIGN KEY (site_key) REFERENCES dim_site (site_key),
    CONSTRAINT fk_ann_date FOREIGN KEY (date_key) REFERENCES dim_date (date_key),
    CONSTRAINT fk_ann_group FOREIGN KEY (group_key) REFERENCES dim_group (group_key)
) ENGINE=InnoDB;


-- Summary table for the year roll-up. Filled after the snapshot fact loads.
-- Reading this table avoids re-aggregating 2,196 fact rows on every BQ1a run.
CREATE TABLE sum_snapshot_year (
    cal_year         SMALLINT NOT NULL,
    snapshots        INT NOT NULL,
    raw_changes      INT NOT NULL,
    substantive      INT NOT NULL,
    formatting_only  INT NOT NULL,
    PRIMARY KEY (cal_year)
) ENGINE=InnoDB;

-- Rows the load did not accept, with a reason. Nothing is dropped silently.
CREATE TABLE etl_reject (
    reject_id    INT NOT NULL AUTO_INCREMENT,
    source_table VARCHAR(32) NOT NULL,
    source_key   VARCHAR(128) NOT NULL,
    reason_code  VARCHAR(32) NOT NULL,
    detail       VARCHAR(255) NOT NULL,
    PRIMARY KEY (reject_id),
    UNIQUE KEY uq_reject (source_table, source_key, reason_code)
) ENGINE=InnoDB;

-- Natural-key lookups used while the facts are loaded.
-- uq_date_full, uq_site_version, uq_category_name, uq_ease_code,
-- uq_parameter_name, and uq_group_code are declared above.

-- Fact foreign keys. The roll-up filters and groups on the date key,
-- and each orphan check joins on one of these.
CREATE INDEX ix_snap_date ON fact_policy_snapshot (date_key);
CREATE INDEX ix_snap_site ON fact_policy_snapshot (site_key);
CREATE INDEX ix_snap_ease ON fact_policy_snapshot (ease_key);

-- The dice fixes a category and a year. category_key is the second
-- column of the bridge primary key, so it needs its own index.
CREATE INDEX ix_bridge_category ON bridge_site_category (category_key);

CREATE INDEX ix_ann_date ON fact_parameter_annotation (date_key);
CREATE INDEX ix_ann_site ON fact_parameter_annotation (site_key);
CREATE INDEX ix_ann_parameter ON fact_parameter_annotation (parameter_key);
CREATE INDEX ix_ann_group ON fact_parameter_annotation (group_key);

-- The Type 2 lookup is site_id plus a date that falls inside the version.
CREATE INDEX ix_site_lookup ON dim_site (site_id, effective_date, end_date);

-- Year-qualified hierarchy members for roll-up and drill-down.
CREATE INDEX ix_date_year_quarter ON dim_date (`year_quarter`);
CREATE INDEX ix_date_year_half ON dim_date (`year_half`);
CREATE INDEX ix_date_year_month ON dim_date (`year_month`);


-- Load the frozen 100-site extract and build the warehouse.
-- Run the mysql client from the directory that holds the four CSV files:
-- LOAD DATA LOCAL INFILE reads a relative path from the client's directory.
-- A rerun of schema.sql then this file produces the same rows.

SET NAMES utf8mb4;
SET SESSION sql_mode = CONCAT(@@SESSION.sql_mode, ',STRICT_TRANS_TABLES');
SET SESSION cte_max_recursion_depth = 20000;
SET lc_time_names = 'en_US';

LOAD DATA LOCAL INFILE 'working_sites.csv'
INTO TABLE staging_site
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 LINES
(site_id, domain, norm, categories, n_snapshots, @gkc_groups)
SET gkc_groups = NULLIF(@gkc_groups, '');

LOAD DATA LOCAL INFILE 'working_snapshots.csv'
INTO TABLE staging_snapshot
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 LINES
(snapshot_id, site_id, domain, @categories, release_year, phase, capture_stamp,
 capture_year, capture_month, capture_day, capture_quarter, file_type,
 parked_domain, cross_domain_redirect, classifier_probability,
 @rank, @kincaid, @ease, policy_length, sha1, text_changed, @gkc_file)
SET categories = NULLIF(@categories, ''),
    source_rank = NULLIF(@rank, ''),
    flesch_kincaid = NULLIF(@kincaid, ''),
    flesch_ease = NULLIF(@ease, ''),
    gkc_file = NULLIF(@gkc_file, '');

LOAD DATA LOCAL INFILE 'working_annotations.csv'
INTO TABLE staging_annotation
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 LINES
(snapshot_id, gkc_file, gkc_group, parameter_name, family,
 sentence_prompts, valued, na_count, malformed, tag_mismatch);

LOAD DATA LOCAL INFILE 'working_text_hash.csv'
INTO TABLE staging_text_hash
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 LINES
(snapshot_id, norm_sha1);

-- One reason per source row. A snapshot with no site is rejected before
-- a bad stamp is considered. Expected count on this extract: zero.
INSERT INTO etl_reject (source_table, source_key, reason_code, detail)
SELECT 'snapshot', CAST(s.snapshot_id AS CHAR), 'no_site',
       CONCAT('site_id ', s.site_id)
FROM staging_snapshot AS s
WHERE NOT EXISTS (
    SELECT 1 FROM staging_site AS t WHERE t.site_id = s.site_id
);

INSERT INTO etl_reject (source_table, source_key, reason_code, detail)
SELECT 'snapshot', CAST(s.snapshot_id AS CHAR), 'bad_stamp', s.capture_stamp
FROM staging_snapshot AS s
WHERE STR_TO_DATE(LEFT(s.capture_stamp, 8), '%Y%m%d') IS NULL
  AND NOT EXISTS (
      SELECT 1 FROM etl_reject AS r
      WHERE r.source_table = 'snapshot'
        AND r.source_key = CAST(s.snapshot_id AS CHAR)
  );

-- A snapshot needs its normalized-text hash to set substantive_change.
INSERT INTO etl_reject (source_table, source_key, reason_code, detail)
SELECT 'snapshot', CAST(s.snapshot_id AS CHAR), 'no_text_hash', s.domain
FROM staging_snapshot AS s
WHERE NOT EXISTS (
    SELECT 1 FROM staging_text_hash AS h WHERE h.snapshot_id = s.snapshot_id
)
  AND NOT EXISTS (
      SELECT 1 FROM etl_reject AS r
      WHERE r.source_table = 'snapshot'
        AND r.source_key = CAST(s.snapshot_id AS CHAR)
  );

-- A hash row whose snapshot is missing or rejected is not loaded.
INSERT INTO etl_reject (source_table, source_key, reason_code, detail)
SELECT 'text_hash', CAST(h.snapshot_id AS CHAR), 'no_snapshot', h.norm_sha1
FROM staging_text_hash AS h
WHERE NOT EXISTS (
    SELECT 1 FROM staging_snapshot AS s WHERE s.snapshot_id = h.snapshot_id
)
OR EXISTS (
    SELECT 1 FROM etl_reject AS r
    WHERE r.source_table = 'snapshot'
      AND r.source_key = CAST(h.snapshot_id AS CHAR)
);

-- A site with a blank category string is not rejected. Its bridge row
-- points at the Unknown category, below.

INSERT INTO etl_reject (source_table, source_key, reason_code, detail)
SELECT 'annotation', CONCAT(a.snapshot_id, '|', a.parameter_name), 'no_snapshot',
       a.gkc_file
FROM staging_annotation AS a
WHERE NOT EXISTS (
    SELECT 1 FROM staging_snapshot AS s WHERE s.snapshot_id = a.snapshot_id
)
OR EXISTS (
    SELECT 1 FROM etl_reject AS r
    WHERE r.source_table = 'snapshot'
      AND r.source_key = CAST(a.snapshot_id AS CHAR)
);

INSERT INTO etl_reject (source_table, source_key, reason_code, detail)
SELECT 'annotation', CONCAT(a.snapshot_id, '|', a.parameter_name),
       'duplicate_annotation', a.gkc_file
FROM staging_annotation AS a
JOIN (
    SELECT snapshot_id, parameter_name, MIN(load_order) AS keep_id
    FROM staging_annotation
    GROUP BY snapshot_id, parameter_name
    HAVING COUNT(*) > 1
) AS d
  ON d.snapshot_id = a.snapshot_id
 AND d.parameter_name = a.parameter_name
 AND a.load_order <> d.keep_id
WHERE NOT EXISTS (
    SELECT 1 FROM etl_reject AS r
    WHERE r.source_table = 'annotation'
      AND r.source_key = CONCAT(a.snapshot_id, '|', a.parameter_name)
);

-- dim_date is Type 0. It is generated once from the calendar range, not
-- from the capture dates in the facts, and no load updates a row.
INSERT INTO dim_date (
    date_key, full_date, day_of_month, month_num, month_name,
    quarter_num, half_phase, cal_year, `year_month`, `year_quarter`, `year_half`
) VALUES (
    -1, NULL, 0, 0, 'Unknown', 0, 'U', 0, 0, 0, '0U'
);

INSERT INTO dim_date (
    full_date, day_of_month, month_num, month_name,
    quarter_num, half_phase, cal_year, `year_month`, `year_quarter`, `year_half`
)
WITH RECURSIVE cal AS (
    SELECT DATE('1998-01-01') AS d
    UNION ALL
    SELECT d + INTERVAL 1 DAY FROM cal WHERE d < DATE('2019-12-31')
)
SELECT d,
       DAY(d),
       MONTH(d),
       MONTHNAME(d),
       QUARTER(d),
       IF(MONTH(d) <= 6, 'A', 'B'),
       YEAR(d),
       YEAR(d) * 100 + MONTH(d),
       YEAR(d) * 10 + QUARTER(d),
       CONCAT(YEAR(d), IF(MONTH(d) <= 6, 'A', 'B'))
FROM cal;

INSERT INTO dim_site (
    site_key, site_id, domain, file_type, effective_date, end_date, is_current
) VALUES (
    -1, NULL, 'Unknown', 'Unknown', DATE('1000-01-01'), DATE('9999-12-31'), 1
);

INSERT INTO dim_site (
    site_id, domain, file_type, effective_date, end_date, is_current
)
WITH ordered AS (
    SELECT site_id,
           domain,
           file_type,
           STR_TO_DATE(LEFT(capture_stamp, 8), '%Y%m%d') AS capture_date,
           LAG(file_type) OVER (
               PARTITION BY site_id ORDER BY capture_stamp, snapshot_id
           ) AS prev_type
    FROM staging_snapshot AS s
    WHERE NOT EXISTS (
        SELECT 1 FROM etl_reject AS r
        WHERE r.source_table = 'snapshot'
          AND r.source_key = CAST(s.snapshot_id AS CHAR)
    )
),
starts AS (
    SELECT site_id, domain, file_type, capture_date AS effective_date
    FROM ordered
    WHERE prev_type IS NULL OR prev_type <> file_type
),
versioned AS (
    SELECT site_id,
           domain,
           file_type,
           effective_date,
           LEAD(effective_date) OVER (
               PARTITION BY site_id ORDER BY effective_date
           ) AS next_start
    FROM starts
)
SELECT site_id,
       domain,
       file_type,
       effective_date,
       IF(next_start IS NULL, DATE('9999-12-31'), DATE_SUB(next_start, INTERVAL 1 DAY)),
       IF(next_start IS NULL, 1, 0)
FROM versioned
ORDER BY site_id, effective_date;

INSERT INTO dim_category (category_key, category_name) VALUES (-1, 'Unknown');

INSERT INTO dim_category (category_name)
WITH RECURSIVE parts AS (
    SELECT site_id,
           TRIM(SUBSTRING_INDEX(categories, ';', 1)) AS category_name,
           IF(LOCATE(';', categories) = 0, '',
              SUBSTRING(categories, LOCATE(';', categories) + 1)) AS rest
    FROM staging_site
    WHERE categories IS NOT NULL AND categories <> ''
    UNION ALL
    SELECT site_id,
           TRIM(SUBSTRING_INDEX(rest, ';', 1)),
           IF(LOCATE(';', rest) = 0, '',
              SUBSTRING(rest, LOCATE(';', rest) + 1))
    FROM parts
    WHERE rest <> ''
)
SELECT DISTINCT category_name
FROM parts
WHERE category_name <> ''
ORDER BY category_name;

INSERT INTO dim_ease (ease_key, ease_code, ease_label)
VALUES (-1, 'UNKNOWN', 'Unknown');

INSERT INTO dim_ease (ease_code, ease_label)
SELECT UPPER(REPLACE(flesch_ease, ' ', '_')), flesch_ease
FROM (
    SELECT DISTINCT flesch_ease
    FROM staging_snapshot
    WHERE flesch_ease IS NOT NULL AND flesch_ease <> ''
) AS e
ORDER BY flesch_ease;

INSERT INTO dim_parameter (parameter_key, parameter_name, family)
VALUES (-1, 'Unknown', 'Unknown');

INSERT INTO dim_parameter (parameter_name, family)
SELECT parameter_name, MIN(family)
FROM staging_annotation
GROUP BY parameter_name
ORDER BY parameter_name;

INSERT INTO dim_group (group_key, group_code, group_name)
VALUES (-1, 'UNKNOWN', 'Unknown');

INSERT INTO dim_group (group_code, group_name)
SELECT UPPER(REPLACE(gkc_group, ' ', '_')), gkc_group
FROM (
    SELECT DISTINCT gkc_group
    FROM staging_annotation
) AS g
ORDER BY gkc_group;

INSERT INTO bridge_site_category (site_key, category_key, weight)
WITH RECURSIVE parts AS (
    SELECT site_id,
           TRIM(SUBSTRING_INDEX(categories, ';', 1)) AS category_name,
           IF(LOCATE(';', categories) = 0, '',
              SUBSTRING(categories, LOCATE(';', categories) + 1)) AS rest
    FROM staging_site
    WHERE categories IS NOT NULL AND categories <> ''
    UNION ALL
    SELECT site_id,
           TRIM(SUBSTRING_INDEX(rest, ';', 1)),
           IF(LOCATE(';', rest) = 0, '',
              SUBSTRING(rest, LOCATE(';', rest) + 1))
    FROM parts
    WHERE rest <> ''
),
clean AS (
    SELECT site_id, category_name FROM parts WHERE category_name <> ''
),
counts AS (
    SELECT site_id, COUNT(*) AS n FROM clean GROUP BY site_id
)
SELECT ds.site_key,
       dc.category_key,
       CAST(1.0 / c.n AS DECIMAL(10, 8))
FROM dim_site AS ds
JOIN counts AS c ON c.site_id = ds.site_id
JOIN clean AS p ON p.site_id = ds.site_id
JOIN dim_category AS dc ON dc.category_name = p.category_name
WHERE ds.site_key <> -1
UNION ALL
SELECT ds.site_key, -1, 1
FROM dim_site AS ds
JOIN staging_site AS t ON t.site_id = ds.site_id
WHERE ds.site_key <> -1
  AND (t.categories IS NULL OR TRIM(REPLACE(t.categories, ';', '')) = '')
ORDER BY 1, 2;

INSERT INTO fact_policy_snapshot (
    snapshot_id, site_key, date_key, ease_key, sha1, norm_sha1, policy_length,
    flesch_kincaid, alexa_rank, classifier_probability, text_changed,
    substantive_change, cross_domain_redirect, parked_domain, annotated
)
-- A failed lookup maps to key -1, the Unknown member, so no row is lost
-- between staging and the fact table.
SELECT s.snapshot_id,
       COALESCE(ds.site_key, -1),
       COALESCE(dd.date_key, -1),
       COALESCE(de.ease_key, -1),
       s.sha1,
       h.norm_sha1,
       s.policy_length,
       s.flesch_kincaid,
       s.source_rank,
       s.classifier_probability,
       CASE
           WHEN LAG(s.sha1) OVER w IS NULL THEN 0
           WHEN LAG(s.sha1) OVER w <> s.sha1 THEN 1
           ELSE 0
       END,
       CASE
           WHEN LAG(h.norm_sha1) OVER w IS NULL THEN 0
           WHEN LAG(h.norm_sha1) OVER w <> h.norm_sha1 THEN 1
           ELSE 0
       END,
       s.cross_domain_redirect,
       s.parked_domain,
       IF(s.gkc_file IS NULL, 0, 1)
FROM staging_snapshot AS s
JOIN staging_text_hash AS h ON h.snapshot_id = s.snapshot_id
LEFT JOIN dim_site AS ds
  ON ds.site_id = s.site_id
 AND STR_TO_DATE(LEFT(s.capture_stamp, 8), '%Y%m%d')
     BETWEEN ds.effective_date AND ds.end_date
LEFT JOIN dim_date AS dd
  ON dd.full_date = STR_TO_DATE(LEFT(s.capture_stamp, 8), '%Y%m%d')
LEFT JOIN dim_ease AS de
  ON de.ease_code = UPPER(REPLACE(COALESCE(s.flesch_ease, 'Unknown'), ' ', '_'))
WHERE NOT EXISTS (
    SELECT 1 FROM etl_reject AS r
    WHERE r.source_table = 'snapshot'
      AND r.source_key = CAST(s.snapshot_id AS CHAR)
)
WINDOW w AS (PARTITION BY s.site_id ORDER BY s.capture_stamp, s.snapshot_id);

INSERT INTO fact_parameter_annotation (
    snapshot_id, parameter_key, site_key, date_key, group_key,
    sentence_prompts, valued, na_count, malformed, tag_mismatch
)
SELECT a.snapshot_id,
       dp.parameter_key,
       f.site_key,
       f.date_key,
       dg.group_key,
       a.sentence_prompts,
       a.valued,
       a.na_count,
       a.malformed,
       a.tag_mismatch
FROM staging_annotation AS a
JOIN fact_policy_snapshot AS f ON f.snapshot_id = a.snapshot_id
JOIN dim_parameter AS dp ON dp.parameter_name = a.parameter_name
JOIN dim_group AS dg ON dg.group_code = UPPER(REPLACE(a.gkc_group, ' ', '_'))
WHERE NOT EXISTS (
    SELECT 1 FROM etl_reject AS r
    WHERE r.source_table = 'annotation'
      AND r.source_key = CONCAT(a.snapshot_id, '|', a.parameter_name)
);

INSERT INTO sum_snapshot_year (
    cal_year, snapshots, raw_changes, substantive, formatting_only
)
SELECT d.cal_year,
       COUNT(*),
       SUM(f.text_changed),
       SUM(f.substantive_change),
       SUM(f.text_changed) - SUM(f.substantive_change)
FROM fact_policy_snapshot AS f
JOIN dim_date AS d ON f.date_key = d.date_key
GROUP BY d.cal_year
ORDER BY d.cal_year;
