-- ============================================================================
-- PROJECT: Organizational Effectiveness, Workforce Cost & Attrition Analytics
-- SCRIPT:  05_financial_org_effectiveness.sql
-- ENGINE:  PostgreSQL 14+
-- ORDER:   Step 5 of 6 (Run AFTER 04_core_hr_kpis.sql, BEFORE 06_tableau_export_views.sql)
-- PURPOSE: Join aggregated HR headcount and payroll metrics with departmental
--          finance budgets (fact_dept_finance_budgets) while enforcing DQ-04
--          fan-out protection to compute:
--            * Direct Base Payroll vs. Employer Cost (Loaded Payroll)
--            * Total Cost of Workforce (TCOW)
--            * Revenue per FTE & Profit/Margin Efficiency
--            * Cost per Hire (CPH) by Department
-- ============================================================================

DROP VIEW IF EXISTS vw_executive_summary_kpis CASCADE;
DROP VIEW IF EXISTS vw_department_cost_efficiency CASCADE;

-- ============================================================================
-- VIEW 5: DEPARTMENT WORKFORCE COST, TCOW, REVENUE PER FTE & COST PER HIRE
-- DQ-04 Fan-Out Protection: Employee-level salaries and headcounts are aggregated
-- strictly to department_id inside the CTE BEFORE joining fact_dept_finance_budgets.
-- ============================================================================
CREATE VIEW vw_department_cost_efficiency AS
WITH dept_hr_agg AS (
    SELECT
        d.department_id,
        d.department_name,
        d.employer_tax_benefit_rate,
        -- Active Workforce Counts (1.0 FTE assumed per active full-time record)
        COUNT(e.emp_id) FILTER (WHERE e.exit_category = 'Active') AS active_fte,
        COUNT(e.emp_id) AS cumulative_hires_all_time,
        -- Recent Fiscal Year Hires (2017-2018 hiring wave in dataset for CPH denominator)
        COUNT(e.emp_id) FILTER (WHERE EXTRACT(YEAR FROM e.hire_date) >= 2016) AS recent_hires_count,
        -- Active Base Payroll & Loaded Employer Cost
        COALESCE(SUM(e.annual_base_salary_usd) FILTER (WHERE e.exit_category = 'Active'), 0) AS active_base_payroll_usd,
        ROUND(
            COALESCE(SUM(e.annual_base_salary_usd * (1 + d.employer_tax_benefit_rate))
                FILTER (WHERE e.exit_category = 'Active'), 0),
            2
        ) AS active_employer_cost_usd
    FROM dim_departments d
    LEFT JOIN dim_employees e
        ON d.department_id = e.department_id
    GROUP BY d.department_id, d.department_name, d.employer_tax_benefit_rate
)
SELECT
    h.department_id,
    h.department_name,
    f.fiscal_year,
    h.active_fte,
    h.employer_tax_benefit_rate,
    h.active_base_payroll_usd,
    h.active_employer_cost_usd,
    -- Employer Tax & Benefits Load ($)
    (h.active_employer_cost_usd - h.active_base_payroll_usd) AS employer_tax_benefits_usd,
    f.contingent_contractor_spend_usd,
    f.hr_recruiting_overhead_usd,
    -- Total Cost of Workforce (TCOW) = Employer Cost + Contingent Spend + HR/TA Overhead
    (h.active_employer_cost_usd + f.contingent_contractor_spend_usd + f.hr_recruiting_overhead_usd) AS total_cost_of_workforce_tcow_usd,
    -- Unit Workforce Cost Metrics
    ROUND(h.active_employer_cost_usd / NULLIF(h.active_fte, 0), 2) AS employer_cost_per_fte_usd,
    ROUND(
        (h.active_employer_cost_usd + f.contingent_contractor_spend_usd + f.hr_recruiting_overhead_usd) /
        NULLIF(h.active_fte, 0),
        2
    ) AS tcow_per_fte_usd,
    -- Revenue & Productivity Efficiency
    f.annual_revenue_usd,
    ROUND(f.annual_revenue_usd / NULLIF(h.active_fte, 0), 2) AS revenue_per_fte_usd,
    ROUND(
        f.annual_revenue_usd /
        NULLIF((h.active_employer_cost_usd + f.contingent_contractor_spend_usd + f.hr_recruiting_overhead_usd), 0),
        2
    ) AS human_capital_roi_ratio,
    -- Talent Acquisition Efficiency (Cost per Hire)
    h.recent_hires_count,
    ROUND(f.hr_recruiting_overhead_usd / NULLIF(h.recent_hires_count, 0), 2) AS cost_per_hire_usd
FROM dept_hr_agg h
JOIN fact_dept_finance_budgets f
    ON h.department_id = f.department_id
ORDER BY total_cost_of_workforce_tcow_usd DESC;


-- ============================================================================
-- VIEW 6: ENTERPRISE EXECUTIVE KPI SCORECARD (SINGLE-ROW SUMMARY FOR BI CARDS)
-- ============================================================================
CREATE VIEW vw_executive_summary_kpis AS
WITH org_effectiveness AS (
    SELECT
        SUM(active_headcount) AS total_active_headcount,
        SUM(voluntary_exits) AS total_voluntary_exits,
        SUM(involuntary_exits) AS total_involuntary_exits,
        ROUND(
            SUM(active_headcount)::NUMERIC / NULLIF(SUM(active_managers), 0),
            2
        ) AS enterprise_span_of_control,
        ROUND(AVG(active_avg_tenure_years), 2) AS enterprise_avg_tenure_years,
        ROUND(AVG(avg_engagement_score), 2) AS enterprise_avg_engagement,
        ROUND(AVG(avg_absence_days), 1) AS enterprise_avg_absence_days
    FROM vw_department_org_effectiveness
),
org_finance AS (
    SELECT
        SUM(active_base_payroll_usd) AS total_base_payroll_usd,
        SUM(active_employer_cost_usd) AS total_employer_cost_usd,
        SUM(contingent_contractor_spend_usd) AS total_contingent_spend_usd,
        SUM(hr_recruiting_overhead_usd) AS total_ta_overhead_usd,
        SUM(total_cost_of_workforce_tcow_usd) AS enterprise_tcow_usd,
        SUM(annual_revenue_usd) AS enterprise_revenue_usd,
        ROUND(SUM(annual_revenue_usd) / NULLIF(SUM(active_fte), 0), 2) AS enterprise_revenue_per_fte_usd,
        ROUND(SUM(hr_recruiting_overhead_usd) / NULLIF(SUM(recent_hires_count), 0), 2) AS enterprise_cost_per_hire_usd
    FROM vw_department_cost_efficiency
)
SELECT
    o.total_active_headcount,
    o.total_voluntary_exits,
    o.total_involuntary_exits,
    o.enterprise_span_of_control,
    o.enterprise_avg_tenure_years,
    o.enterprise_avg_engagement,
    o.enterprise_avg_absence_days,
    f.total_base_payroll_usd,
    f.total_employer_cost_usd,
    f.total_contingent_spend_usd,
    f.total_ta_overhead_usd,
    f.enterprise_tcow_usd,
    f.enterprise_revenue_usd,
    f.enterprise_revenue_per_fte_usd,
    f.enterprise_cost_per_hire_usd
FROM org_effectiveness o
CROSS JOIN org_finance f;
