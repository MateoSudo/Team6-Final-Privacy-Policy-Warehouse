-- Team 6, Final project. OLAP-to-SQL queries.
-- Every query reads warehouse tables only.
-- A substantive change is a change in the normalized policy text
-- (NFKC, markup removed, lowercased, punctuation to spaces, whitespace
-- collapsed, then SHA-1). formatting_only = text_changed - substantive_change.
-- Organize by business question. Each query names its C1..Ck chain and
-- labels the SQL clauses that implement those steps.

-- =============================================================================
-- Business question 1a
-- Who benefits: compliance lead setting a review cadence across the portfolio.
-- Presented by: Mehakpreet Kaur.
-- Question: When do policies change in substance, not only in format?
-- OLAP: roll-up along the date hierarchy, day -> year.
-- Hierarchy footsteps: day -> month -> quarter -> half -> year.
-- C1 = Roll-up base cuboid on Date from day to year; Site, Category, and Ease
--      roll up to ALL.
-- Decision: queue reviews on substantive change, not raw edits.
-- This is the live query.
-- =============================================================================

SELECT d.cal_year AS year,                                    -- C1 roll-up level
       COUNT(*) AS snapshots,
       SUM(f.text_changed) AS raw_changes,
       SUM(f.substantive_change) AS substantive,
       SUM(f.text_changed) - SUM(f.substantive_change) AS formatting_only
FROM fact_policy_snapshot AS f
JOIN dim_date AS d ON f.date_key = d.date_key
GROUP BY d.cal_year                                           -- C1
ORDER BY d.cal_year;

-- =============================================================================
-- Business question 1b
-- Who benefits: compliance lead deciding whether both halves of 2018 need review.
-- Presented by: Mehakpreet Kaur.
-- Question: Within 2018, how do substantive changes split across half-years
--           (Princeton-Leuven A = Jan-Jun, B = Jul-Dec)?
-- OLAP: drill-down along the date hierarchy, year -> half.
-- Hierarchy footsteps: year -> half (year_half is year-qualified).
-- C1 = Slice base cuboid for Year = 2018.
-- C2 = Drill-down C1 on Date from year to half.
-- =============================================================================

SELECT d.`year_half` AS year_half,                            -- C2 drill-down level
       d.half_phase AS half,
       COUNT(*) AS snapshots,
       SUM(f.text_changed) AS raw_changes,
       SUM(f.substantive_change) AS substantive,
       SUM(f.text_changed) - SUM(f.substantive_change) AS formatting_only
FROM fact_policy_snapshot AS f
JOIN dim_date AS d ON f.date_key = d.date_key
WHERE d.cal_year = 2018                                       -- C1 slice
GROUP BY d.`year_half`, d.half_phase                          -- C2
ORDER BY d.`year_half`;

-- =============================================================================
-- Business question 2
-- Who benefits: privacy counsel timing GDPR follow-up on archived captures.
-- Presented by: Mehakpreet Kaur.
-- Question: In the peak year, which quarters drove the substantive change?
-- OLAP: drill-down along the date hierarchy, year -> quarter.
-- Hierarchy footsteps: year -> half -> quarter (year_quarter is year-qualified).
-- C1 = Slice base cuboid for Year = 2018.
-- C2 = Drill-down C1 on Date from year to year_quarter.
-- =============================================================================

SELECT d.`year_quarter` AS year_quarter,                      -- C2 drill-down level
       d.quarter_num AS quarter,
       COUNT(*) AS snapshots,
       SUM(f.text_changed) AS raw_changes,
       SUM(f.substantive_change) AS substantive
FROM fact_policy_snapshot AS f
JOIN dim_date AS d ON f.date_key = d.date_key
WHERE d.cal_year = 2018                                       -- C1 slice
GROUP BY d.`year_quarter`, d.quarter_num                      -- C2
ORDER BY d.`year_quarter`;

-- =============================================================================
-- Business question 3
-- Who benefits: health-sector reviewer setting the sector watch list.
-- Presented by: Matthew Ragsdale.
-- Question: For health-sector sites, are privacy-policy revisions mostly
--           material changes in practice, or mostly formatting?
-- Decision: if substantive edits dominate, keep health on the active watch
--           list; if formatting dominates, a lighter review cadence is enough.
-- OLAP: roll-up, then slice on category = health.
-- Hierarchy footsteps: Date and Site to ALL; category membership (bridge).
-- C1 = Roll-up base cuboid on Date and Site to ALL.
-- C2 = Slice C1 for Category = health.
-- =============================================================================

