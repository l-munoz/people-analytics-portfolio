-- ============================================================================
-- PROJECT: Organizational Effectiveness, Workforce Cost & Attrition Analytics
-- SCRIPT:  01_staging_ingestion.sql
-- ENGINE:  PostgreSQL 14+
-- ORDER:   Step 1 of 6 (Run BEFORE 02_staging_dq_audit.sql)
-- PURPOSE: Create raw staging tables (stg_*) and load unmodified source CSVs
--          (HRDataset_v14.csv & dept_finance_budgets.csv) for profiling.
-- ============================================================================

-- 0. CLEAN SLATE (DROP ALL DOWNSTREAM & STAGING OBJECTS)
DROP TABLE IF EXISTS fact_dept_finance_budgets CASCADE;
DROP TABLE IF EXISTS dim_employees CASCADE;
DROP TABLE IF EXISTS dim_managers CASCADE;
DROP TABLE IF EXISTS dim_departments CASCADE;
DROP TABLE IF EXISTS stg_hr_employees_raw CASCADE;
DROP TABLE IF EXISTS stg_dept_finance_budgets CASCADE;

-- ============================================================================
-- 1. CREATE RAW STAGING TABLES
-- ============================================================================
-- Exact 36-column alignment with Kaggle HRDataset_v14.csv
CREATE TABLE stg_hr_employees_raw (
    employee_name               TEXT,
    empid                       INTEGER,
    marriedid                   INTEGER,
    maritalstatusid             INTEGER,
    genderid                    INTEGER,
    empstatusid                 INTEGER,
    deptid                      INTEGER,
    perfscoreid                 INTEGER,
    fromdiversityjobfairid      INTEGER,
    salary                      NUMERIC(12, 2),
    termd                       INTEGER,
    positionid                  INTEGER,
    position                    TEXT,
    state                       TEXT,
    zip                         TEXT,
    dob                         TEXT,
    sex                         TEXT,
    maritaldesc                 TEXT,
    citizendesc                 TEXT,
    hispaniclatino              TEXT,
    racedesc                    TEXT,
    dateofhire                  TEXT,
    dateoftermination           TEXT,
    termreason                  TEXT,
    employmentstatus            TEXT,
    department                  TEXT,
    managername                 TEXT,
    managerid                   INTEGER,
    recruitmentsource           TEXT,
    performancescore            TEXT,
    engagementsurvey            NUMERIC(4, 2),
    empsatisfaction             INTEGER,
    specialprojectscount        INTEGER,
    lastperformancereview_date  TEXT,
    dayslatelast30              INTEGER,
    absences                    INTEGER
);

-- Supplemental 6-row departmental revenue & recruiting overhead lookup table
CREATE TABLE stg_dept_finance_budgets (
    department_id                   INTEGER,
    department_name                 TEXT,
    fiscal_year                     INTEGER,
    annual_revenue_usd              NUMERIC(14, 2),
    contingent_contractor_spend_usd NUMERIC(12, 2),
    hr_recruiting_overhead_usd      NUMERIC(12, 2)
);

-- ============================================================================
-- 2. LOAD SOURCE CSV FILES (RUN IN PGADMIN PSQL TOOL OR PSQL CLI)
-- ============================================================================
-- Replace 'data/raw/...' with your local absolute path if running outside repo root:
--
-- \copy stg_hr_employees_raw FROM 'data/raw/HRDataset_v14.csv' WITH (FORMAT csv, HEADER true, ENCODING 'LATIN1');
-- \copy stg_dept_finance_budgets FROM 'data/raw/dept_finance_budgets.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

-- ============================================================================
-- 3. QUICK INGESTION ROW-COUNT CHECK
-- ============================================================================
SELECT 'stg_hr_employees_raw' AS staging_table, COUNT(*) AS raw_rows FROM stg_hr_employees_raw
UNION ALL
SELECT 'stg_dept_finance_budgets', COUNT(*) FROM stg_dept_finance_budgets;
