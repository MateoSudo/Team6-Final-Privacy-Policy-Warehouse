-- Reconciliation, grain, orphan, and bridge checks. The procedure stops
-- the load when a check fails. The reconciliation grid and proof.sql are
-- the statements to screenshot for the design log.

SET SESSION cte_max_recursion_depth = 20000;

-- One row per warehouse table: source rows = loaded rows + rejected rows.
-- The Unknown member (key -1) is not a source row, so it is not counted.
DROP TEMPORARY TABLE IF EXISTS reconciliation;
CREATE TEMPORARY TABLE reconciliation AS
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
site_categories AS (
    SELECT site_id, COUNT(DISTINCT category_name) AS n
    FROM parts
    WHERE category_name <> ''
    GROUP BY site_id
),
ordered AS (
    SELECT site_id,
           file_type,
           LAG(file_type) OVER (
               PARTITION BY site_id ORDER BY capture_stamp, snapshot_id
           ) AS prev_type
    FROM staging_snapshot
),
runs AS (
    SELECT site_id FROM ordered
    WHERE prev_type IS NULL OR prev_type <> file_type
)
SELECT 1 AS seq, 'fact_policy_snapshot' AS warehouse_table,
       'working_snapshots.csv rows' AS source,
       (SELECT COUNT(*) FROM staging_snapshot) AS source_rows,
       (SELECT COUNT(*) FROM fact_policy_snapshot) AS loaded_rows,
       (SELECT COUNT(*) FROM etl_reject WHERE source_table = 'snapshot') AS rejected_rows
UNION ALL
SELECT 2, 'fact_parameter_annotation', 'working_annotations.csv rows',
       (SELECT COUNT(*) FROM staging_annotation),
       (SELECT COUNT(*) FROM fact_parameter_annotation),
       (SELECT COUNT(*) FROM etl_reject WHERE source_table = 'annotation')
UNION ALL
SELECT 3, 'substantive_change', 'working_text_hash.csv rows',
       (SELECT COUNT(*) FROM staging_text_hash),
       (SELECT COUNT(*) FROM fact_policy_snapshot AS f
        JOIN staging_text_hash AS h ON h.snapshot_id = f.snapshot_id),
       (SELECT COUNT(*) FROM etl_reject WHERE source_table = 'text_hash')
UNION ALL
SELECT 4, 'dim_site (site_id)', 'working_sites.csv rows',
       (SELECT COUNT(*) FROM staging_site),
       (SELECT COUNT(DISTINCT site_id) FROM dim_site WHERE site_key <> -1),
       (SELECT COUNT(*) FROM etl_reject WHERE source_table = 'site')
UNION ALL
SELECT 5, 'dim_site (versions)', 'file-type runs in snapshots',
       (SELECT COUNT(*) FROM runs),
       (SELECT COUNT(*) FROM dim_site WHERE site_key <> -1),
       0
UNION ALL
SELECT 6, 'dim_date', 'days 1998-01-01 to 2019-12-31',
       DATEDIFF(DATE('2019-12-31'), DATE('1998-01-01')) + 1,
       (SELECT COUNT(*) FROM dim_date WHERE date_key <> -1),
       0
UNION ALL
SELECT 7, 'dim_category', 'distinct names in categories',
       (SELECT COUNT(DISTINCT category_name) FROM parts WHERE category_name <> ''),
       (SELECT COUNT(*) FROM dim_category WHERE category_key <> -1),
       0
UNION ALL
SELECT 8, 'bridge_site_category', 'site version x category pairs',
       (SELECT COALESCE(SUM(COALESCE(c.n, 1)), 0)
        FROM dim_site AS d
        LEFT JOIN site_categories AS c ON c.site_id = d.site_id
        WHERE d.site_key <> -1),
       (SELECT COUNT(*) FROM bridge_site_category),
       0
