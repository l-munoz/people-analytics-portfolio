-- ============================================================================
-- PROJECT: Organizational Effectiveness, Workforce Cost & Attrition Analytics
-- SCRIPT:  03_star_schema_etl.sql
-- ENGINE:  PostgreSQL 14+
-- ORDER:   Step 3 of 6 (Run AFTER 02_staging_dq_audit.sql, BEFORE 04_core_hr_kpis.sql)
-- PURPOSE: Create normalized star-schema tables (dim_* & fact_*), remediate
--          DQ-01..DQ-09 during ETL load, and execute post-load validation
--          checks (DQ-04 & DQ-10).
-- ============================================================================

-- 0. DROP EXISTING STAR SCHEMA TABLES (IDEMPOTENT RE-BUILD)
DROP TABLE IF EXISTS fact_dept_finance_budgets CASCADE;
DROP TABLE IF EXISTS dim_employees CASCADE;
DROP TABLE IF EXISTS dim_managers CASCADE;
DROP TABLE IF EXISTS dim_departments CASCADE;

-- ============================================================================
-- 1. DIMENSION & FACT DDL (Data Definition Language) DEFINITIONS
-- ============================================================================

-- 1A. Department Dimension (Includes Employer Tax & Benefits Load Factors)
CREATE TABLE dim_departments (
    department_id               INTEGER PRIMARY KEY,
    department_name             TEXT NOT NULL UNIQUE,
    employer_tax_benefit_rate   NUMERIC(4, 3) NOT NULL CHECK (employer_tax_benefit_rate >= 0)
);

-- 1B. Manager Dimension (Supports Span of Control & Leadership Hierarchy)
CREATE TABLE dim_managers (
    manager_id                  INTEGER PRIMARY KEY,
    manager_name                TEXT NOT NULL,
    primary_department_id       INTEGER REFERENCES dim_departments(department_id)
);

-- 1C. Employee Dimension (Core Cleaned HRIS Master Table)
CREATE TABLE dim_employees (
    emp_id                      INTEGER PRIMARY KEY,
    employee_name               TEXT NOT NULL,
    department_id               INTEGER NOT NULL REFERENCES dim_departments(department_id),
    manager_id                  INTEGER NOT NULL REFERENCES dim_managers(manager_id),
    position                    TEXT NOT NULL,
    gender                      TEXT NOT NULL,
    race_desc                   TEXT,
    state                       TEXT,
    birth_date                  DATE,
    hire_date                   DATE NOT NULL,
    termination_date            DATE,
    employment_status           TEXT NOT NULL,
    exit_category               TEXT NOT NULL CHECK (exit_category IN ('Active', 'Voluntary', 'Involuntary')),
    term_reason                 TEXT NOT NULL,
    annual_base_salary_usd      NUMERIC(10, 2) NOT NULL CHECK (annual_base_salary_usd > 0),
    performance_score           TEXT,
    engagement_score            NUMERIC(3, 2) CHECK (engagement_score BETWEEN 1.0 AND 5.0),
    satisfaction_score          INTEGER CHECK (satisfaction_score BETWEEN 1 AND 5),
    special_projects_count      INTEGER DEFAULT 0,
    days_late_last_30           INTEGER DEFAULT 0,
    absences_days               INTEGER DEFAULT 0 CHECK (absences_days >= 0),
    recruitment_source          TEXT NOT NULL,
    CONSTRAINT chk_valid_dates CHECK (termination_date IS NULL OR termination_date >= hire_date)
);

-- 1D. Departmental Finance & Recruiting Budgets Fact Table
CREATE TABLE fact_dept_finance_budgets (
    department_id                   INTEGER REFERENCES dim_departments(department_id),
    fiscal_year                     INTEGER NOT NULL,
    annual_revenue_usd              NUMERIC(14, 2) NOT NULL,
    contingent_contractor_spend_usd NUMERIC(12, 2) NOT NULL,
    hr_recruiting_overhead_usd      NUMERIC(12, 2) NOT NULL,
    PRIMARY KEY (department_id, fiscal_year)
);

-- ============================================================================
-- 2. ETL TRANSFORMATION & QUALITY REMEDIATION
-- ============================================================================
BEGIN;

