-- ============================================================================
-- PROJECT: Organizational Effectiveness, Workforce Cost & Attrition Analytics
-- SCRIPT:  02_staging_dq_audit.sql
-- ENGINE:  PostgreSQL 14+
-- ORDER:   Step 2 of 6 (Run AFTER 01_staging_ingestion.sql, BEFORE 03_star_schema_etl.sql)
-- PURPOSE: Pre-ETL exploratory Data Quality (DQ) profiling across staging tables
--          (DQ-01 through DQ-09). Post-load checks (DQ-04 & DQ-10) execute at
--          the end of 03_star_schema_etl.sql.
--
-- NOTE: Exception queries return ONLY failing rows (0 rows = passed check).
-- ============================================================================


-- ============================================================================
-- DQ-01 (Check 1A): COMPLETENESS — MANDATORY KEYS, DATES & FINANCIALS
-- Goal: Detect NULL or blank values in critical relationship and KPI columns
--       (empid, deptid, managerid, salary, dateofhire).
-- Pass Criteria: 0 rows (or fallback mapping required for managerid = 9999).
-- ============================================================================
SELECT
    empid,
    TRIM(employee_name) AS employee_name,
    TRIM(department) AS department,
    deptid,
    managername,
    managerid,
    salary,
    dateofhire
FROM stg_hr_employees_raw
WHERE empid IS NULL
   OR deptid IS NULL
   OR managerid IS NULL
   OR salary IS NULL
   OR NULLIF(TRIM(dateofhire), '') IS NULL;


-- ============================================================================
-- DQ-02 (Check 1B): COMPLETENESS — CONDITIONAL EXIT CONSISTENCY
-- Goal: Ensure termination_date is populated if—and only if—employee status
--       is inactive/terminated.
-- Pass Criteria: 0 rows.
-- ============================================================================
SELECT
    empid,
    TRIM(employee_name) AS employee_name,
    TRIM(employmentstatus) AS employment_status,
    dateoftermination
FROM stg_hr_employees_raw
WHERE (TRIM(employmentstatus) = 'Active'
       AND NULLIF(TRIM(dateoftermination), '') IS NOT NULL)
   OR (TRIM(employmentstatus) <> 'Active'
       AND NULLIF(TRIM(dateoftermination), '') IS NULL);


-- ============================================================================
-- DQ-03 (Check 2A): UNIQUENESS — PRIMARY & COMPOSITE KEY STAGING GRAIN
-- Goal: Ensure primary keys in both staging tables have 1 row per entity
--       prior to enforcing PRIMARY KEY constraints in the star schema.
-- Pass Criteria: 0 rows (if >0, deduplicate via DISTINCT ON during ETL).
-- ============================================================================
-- DQ-03a. Employee staging primary key uniqueness
SELECT
    empid,
    COUNT(*) AS duplicate_count
FROM stg_hr_employees_raw
GROUP BY empid
HAVING COUNT(*) > 1
ORDER BY duplicate_count DESC;

-- DQ-03b. Finance budget staging composite key uniqueness
SELECT
    department_id,
    fiscal_year,
    COUNT(*) AS duplicate_count
FROM stg_dept_finance_budgets
GROUP BY department_id, fiscal_year
HAVING COUNT(*) > 1
ORDER BY department_id, fiscal_year;


-- ============================================================================
-- DQ-05 (Check 3A): FORMATTING — LEADING & TRAILING WHITESPACE
-- Goal: Identify invisible padding spaces in text fields (e.g., "Production   ")
--       that break joins and GROUP BY aggregations.
-- Pass Criteria: 0 rows (remediated via TRIM() during ETL).
-- ============================================================================
SELECT
    empid,
    employee_name,
    department,
    position,
    LENGTH(department) AS raw_dept_len,
    LENGTH(TRIM(department)) AS clean_dept_len,
    LENGTH(employee_name) AS raw_name_len,
    LENGTH(TRIM(employee_name)) AS clean_name_len,
    LENGTH(position) AS raw_pos_len,
    LENGTH(TRIM(position)) AS clean_pos_len
FROM stg_hr_employees_raw
WHERE LENGTH(department) <> LENGTH(TRIM(department))
   OR LENGTH(employee_name) <> LENGTH(TRIM(employee_name))
   OR LENGTH(position) <> LENGTH(TRIM(position));


-- ============================================================================
-- DQ-06 (Check 3B): FORMATTING — CATEGORICAL EXIT PROFILING
-- Goal: Audit all distinct status and exit reasons to prevent unmapped
--       categories in Voluntary vs. Involuntary KPIs.
-- Pass Criteria: Every distinct combination mapped to Active/Voluntary/Involuntary.
-- ============================================================================
SELECT
    TRIM(employmentstatus) AS status,
    TRIM(termreason) AS reason,
    COUNT(*) AS headcount
FROM stg_hr_employees_raw
GROUP BY 1, 2
ORDER BY 1, 3 DESC;


-- ============================================================================
-- DQ-07 (Check 4A): DOMAIN VALIDITY — 2-DIGIT CENTURY & DATE ORDER
-- Goal: Catch 2-digit birth years parsed into the future (e.g., 68 -> 2068)
--       and verify termination_date >= hire_date.
-- Pass Criteria: 0 rows after subtracting 100 years on future-parsed DOBs.
-- ============================================================================
SELECT
    empid,
    TRIM(employee_name) AS employee_name,
    dob,
    dateofhire,
    dateoftermination
FROM stg_hr_employees_raw
WHERE TO_DATE(TRIM(dob), 'MM/DD/YY') > DATE '2005-01-01'
   OR (NULLIF(TRIM(dateoftermination), '') IS NOT NULL
       AND TO_DATE(TRIM(dateoftermination), 'MM/DD/YYYY')
         < TO_DATE(TRIM(dateofhire), 'MM/DD/YYYY'));


-- ============================================================================
-- DQ-08 (Check 4B): DOMAIN VALIDITY — NUMERIC METRIC BOUNDS
-- Goal: Validate that salaries, survey scales (1-5), and absence counts fall
--       within realistic business thresholds.
-- Pass Criteria: 0 rows.
-- ============================================================================
SELECT
    empid,
    TRIM(employee_name) AS employee_name,
    salary,
    engagementsurvey,
    empsatisfaction,
    absences
FROM stg_hr_employees_raw
WHERE salary <= 0
   OR absences < 0
   OR engagementsurvey NOT BETWEEN 1.0 AND 5.0
   OR empsatisfaction NOT BETWEEN 1 AND 5;


-- ============================================================================
-- DQ-09 (Check 5A): REFERENTIAL INTEGRITY — ID-TO-LABEL 1:1 COLLISION
-- Goal: Confirm every source ID (deptid) maps to strictly one text label.
--       Reveals deptid = 1 ('Admin Offices' vs. 'Software Engineering' 10131)
--       and deptid = 6 ('Sales' vs. 'Production' 10311).
-- Pass Criteria: 1 label per ID (remediated by joining on cleaned department_name).
-- ============================================================================
SELECT
    deptid,
    TRIM(department) AS dept_name,
    COUNT(*) AS rows_cnt
FROM stg_hr_employees_raw
GROUP BY deptid, TRIM(department)
ORDER BY deptid, rows_cnt DESC;

-- Drill-down into colliding records on deptid = 1 and deptid = 6
SELECT
    empid,
    TRIM(employee_name) AS employee_name,
    deptid,
    TRIM(department) AS dept_name,
    TRIM(position) AS position
FROM stg_hr_employees_raw
WHERE deptid IN (1, 6)
ORDER BY deptid, dept_name, empid;
