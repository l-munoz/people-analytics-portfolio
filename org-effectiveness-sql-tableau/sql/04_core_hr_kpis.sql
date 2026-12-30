-- ============================================================================
-- PROJECT: Organizational Effectiveness, Workforce Cost & Attrition Analytics
-- SCRIPT:  04_core_hr_kpis.sql
-- ENGINE:  PostgreSQL 14+
-- ORDER:   Step 4 of 6 (Run AFTER 03_star_schema_etl.sql, BEFORE 05_financial_org_effectiveness.sql)
-- PURPOSE: Create standardized PostgreSQL views for core People Analytics KPIs:
--          1. vw_annual_headcount_turnover    (Longitudinal HC, Hires, Exits, Turnover & Retention %)
--          2. vw_department_org_effectiveness (Dept HC, Span of Control, Mean vs Median Tenure, Engagement)
--          3. vw_manager_span_and_health      (Manager Span of Control, Team Attrition & Absence Hotspots)
--          4. vw_attrition_drivers_channels   (Voluntary vs Involuntary Exit Reasons & Hiring Channels)
-- ============================================================================

-- 0. CLEAN SLATE FOR VIEWS
DROP VIEW IF EXISTS vw_attrition_drivers_channels CASCADE;
DROP VIEW IF EXISTS vw_manager_span_and_health CASCADE;
DROP VIEW IF EXISTS vw_department_org_effectiveness CASCADE;
DROP VIEW IF EXISTS vw_annual_headcount_turnover CASCADE;

-- ============================================================================
-- VIEW 1: LONGITUDINAL HEADCOUNT, TURNOVER & COHORT RETENTION (2006 - 2019)
-- Uses a calendar date spine (generate_series) so active snapshots and cohort
-- retention are evaluated accurately across every historical year.
-- ============================================================================
CREATE VIEW vw_annual_headcount_turnover AS
WITH year_spine AS (
    SELECT
        yr AS calendar_year,
        MAKE_DATE(yr, 1, 1)   AS year_start,
        MAKE_DATE(yr, 12, 31) AS year_end
    FROM generate_series(
        (SELECT EXTRACT(YEAR FROM MIN(hire_date))::INT FROM dim_employees),
        (SELECT EXTRACT(YEAR FROM GREATEST(MAX(hire_date), MAX(termination_date)))::INT FROM dim_employees)
    ) AS yr
),
yearly_movements AS (
    SELECT
        y.calendar_year,
        y.year_start,
        y.year_end,
        -- Beginning Headcount: Active strictly prior to Jan 1
        COUNT(e.emp_id) FILTER (
            WHERE e.hire_date < y.year_start
              AND (e.termination_date IS NULL OR e.termination_date >= y.year_start)
        ) AS beginning_headcount,
        -- New Hires during calendar year
        COUNT(e.emp_id) FILTER (
            WHERE e.hire_date BETWEEN y.year_start AND y.year_end
        ) AS new_hires,
        -- Total Separations during calendar year
        COUNT(e.emp_id) FILTER (
            WHERE e.termination_date BETWEEN y.year_start AND y.year_end
        ) AS total_separations,
        -- Voluntary Separations
        COUNT(e.emp_id) FILTER (
            WHERE e.termination_date BETWEEN y.year_start AND y.year_end
              AND e.exit_category = 'Voluntary'
        ) AS voluntary_separations,
        -- Involuntary Separations
        COUNT(e.emp_id) FILTER (
            WHERE e.termination_date BETWEEN y.year_start AND y.year_end
              AND e.exit_category = 'Involuntary'
        ) AS involuntary_separations,
        -- Ending Headcount as of Dec 31
        COUNT(e.emp_id) FILTER (
            WHERE e.hire_date <= y.year_end
              AND (e.termination_date IS NULL OR e.termination_date > y.year_end)
        ) AS ending_headcount,
        -- Retained from Beginning Cohort (excludes mid-year hires)
        COUNT(e.emp_id) FILTER (
            WHERE e.hire_date < y.year_start
              AND (e.termination_date IS NULL OR e.termination_date > y.year_end)
        ) AS retained_from_start_cohort
    FROM year_spine y
    CROSS JOIN dim_employees e
    GROUP BY y.calendar_year, y.year_start, y.year_end
)
SELECT
    calendar_year,
    beginning_headcount,
    new_hires,
    total_separations,
    voluntary_separations,
    involuntary_separations,
    ending_headcount,
    ROUND((beginning_headcount + ending_headcount) / 2.0, 1) AS avg_headcount,
    ROUND(
        (total_separations::NUMERIC / NULLIF((beginning_headcount + ending_headcount) / 2.0, 0)) * 100,
        2
    ) AS overall_turnover_rate_pct,
    ROUND(
        (voluntary_separations::NUMERIC / NULLIF((beginning_headcount + ending_headcount) / 2.0, 0)) * 100,
        2
    ) AS voluntary_turnover_rate_pct,
    ROUND(
        (involuntary_separations::NUMERIC / NULLIF((beginning_headcount + ending_headcount) / 2.0, 0)) * 100,
        2
    ) AS involuntary_turnover_rate_pct,
    ROUND(
        (retained_from_start_cohort::NUMERIC / NULLIF(beginning_headcount, 0)) * 100,
        2
    ) AS cohort_retention_rate_pct
FROM yearly_movements
ORDER BY calendar_year;