-- Step 2.1: Populate dim_departments
--   * DQ-09: Seed canonical 6-department master table to resolve source ID collisions:
--            - deptid = 1 assigned to both 'Admin Offices' and 'Software Engineering' (empid 10131)
--            - deptid = 6 assigned to both 'Sales' and 'Production' (empid 10311)
--   * Business Rule: Assign statutory employer payroll tax & benefits load rates by function
INSERT INTO dim_departments (department_id, department_name, employer_tax_benefit_rate)
VALUES
    (1, 'Admin Offices',        0.230),  -- 23.0% standard corporate benefits load
    (2, 'Executive Office',     0.280),  -- 28.0% executive benefits & insurance package
    (3, 'IT/IS',                0.250),  -- 25.0% payroll taxes, 401k match & health benefits
    (4, 'Production',           0.220),  -- 22.0% payroll taxes, workers comp & medical
    (5, 'Sales',                0.235),  -- 23.5% payroll taxes & commission benefit load
    (6, 'Software Engineering', 0.260);  -- 26.0% enhanced tech benefits & pension match

-- Step 2.2: Populate dim_managers
--   * DQ-01: Map missing manager_id records to root executive node (9999)
--   * DQ-05: Trim whitespace from manager names
--   * DQ-09: Resolve department_id from cleaned department label so primary_department_id is accurate
INSERT INTO dim_managers (manager_id, manager_name, primary_department_id)
WITH manager_dept_counts AS (
    SELECT
        COALESCE(s.managerid, 9999) AS clean_manager_id,
        COALESCE(NULLIF(TRIM(s.managername), ''), 'Executive Leadership') AS clean_manager_name,
        d.department_id,
        COUNT(*) AS emp_cnt,
        ROW_NUMBER() OVER (
            PARTITION BY COALESCE(s.managerid, 9999)
            ORDER BY COUNT(*) DESC, d.department_id ASC
        ) AS rn
    FROM stg_hr_employees_raw s
    JOIN dim_departments d
        ON TRIM(s.department) = d.department_name
    GROUP BY 1, 2, 3
)
SELECT
    clean_manager_id,
    clean_manager_name,
    department_id
FROM manager_dept_counts
WHERE rn = 1
ORDER BY clean_manager_id;

-- Step 2.3: Populate dim_employees
--   * DQ-01 & DQ-02: Filter valid keys and align exit status with termination_date
--   * DQ-03: Deduplicate on s.empid via DISTINCT ON to guard against repeated batch loads
--   * DQ-05: Trim whitespace across all string fields
--   * DQ-06: Standardize Voluntary vs. Involuntary exit classification
--   * DQ-07: Standardize birth_date (century validation), hire_date, and termination_date
--   * DQ-08: Enforce numeric domain bounds via table CHECK constraints
--   * DQ-09 & DQ-10: Join to dim_departments on trimmed department_name & validate FK integrity
INSERT INTO dim_employees (
    emp_id,
    employee_name,
    department_id,
    manager_id,
    position,
    gender,
    race_desc,
    state,
    birth_date,
    hire_date,
    termination_date,
    employment_status,
    exit_category,
    term_reason,
    annual_base_salary_usd,
    performance_score,
    engagement_score,
    satisfaction_score,
    special_projects_count,
    days_late_last_30,
    absences_days,
    recruitment_source
)
SELECT DISTINCT ON (s.empid)
    s.empid AS emp_id,
    TRIM(s.employee_name) AS employee_name,
    d.department_id AS department_id,
    COALESCE(s.managerid, 9999) AS manager_id,
    TRIM(s.position) AS position,
    TRIM(s.sex) AS gender,
    TRIM(s.racedesc) AS race_desc,
    TRIM(s.state) AS state,
    -- DQ-07a: Fix 2-digit birth years parsed into the future (e.g., 2068 -> 1968)
    CASE
        WHEN NULLIF(TRIM(s.dob), '') IS NULL THEN NULL
        WHEN TO_DATE(TRIM(s.dob), 'MM/DD/YY') > DATE '2005-01-01'
            THEN (TO_DATE(TRIM(s.dob), 'MM/DD/YY') - INTERVAL '100 years')::DATE
        ELSE TO_DATE(TRIM(s.dob), 'MM/DD/YY')
    END AS birth_date,
    -- DQ-07b: Standardize Hire Date
    TO_DATE(TRIM(s.dateofhire), 'MM/DD/YYYY') AS hire_date,
    -- DQ-07c: Standardize Termination Date
    CASE
        WHEN NULLIF(TRIM(s.dateoftermination), '') IS NULL THEN NULL
        ELSE TO_DATE(TRIM(s.dateoftermination), 'MM/DD/YYYY')
    END AS termination_date,
    TRIM(s.employmentstatus) AS employment_status,
    -- DQ-06: Standardize Voluntary vs. Involuntary Exit Classification
    CASE
        WHEN NULLIF(TRIM(s.dateoftermination), '') IS NULL
             AND TRIM(s.employmentstatus) = 'Active' THEN 'Active'
        WHEN TRIM(s.employmentstatus) = 'Voluntarily Terminated'
             OR TRIM(s.termreason) IN (
                 'Another position', 'More money', 'Unhappy', 'Career change',
                 'Return to school', 'Relocation out of area', 'Retiring',
                 'Maternity leave - did not return', 'Medical issues', 'Military'
             ) THEN 'Voluntary'
        ELSE 'Involuntary'
    END AS exit_category,
    COALESCE(NULLIF(TRIM(s.termreason), ''), 'N/A-StillEmployed') AS term_reason,
    s.salary AS annual_base_salary_usd,
    TRIM(s.performancescore) AS performance_score,
    s.engagementsurvey AS engagement_score,
    s.empsatisfaction AS satisfaction_score,
    COALESCE(s.specialprojectscount, 0) AS special_projects_count,
    COALESCE(s.dayslatelast30, 0) AS days_late_last_30,
    COALESCE(s.absences, 0) AS absences_days,
    TRIM(s.recruitmentsource) AS recruitment_source