SELECT c.category_name AS category,
       COUNT(DISTINCT s.site_id) AS sites,
       COUNT(*) AS snapshots,
       SUM(f.text_changed) AS raw_changes,
       SUM(f.substantive_change) AS substantive,
       SUM(f.text_changed) - SUM(f.substantive_change) AS formatting_only
FROM fact_policy_snapshot AS f
JOIN dim_site AS s ON f.site_key = s.site_key
JOIN bridge_site_category AS b ON b.site_key = f.site_key
JOIN dim_category AS c ON c.category_key = b.category_key
WHERE c.category_name = 'health'                              -- C2 slice
GROUP BY c.category_name;                                     -- C1 date, site to ALL

-- =============================================================================
-- Business question 4
-- Who benefits: domain owners comparing 2018 rewrite exposure across business and IT.
-- Presented by: Matthew Ragsdale.
-- Question: In 2018, how did business and IT share substantive change
--           (per membership and as a weighted share)?
-- OLAP: dice on category and year.
-- Hierarchy footsteps: date at year; category via bridge.
-- C1 = Roll-up base cuboid on Date from day to year.
-- C2 = Dice C1 for Category IN {business, informationtech} and Year = 2018.
-- in_category_unweighted double counts a multi-category snapshot by design.
-- weighted_share splits each snapshot by the bridge weight 1/n.
-- =============================================================================

SELECT c.category_name AS category,
       d.cal_year AS year,                                    -- C1 year level
       SUM(f.substantive_change) AS in_category_unweighted,
       ROUND(SUM(f.substantive_change * b.weight), 2) AS weighted_share
FROM fact_policy_snapshot AS f
JOIN dim_date AS d ON f.date_key = d.date_key
JOIN bridge_site_category AS b ON b.site_key = f.site_key
JOIN dim_category AS c ON c.category_key = b.category_key
WHERE c.category_name IN ('business', 'informationtech')      -- C2 dice
  AND d.cal_year = 2018                                       -- C2 dice
GROUP BY c.category_name, d.cal_year                          -- C1
ORDER BY c.category_name;

-- =============================================================================
-- Business question 5
-- Who benefits: annotation QA lead deciding whether GKC-CI drift is trustworthy.
-- Presented by: Matthew Ragsdale.
-- Question: Is annotation movement on changed text above the same-text noise floor?
-- OLAP: pivot. Parameter family on rows (roll-up parameter -> family);
--       text status rotated onto columns.
-- Hierarchy footsteps: parameter -> family.
-- C1 = Restrict to annotated snapshots; form consecutive pairs per site.
-- C2 = Roll-up parameter to family.
-- C3 = Pivot text_status (same vs changed) onto columns with conditional agg.
-- =============================================================================

WITH pairs AS (                                               -- C1
    SELECT f.snapshot_id,
           LAG(f.snapshot_id) OVER w AS prev_id,
           IF(f.norm_sha1 = LAG(f.norm_sha1) OVER w, 'same', 'changed') AS text_status
    FROM fact_policy_snapshot AS f
    JOIN dim_site AS s ON f.site_key = s.site_key
    JOIN dim_date AS d ON f.date_key = d.date_key
    WHERE f.annotated = 1
    WINDOW w AS (PARTITION BY s.site_id ORDER BY d.full_date, f.snapshot_id)
),
moves AS (
    SELECT p.text_status,
           p.snapshot_id,
           pm.family,                                         -- C2 family level
           ABS(cur.valued - prv.valued) AS valued_move
    FROM pairs AS p
    JOIN fact_parameter_annotation AS cur ON cur.snapshot_id = p.snapshot_id
    JOIN fact_parameter_annotation AS prv
      ON prv.snapshot_id = p.prev_id
     AND prv.parameter_key = cur.parameter_key
    JOIN dim_parameter AS pm ON pm.parameter_key = cur.parameter_key
    WHERE p.prev_id IS NOT NULL
)
SELECT family,                                                -- C2
       COUNT(DISTINCT CASE WHEN text_status = 'same' THEN snapshot_id END) AS same_pairs,           -- C3 pivot
       ROUND(AVG(CASE WHEN text_status = 'same' THEN valued_move END), 1) AS same_text_move,         -- C3
       COUNT(DISTINCT CASE WHEN text_status = 'changed' THEN snapshot_id END) AS changed_pairs,     -- C3
       ROUND(AVG(CASE WHEN text_status = 'changed' THEN valued_move END), 1) AS changed_text_move   -- C3
FROM moves
GROUP BY family
ORDER BY family;
