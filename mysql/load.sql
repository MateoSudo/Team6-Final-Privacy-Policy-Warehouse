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