FROM stg_hr_employees_raw s
JOIN dim_departments d
    ON TRIM(s.department) = d.department_name
WHERE s.empid IS NOT NULL
ORDER BY s.empid;

-- Step 2.4: Populate fact_dept_finance_budgets (DQ-03 & DQ-04: Deduplicate on composite PK)
INSERT INTO fact_dept_finance_budgets (
    department_id,
    fiscal_year,
    annual_revenue_usd,
    contingent_contractor_spend_usd,
    hr_recruiting_overhead_usd
)
SELECT DISTINCT ON (department_id, fiscal_year)
    department_id,
    fiscal_year,
    annual_revenue_usd,
    contingent_contractor_spend_usd,
    hr_recruiting_overhead_usd
FROM stg_dept_finance_budgets
WHERE department_id IS NOT NULL
ORDER BY department_id, fiscal_year;

COMMIT;

-- ============================================================================
-- 3. POST-LOAD DATA QUALITY VERIFICATION (DQ-04 & DQ-10)
-- ============================================================================

-- 3A. Table Row Counts & Exit Category Distribution
SELECT 'dim_departments' AS table_name, COUNT(*) AS row_count FROM dim_departments
UNION ALL
SELECT 'dim_managers', COUNT(*) FROM dim_managers
UNION ALL
SELECT 'dim_employees', COUNT(*) FROM dim_employees
UNION ALL
SELECT 'fact_dept_finance_budgets', COUNT(*) FROM fact_dept_finance_budgets;

SELECT
    exit_category,
    employment_status,
    COUNT(*) AS headcount
FROM dim_employees
GROUP BY 1, 2
ORDER BY 1, 3 DESC;

-- 3B. DQ-04 Check (Check 2B): Fact Table Composite Grain Integrity (Expected: 0 rows)
SELECT
    department_id,
    fiscal_year,
    COUNT(*) AS duplicate_rows
FROM fact_dept_finance_budgets
GROUP BY department_id, fiscal_year
HAVING COUNT(*) > 1;

-- 3C. DQ-10 Check (Check 5B): Orphaned Foreign Keys & Zero Dropped Rows Reconciliation
SELECT
    e.emp_id,
    e.department_id,
    e.manager_id
FROM dim_employees e
LEFT JOIN dim_departments d ON e.department_id = d.department_id
LEFT JOIN dim_managers m ON e.manager_id = m.manager_id
WHERE d.department_id IS NULL
   OR m.manager_id IS NULL;

SELECT
    (SELECT COUNT(DISTINCT empid) FROM stg_hr_employees_raw) AS distinct_staging_employees,
    (SELECT COUNT(*) FROM dim_employees) AS loaded_dim_employees,
    (SELECT COUNT(DISTINCT empid) FROM stg_hr_employees_raw) - (SELECT COUNT(*) FROM dim_employees) AS dropped_rows_diff;
