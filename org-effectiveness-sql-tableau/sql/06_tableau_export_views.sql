-- ============================================================================
-- PROJECT: Organizational Effectiveness, Workforce Cost & Attrition Analytics
-- SCRIPT:  06_tableau_export_views.sql
-- ENGINE:  PostgreSQL 14+
-- ORDER:   Step 6 of 6 (Run AFTER 05_financial_org_effectiveness.sql)
-- PURPOSE: Create clean, BI-ready views and provide CSV export commands
--          for Tableau Public (data/processed/*.csv).
--
-- TABLEAU PUBLIC DATA SOURCES GENERATED:
--   1. vw_tableau_executive_kpis          -> data/processed/vw_executive_kpis.csv
--   2. vw_tableau_dept_cost_effectiveness -> data/processed/vw_department_cost_efficiency.csv
--   3. vw_tableau_employee_detail         -> data/processed/vw_employee_detail.csv
-- ============================================================================

DROP VIEW IF EXISTS vw_tableau_employee_detail CASCADE;
DROP VIEW IF EXISTS vw_tableau_dept_cost_effectiveness CASCADE;
DROP VIEW IF EXISTS vw_tableau_executive_kpis CASCADE;

-- ============================================================================
-- 1. VIEW FOR TABLEAU EXECUTIVE KPI BANNER CARDS
-- ============================================================================
CREATE VIEW vw_tableau_executive_kpis AS
SELECT * FROM vw_executive_summary_kpis;

-- ============================================================================
-- 2. VIEW FOR TABLEAU DEPARTMENT COST & EFFECTIVENESS
-- Combines financial cost metrics with organizational effectiveness KPIs at
-- the department grain for scatter plots, stacked cost bars, and scorecards.
-- ============================================================================
CREATE VIEW vw_tableau_dept_cost_effectiveness AS
SELECT
    f.department_id,
    f.department_name,
    f.fiscal_year,
    f.active_fte,
    o.active_managers,
    o.avg_span_of_control,
    o.active_avg_tenure_years,
    o.active_median_tenure_years,
    o.avg_engagement_score,
    o.avg_satisfaction_score,
    o.avg_absence_days,
    o.voluntary_exits,
    o.involuntary_exits,
    f.employer_tax_benefit_rate,
    f.active_base_payroll_usd,
    f.employer_tax_benefits_usd,
    f.active_employer_cost_usd,
    f.contingent_contractor_spend_usd,
    f.hr_recruiting_overhead_usd,
    f.total_cost_of_workforce_tcow_usd,
    f.employer_cost_per_fte_usd,
    f.tcow_per_fte_usd,
    f.annual_revenue_usd,
    f.revenue_per_fte_usd,
    f.human_capital_roi_ratio,
    f.recent_hires_count,
    f.cost_per_hire_usd
FROM vw_department_cost_efficiency f
JOIN vw_department_org_effectiveness o
    ON f.department_id = o.department_id
ORDER BY f.total_cost_of_workforce_tcow_usd DESC;

-- ============================================================================
-- 3. VIEW FOR TABLEAU EMPLOYEE DETAIL & INTERACTIVE CROSS-FILTERING
-- Exposes the cleaned 311-row employee star schema joined to departments and
-- managers so Tableau visuals cross-filter dynamically across every slice.
-- ============================================================================
CREATE VIEW vw_tableau_employee_detail AS
SELECT
    e.emp_id,
    e.employee_name,
    d.department_name,
    m.manager_name,
    e.position,
    e.gender,
    e.hire_date,
    e.termination_date,
    e.employment_status,
    e.exit_category,
    e.term_reason,
    e.annual_base_salary_usd,
    ROUND(e.annual_base_salary_usd * (1 + d.employer_tax_benefit_rate), 2) AS loaded_employer_cost_usd,
    e.performance_score,
    e.engagement_score,
    e.satisfaction_score,
    e.absences_days,
    e.recruitment_source
FROM dim_employees e
JOIN dim_departments d
    ON e.department_id = d.department_id
JOIN dim_managers m
    ON e.manager_id = m.manager_id;

-- ============================================================================
-- 4. EXPORT COMMANDS TO GENERATE CSV FILES FOR TABLEAU PUBLIC
-- Run these 3 commands in pgAdmin PSQL Tool (update paths to your local repo):
-- ============================================================================
-- \copy (SELECT * FROM vw_tableau_executive_kpis) TO 'C:/Users/Public/Documents/vw_executive_kpis.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');
-- \copy (SELECT * FROM vw_tableau_dept_cost_effectiveness) TO 'C:/Users/Public/Documents/vw_department_cost_efficiency.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');
-- \copy (SELECT * FROM vw_tableau_employee_detail) TO 'C:/Users/Public/Documents/vw_employee_detail.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');