-- ============================================================================
-- VIEW 2: DEPARTMENT ORGANIZATIONAL EFFECTIVENESS & TENURE DISTRIBUTION
-- Anchors tenure calculations to dataset reference date (MAX(hire_date)) so
-- historical snapshot tenure remains realistic and immune to system clock drift.
-- ============================================================================
CREATE VIEW vw_department_org_effectiveness AS
WITH ref_date AS (
    SELECT GREATEST(MAX(hire_date), MAX(termination_date)) AS snapshot_date
    FROM dim_employees
)
SELECT
    d.department_id,
    d.department_name,
    COUNT(e.emp_id) AS total_historical_records,
    COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Active') AS active_headcount,
    COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Voluntary') AS voluntary_exits,
    COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Involuntary') AS involuntary_exits,
    -- Span of Control: Active Employees / Distinct Active People Managers in Dept
    COUNT(DISTINCT e.manager_id) FILTER (
        WHERE e.exit_category = 'Active' AND e.manager_id <> 9999
    ) AS active_managers,
    ROUND(
        COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Active')::NUMERIC /
        NULLIF(COUNT(DISTINCT e.manager_id) FILTER (WHERE e.exit_category = 'Active' AND e.manager_id <> 9999), 0),
        2
    ) AS avg_span_of_control,
    -- Tenure Distribution (Mean vs Median via PERCENTILE_CONT)
    ROUND(
        AVG((r.snapshot_date - e.hire_date) / 365.25) FILTER (WHERE e.exit_category = 'Active'),
        2
    ) AS active_avg_tenure_years,
    ROUND(
        (PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY (r.snapshot_date - e.hire_date) / 365.25)
            FILTER (WHERE e.exit_category = 'Active'))::NUMERIC,
        2
    ) AS active_median_tenure_years,
    -- Engagement, Satisfaction & Unplanned Absences (Active Workforce)
    ROUND(AVG(e.engagement_score) FILTER (WHERE e.exit_category = 'Active'), 2) AS avg_engagement_score,
    ROUND(AVG(e.satisfaction_score) FILTER (WHERE e.exit_category = 'Active'), 2) AS avg_satisfaction_score,
    ROUND(AVG(e.absences_days) FILTER (WHERE e.exit_category = 'Active'), 1) AS avg_absence_days
FROM dim_departments d
CROSS JOIN ref_date r
LEFT JOIN dim_employees e
    ON d.department_id = e.department_id
GROUP BY d.department_id, d.department_name
ORDER BY active_headcount DESC;


-- ============================================================================
-- VIEW 3: MANAGER SPAN OF CONTROL & TEAM HEALTH HOTSPOTS
-- Evaluates individual manager span of control alongside voluntary attrition
-- and team engagement to identify leadership coaching opportunities.
-- ============================================================================
CREATE VIEW vw_manager_span_and_health AS
SELECT
    m.manager_id,
    m.manager_name,
    d.department_name AS primary_department,
    COUNT(e.emp_id) AS total_team_records,
    COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Active') AS active_direct_reports,
    CASE
        WHEN COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Active') = 0 THEN 'Inactive / No Active Reports'
        WHEN COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Active') < 5 THEN 'Narrow (<5)'
        WHEN COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Active') <= 12 THEN 'Optimal (5-12)'
        ELSE 'Wide (>12)'
    END AS span_of_control_tier,
    COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Voluntary') AS team_voluntary_exits,
    ROUND(
        (COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Voluntary')::NUMERIC /
         NULLIF(COUNT(e.emp_id), 0)) * 100,
        1
    ) AS historical_voluntary_attrition_pct,
    ROUND(AVG(e.engagement_score), 2) AS team_avg_engagement,
    ROUND(AVG(e.satisfaction_score), 2) AS team_avg_satisfaction,
    ROUND(AVG(e.absences_days), 1) AS team_avg_absences
FROM dim_managers m
JOIN dim_departments d
    ON m.primary_department_id = d.department_id
LEFT JOIN dim_employees e
    ON m.manager_id = e.manager_id
WHERE m.manager_id <> 9999
GROUP BY m.manager_id, m.manager_name, d.department_name
ORDER BY active_direct_reports DESC, historical_voluntary_attrition_pct DESC;


-- ============================================================================
-- VIEW 4: ATTRITION DRIVERS & RECRUITMENT CHANNEL EFFECTIVENESS
-- Profiles separation reasons and hiring source quality (retention & engagement).
-- ============================================================================
CREATE VIEW vw_attrition_drivers_channels AS
SELECT
    'Exit Reason' AS analysis_dimension,
    e.exit_category AS category_group,
    e.term_reason AS dimension_value,
    COUNT(e.emp_id) AS employee_count,
    ROUND((COUNT(e.emp_id)::NUMERIC / SUM(COUNT(e.emp_id)) OVER (PARTITION BY e.exit_category)) * 100, 1) AS share_within_group_pct,
    ROUND(AVG(e.annual_base_salary_usd), 2) AS avg_base_salary_usd,
    ROUND(AVG(e.engagement_score), 2) AS avg_engagement_score,
    ROUND(AVG(e.absences_days), 1) AS avg_absence_days
FROM dim_employees e
WHERE e.exit_category <> 'Active'
GROUP BY e.exit_category, e.term_reason

UNION ALL

SELECT
    'Recruitment Channel' AS analysis_dimension,
    'All Hires' AS category_group,
    e.recruitment_source AS dimension_value,
    COUNT(e.emp_id) AS employee_count,
    ROUND((COUNT(e.emp_id)::NUMERIC / SUM(COUNT(e.emp_id)) OVER ()) * 100, 1) AS share_within_group_pct,
    ROUND(AVG(e.annual_base_salary_usd), 2) AS avg_base_salary_usd,
    ROUND(AVG(e.engagement_score), 2) AS avg_engagement_score,
    ROUND(AVG(e.absences_days), 1) AS avg_absence_days
FROM dim_employees e
GROUP BY e.recruitment_source
ORDER BY analysis_dimension, category_group, employee_count DESC;
