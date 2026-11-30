-- Grain check, snapshot fact: no two rows share the same site and capture date.

SELECT s.site_id, d.full_date, COUNT(*) AS n
FROM fact_policy_snapshot AS f
JOIN dim_site AS s ON f.site_key = s.site_key
JOIN dim_date AS d ON f.date_key = d.date_key
GROUP BY s.site_id, d.full_date
HAVING COUNT(*) > 1;

-- Grain check, annotation fact: no two rows share a snapshot and parameter.

SELECT snapshot_id, parameter_key, COUNT(*) AS n
FROM fact_parameter_annotation
GROUP BY snapshot_id, parameter_key
HAVING COUNT(*) > 1;

-- Orphan check, once per foreign key on each fact and on the bridge.

SELECT COUNT(*) AS orphan_rows
FROM fact_policy_snapshot AS f
LEFT JOIN dim_date AS d ON f.date_key = d.date_key
WHERE d.date_key IS NULL;

SELECT COUNT(*) AS orphan_rows
FROM fact_policy_snapshot AS f
LEFT JOIN dim_site AS d ON f.site_key = d.site_key
WHERE d.site_key IS NULL;

SELECT COUNT(*) AS orphan_rows
FROM fact_policy_snapshot AS f
LEFT JOIN dim_ease AS d ON f.ease_key = d.ease_key
WHERE d.ease_key IS NULL;

SELECT COUNT(*) AS orphan_rows
FROM fact_parameter_annotation AS f
LEFT JOIN dim_date AS d ON f.date_key = d.date_key
WHERE d.date_key IS NULL;

SELECT COUNT(*) AS orphan_rows
FROM fact_parameter_annotation AS f
LEFT JOIN dim_site AS d ON f.site_key = d.site_key
WHERE d.site_key IS NULL;

SELECT COUNT(*) AS orphan_rows
FROM fact_parameter_annotation AS f
LEFT JOIN dim_parameter AS d ON f.parameter_key = d.parameter_key
WHERE d.parameter_key IS NULL;

SELECT COUNT(*) AS orphan_rows
FROM fact_parameter_annotation AS f
LEFT JOIN dim_group AS d ON f.group_key = d.group_key
WHERE d.group_key IS NULL;

SELECT COUNT(*) AS orphan_rows
FROM bridge_site_category AS f
LEFT JOIN dim_category AS d ON f.category_key = d.category_key
WHERE d.category_key IS NULL;

-- Bridge check: snapshots whose category weights do not sum to 1, and the
-- weighted change totals, which must equal the distinct snapshot counts.

SELECT COUNT(*) AS snapshots_not_summing_to_1
FROM (
    SELECT f.snapshot_id
    FROM fact_policy_snapshot AS f
    JOIN bridge_site_category AS b ON b.site_key = f.site_key
    GROUP BY f.snapshot_id
    HAVING ABS(SUM(b.weight) - 1) > 0.0001
) AS w;

SELECT SUM(f.text_changed) AS raw_unweighted,
       ROUND(SUM(f.text_changed * b.weight), 2) AS raw_weighted,
       ROUND(SUM(f.substantive_change * b.weight), 2) AS substantive_weighted
FROM fact_policy_snapshot AS f
JOIN bridge_site_category AS b ON b.site_key = f.site_key;

-- Type 2 worked example: healthscout.com changes file type.

SELECT site_key, site_id, domain, file_type, effective_date, end_date, is_current
FROM dim_site
WHERE domain = 'healthscout.com'
ORDER BY effective_date;