UNION ALL
SELECT 9, 'dim_ease', 'distinct non-blank flesch_ease',
       (SELECT COUNT(DISTINCT flesch_ease) FROM staging_snapshot
        WHERE flesch_ease IS NOT NULL AND flesch_ease <> ''),
       (SELECT COUNT(*) FROM dim_ease WHERE ease_key <> -1),
       0
UNION ALL
SELECT 10, 'dim_parameter', 'distinct parameter names',
       (SELECT COUNT(DISTINCT parameter_name) FROM staging_annotation),
       (SELECT COUNT(*) FROM dim_parameter WHERE parameter_key <> -1),
       0
UNION ALL
SELECT 11, 'dim_group', 'distinct GKC-CI groups',
       (SELECT COUNT(DISTINCT gkc_group) FROM staging_annotation),
       (SELECT COUNT(*) FROM dim_group WHERE group_key <> -1),
       0;

SELECT warehouse_table, source, source_rows, loaded_rows, rejected_rows,
       IF(source_rows = loaded_rows + rejected_rows, 'yes', 'NO') AS balances
FROM reconciliation
ORDER BY seq;

DROP PROCEDURE IF EXISTS assert_warehouse;

DELIMITER $$
CREATE PROCEDURE assert_warehouse()
BEGIN
    DECLARE n BIGINT;

    SELECT COUNT(*) INTO n
    FROM reconciliation
    WHERE source_rows <> loaded_rows + rejected_rows;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'a table is not loaded plus rejected';
    END IF;

    SELECT COUNT(*) INTO n FROM (
        SELECT s.site_id, d.full_date
        FROM fact_policy_snapshot AS f
        JOIN dim_site AS s ON f.site_key = s.site_key
        JOIN dim_date AS d ON f.date_key = d.date_key
        GROUP BY s.site_id, d.full_date
        HAVING COUNT(*) > 1
    ) AS g;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'snapshot grain check failed';
    END IF;

    SELECT COUNT(*) INTO n FROM (
        SELECT snapshot_id, parameter_key
        FROM fact_parameter_annotation
        GROUP BY snapshot_id, parameter_key
        HAVING COUNT(*) > 1
    ) AS g;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'annotation grain check failed';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_policy_snapshot AS f
    LEFT JOIN dim_site AS d ON f.site_key = d.site_key
    WHERE d.site_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan site key on snapshot fact';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_policy_snapshot AS f
    LEFT JOIN dim_date AS d ON f.date_key = d.date_key
    WHERE d.date_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan date key on snapshot fact';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_policy_snapshot AS f
    LEFT JOIN dim_ease AS d ON f.ease_key = d.ease_key
    WHERE d.ease_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan ease key on snapshot fact';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_parameter_annotation AS f
    LEFT JOIN dim_parameter AS d ON f.parameter_key = d.parameter_key
    WHERE d.parameter_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan parameter key';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_parameter_annotation AS f
    LEFT JOIN dim_site AS d ON f.site_key = d.site_key
    WHERE d.site_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan site key on annotation fact';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_parameter_annotation AS f
    LEFT JOIN dim_date AS d ON f.date_key = d.date_key
    WHERE d.date_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan date key on annotation fact';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_parameter_annotation AS f
    LEFT JOIN dim_group AS d ON f.group_key = d.group_key
    WHERE d.group_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan group key';
    END IF;

    SELECT COUNT(*) INTO n
    FROM bridge_site_category AS f
    LEFT JOIN dim_category AS d ON f.category_key = d.category_key
    WHERE d.category_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan category key';
    END IF;

    SELECT COUNT(*) INTO n
    FROM bridge_site_category AS f
    LEFT JOIN dim_site AS d ON f.site_key = d.site_key
    WHERE d.site_key IS NULL;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'orphan site key on the bridge';
    END IF;

    -- This extract resolves every lookup, so no fact row uses Unknown
    -- for site or date. A nonzero count means a lookup broke.
    SELECT COUNT(*) INTO n FROM fact_policy_snapshot
    WHERE site_key = -1 OR date_key = -1;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'a snapshot fell back to an Unknown site or date';
    END IF;

    -- Bridge: every snapshot's category weights sum to 1, so the weighted
    -- roll-up counts each snapshot once.
    SELECT COUNT(*) INTO n FROM (
        SELECT f.snapshot_id
        FROM fact_policy_snapshot AS f
        LEFT JOIN bridge_site_category AS b ON b.site_key = f.site_key
        GROUP BY f.snapshot_id
        HAVING ABS(COALESCE(SUM(b.weight), 0) - 1) > 0.0001
    ) AS w;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'a snapshot weight does not sum to 1';
    END IF;

    SELECT ROUND(SUM(f.text_changed * b.weight)) INTO n
    FROM fact_policy_snapshot AS f
    JOIN bridge_site_category AS b ON b.site_key = f.site_key;
    IF n <> 1090 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'weighted text_changed is not 1090';
    END IF;

    SELECT ROUND(SUM(f.substantive_change * b.weight)) INTO n
    FROM fact_policy_snapshot AS f
    JOIN bridge_site_category AS b ON b.site_key = f.site_key;
    IF n <> 1024 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'weighted substantive_change is not 1024';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_policy_snapshot AS f
    JOIN staging_snapshot AS s ON s.snapshot_id = f.snapshot_id
    WHERE f.text_changed <> s.text_changed;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'text_changed disagrees with the extract';
    END IF;

    -- Equal raw text gives equal normalized text, so a substantive change
    -- is always also a raw change.
    SELECT COUNT(*) INTO n FROM fact_policy_snapshot
    WHERE substantive_change > text_changed;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'substantive change without a raw change';
    END IF;

    SELECT COUNT(*) INTO n FROM fact_policy_snapshot;
    IF n <> 2196 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'snapshot fact is not 2196 rows';
    END IF;

    SELECT COUNT(*) INTO n FROM fact_parameter_annotation;
    IF n <> 1760 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'annotation fact is not 1760 rows';
    END IF;

    SELECT COALESCE(SUM(text_changed), 0) INTO n FROM fact_policy_snapshot;
    IF n <> 1090 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'text_changed sum is not 1090';
    END IF;

    SELECT COALESCE(SUM(substantive_change), 0) INTO n FROM fact_policy_snapshot;
    IF n <> 1024 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'substantive_change sum is not 1024';
    END IF;

    SELECT COALESCE(SUM(annotated), 0) INTO n FROM fact_policy_snapshot;
    IF n <> 220 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'annotated sum is not 220';
    END IF;

    SELECT COALESCE(SUM(cross_domain_redirect), 0) INTO n FROM fact_policy_snapshot;
    IF n <> 144 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'redirect sum is not 144';
    END IF;

    SELECT COUNT(*) INTO n FROM fact_policy_snapshot WHERE alexa_rank IS NULL;
    IF n <> 779 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'null rank count is not 779';
    END IF;

    SELECT COUNT(*) INTO n
    FROM fact_policy_snapshot AS f
    JOIN dim_ease AS e ON e.ease_key = f.ease_key
    WHERE e.ease_label = 'Unknown';
    IF n <> 78 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'unknown ease count is not 78';
    END IF;

    SELECT COUNT(*) INTO n FROM dim_site WHERE site_key <> -1;
    IF n <> 101 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'site versions are not 101';
    END IF;

    SELECT COUNT(*) INTO n FROM dim_date WHERE date_key <> -1;
    IF n <> 8035 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'calendar is not 8035 days';
    END IF;

    SELECT COUNT(*) INTO n
    FROM dim_date
    WHERE date_key = -1 AND month_name = 'Unknown';
    IF n <> 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'date unknown row is missing';
    END IF;

    SELECT COUNT(*) INTO n FROM etl_reject;
    IF n <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'this extract should reject no rows';
    END IF;
END$$
DELIMITER ;

CALL assert_warehouse();
