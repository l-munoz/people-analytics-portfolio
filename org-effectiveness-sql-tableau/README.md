# Organizational Effectiveness, Workforce Cost & Attrition Analytics (People Insights)

An end-to-end People Analytics portfolio project built with **SQL (PostgreSQL) and Tableau Public** to transform raw HRIS records and departmental financial budgets into strategic workforce cost, retention, and organizational effectiveness insights.

---

## 1. Business Context & Objectives
People & Culture and Finance leaders need unified visibility into how headcount growth, talent retention, and management structure impact total workforce spend and revenue efficiency. This project simulates an enterprise People Analytics SQL warehouse and BI workflow by:
1. Ingesting the public **HR Analytics Dataset (`HRDataset_v14.csv`, 311 records)** from [Kaggle](https://www.kaggle.com/datasets/rhuebner/human-resources-data-set/data) alongside a supplemental **Departmental Finance & Recruiting Budget lookup table (`dept_finance_budgets.csv`, 6 rows)** into raw staging tables (`01_staging_ingestion.sql`).
2. Executing a 10-point exploratory Data-Quality audit (`02_staging_dq_audit.sql`) across 5 QA dimensions (`DQ-01` to `DQ-10`).
3. Building normalized dimensional tables and loading cleaned records (`03_star_schema_etl.sql`) with automated date standardization, exit classification, and post-load reconciliation checks.
4. Modeling analytical SQL views (`04_core_hr_kpis.sql`, `05_financial_org_effectiveness.sql`, `06_tableau_export_views.sql`) for point-in-time headcount, voluntary vs. involuntary attrition, Span of Control, Employer Cost, Total Cost of Workforce (TCOW), and Revenue per FTE, delivered via **Tableau Public**.

---

## 2. Repository Structure (Sequential ELT Execution Order)
```text
├── data/
│   ├── raw/
│   │   ├── HRDataset_v14.csv                  # Public HRIS employee dataset (311 rows)
│   │   └── dept_finance_budgets.csv           # Supplemental department revenue & Talent Acquisition (TA) spend table (6 rows)
│   └── processed/
│       ├── vw_executive_kpis.csv              # SQL view export powering Tableau KPI cards (1 row)
│       ├── vw_department_cost_efficiency.csv  # SQL view export for TCOW, Employer Cost & Revenue/FTE (6 rows)
│       └── vw_employee_detail.csv             # SQL view export for employee-grain cross-filtering (311 rows)
├── sql/
│   ├── 01_staging_ingestion.sql               # Step 1: Create raw staging tables & load source CSVs
│   ├── 02_staging_dq_audit.sql                # Step 2: Pre-ETL DQ profiling checks (DQ-01..DQ-09)
│   ├── 03_star_schema_etl.sql                 # Step 3: Build star schema, clean data & verify DQ-04/DQ-10
│   ├── 04_core_hr_kpis.sql                    # Step 4: Headcount, turnover, tenure & span of control views
│   ├── 05_financial_org_effectiveness.sql     # Step 5: Employer Cost, TCOW, Cost per Hire & Revenue/FTE
│   └── 06_tableau_export_views.sql            # Step 6: Denormalized analytical views for Tableau Public
├── tableau/
│   └── Organizational_Effectiveness_Dashboard.twbx # Packaged Tableau workbook
├── assets/
│   ├── page1_workforce_cost_overview.png      # Dashboard View 1: Workforce Cost, TCOW & Revenue/FTE
│   └── page2_attrition_org_structure.png      # Dashboard View 2: Hire Cohorts, Exit Drivers & Span of Control
└── README.md
```

---

## 3. Data-Quality Audit & Cleaning Log (`DQ-01` to `DQ-10`)
Before building analytical views, raw staging tables were audited across 5 QA dimensions via **SQL** (`sql/02_staging_dq_audit.sql`) and remediated in `sql/03_star_schema_etl.sql` in sequential order:

| DQ ID | QA Dimension & Check | Table & Column | Finding / Anomaly Detected | Remediation & Safeguard Applied |
| :--- | :--- | :--- | :--- | :--- |
| **DQ-01** | **Completeness** (`Check 1A`) | `stg_hr_employees_raw` (`managerid`) | Missing `managerid` for top-level executive/production leads | Mapped null manager references to executive root node (`9999`) to preserve **Span of Control** ratios. |
| **DQ-02** | **Completeness** (`Check 1B`) | `stg_hr_employees_raw` (`employmentstatus`, `dateoftermination`) | Verified conditional alignment between active status and null exit dates | Confirmed 0 mismatches (`207` Active with `NULL` exit date; `104` Terminated with valid exit dates). |
| **DQ-03** | **Uniqueness** (`Check 2A`) | `stg_hr_employees_raw` (`empid`) & `stg_dept_finance_budgets` | Duplicate staging records from repeated batch ingestion (`23505` PK error) | Applied `DISTINCT ON (empid)` and `DISTINCT ON (department_id, fiscal_year)` for idempotent ETL loads. |
| **DQ-04** | **Uniqueness** (`Check 2B`) | `fact_dept_finance_budgets` (`department_id`, `fiscal_year`) | Multi-table join fan-out risk on department revenue & overhead | Aggregated employee HR metrics to `department_id` grain in CTEs prior to joining financial budgets. |
| **DQ-05** | **Formatting** (`Check 3A`) | `stg_hr_employees_raw` (`employee_name`, `department`, `position`) | Trailing spaces in text fields (`"Production       "`) | Applied `TRIM()` across all string columns during staging-to-dimension load. |
| **DQ-06** | **Formatting** (`Check 3B`) | `stg_hr_employees_raw` (`termreason`, `employmentstatus`) | 18 granular exit reasons without Voluntary/Involuntary grouping | Standardized via `CASE WHEN` logic into `Active`, `Voluntary`, or `Involuntary` with `CHECK` constraint. |
| **DQ-07** | **Domain Validity** (`Check 4A`) | `stg_hr_employees_raw` (`dob`, `dateofhire`, `dateoftermination`) | 2-digit birth years (`MM/DD/YY`) parsed into the future (e.g., `2068`) | Converted via `TO_DATE()` and subtracted `100 years` where parsed `dob > '2005-01-01'`. |
| **DQ-08** | **Domain Validity** (`Check 4B`) | `stg_hr_employees_raw` (`salary`, `engagementsurvey`, `absences`) | Numeric threshold validation across pay, survey scales (1–5), and absences | Enforced SQL `CHECK` constraints (`salary > 0`, `absences >= 0`, survey `1.0–5.0`). |
| **DQ-09** | **Ref. Integrity** (`Check 5A`) | `stg_hr_employees_raw` (`deptid`, `department`) | Source ID collisions on `deptid = 1` (`Admin Offices` vs. `Software Engineering` `10131`) and `deptid = 6` (`Sales` vs. `Production` `10311`) | Seeded `dim_departments` with the 6 canonical master records and joined on cleaned `department_name`. |
| **DQ-10** | **Ref. Integrity** (`Check 5B`) | `dim_employees` (`department_id`, `manager_id`) | Post-load orphaned foreign key & row-count reconciliation check | Verified `0` orphaned keys and `0` dropped rows (`311` distinct staging IDs = `311` `dim_employees` rows). |

---

## 4. Data Dictionary & Relational Schema

### Table 1: `dim_employees` (Cleaned from `HRDataset_v14.csv` — Dimension, 311 Rows)

| Column Name | Data Type | Description |
| :--- | :--- | :--- |
| `emp_id` | Integer (PK) | Unique employee identifier (`10001` to `10311`). |
| `employee_name` | Text | Standardized full name of the employee (`LAST, FIRST`). |
| `department_id` | Integer (FK) | Foreign key linking to `dim_departments[department_id]`. |
| `manager_id` | Integer (FK) | Foreign key linking to `dim_managers[manager_id]` (used to calculate **Span of Control**). |
| `position` | Text | Official job title (e.g., `Production Technician I`, `Software Engineer`, `Data Analyst`). |
| `gender` | Text | Employee gender (`M` / `F`). |
| `race_desc` | Text | Self-reported race/ethnicity description. |
| `state` | Text | Two-letter US state code of employee residence. |
| `birth_date` | Date | Standardized date of birth (`YYYY-MM-DD`, century-validated). |
| `hire_date` | Date | Standardized onboarding start date (`YYYY-MM-DD`). |
| `termination_date` | Date | Standardized offboarding date (`NULL` if currently active). |
| `employment_status` | Text | Current employment status (`Active`, `Voluntarily Terminated`, `Terminated for Cause`). |
| `exit_category` | Text | Standardized separation classification (`Active`, `Voluntary`, `Involuntary`). |
| `term_reason` | Text | Granular exit reason (e.g., `Another position`, `More money`, `Unhappy`, `Attendance`). |
| `annual_base_salary_usd` | Numeric(10,2) | Annual gross base compensation in USD. |
| `performance_score` | Text | Latest performance review rating (`Exceeds`, `Fully Meets`, `Needs Improvement`, `PIP`). |
| `engagement_score` | Numeric(3,2) | Latest employee engagement survey score (1.00 to 5.00 scale). |
| `satisfaction_score` | Integer | Employee job satisfaction rating (1 to 5 scale). |
| `special_projects_count` | Integer | Number of special cross-functional projects completed. |
| `days_late_last_30` | Integer | Count of tardy arrivals over the past 30 days. |
| `absences_days` | Integer | Cumulative unplanned absence days recorded. |
| `recruitment_source` | Text | Hiring channel (`LinkedIn`, `Indeed`, `Employee Referral`, `Diversity Job Fair`, etc.). |

### Table 2: `dim_departments` (Dimension, 6 Rows)

| Column Name | Data Type | Description |
| :--- | :--- | :--- |
| `department_id` | Integer (PK) | Unique department key (`1` to `6`). |
| `department_name` | Text | Functional unit (`Admin Offices`, `Executive Office`, `IT/IS`, `Production`, `Sales`, `Software Engineering`). |
| `employer_tax_benefit_rate` | Numeric(4,3) | Statutory employer payroll tax, social security & benefits load factor (e.g., `0.240` = 24% on top of gross salary). |

### Table 3: `dim_managers` (Dimension, 23 Rows)

| Column Name | Data Type | Description |
| :--- | :--- | :--- |
| `manager_id` | Integer (PK) | Unique people manager identifier (`1` to `39`, plus `9999` root fallback node for top-level leads). |
| `manager_name` | Text | Standardized full name of the people manager (`Executive Leadership` for root node `9999`). |
| `primary_department_id` | Integer (FK) | Foreign key linking to `dim_departments[department_id]`, representing the manager's primary functional department by headcount. |

### Table 4: `fact_dept_finance_budgets` (`dept_finance_budgets.csv` — Fact, 6 Rows)

| Column Name | Data Type | Description |
| :--- | :--- | :--- |
| `department_id` | Integer (PK, FK) | Foreign key linking to `dim_departments[department_id]`. |
| `fiscal_year` | Integer (PK) | Reporting fiscal year. |
| `annual_revenue_usd` | Numeric(14,2) | Attributed annual revenue in USD (enables **Revenue per FTE**). |
| `contingent_contractor_spend_usd` | Numeric(12,2) | Annual external agency/contractor expenditure (added to Employer Cost for **TCOW**). |
| `hr_recruiting_overhead_usd` | Numeric(12,2) | Annual external/internal recruiting & Talent Acquisition (TA) spend (enables **Cost per Hire** and **TCOW**). |

### Relational Schema & BI Modeling Notes
* **PostgreSQL Star Schema Relationships:**
  * `dim_departments[department_id]` (`1`) $ightarrow$ `dim_employees[department_id]` (`*`)
  * `dim_managers[manager_id]` (`1`) $ightarrow$ `dim_employees[manager_id]` (`*`)
  * `dim_departments[department_id]` (`1`) $ightarrow$ `dim_managers[primary_department_id]` (`*`)
  * `dim_departments[department_id]` (`1`) $ightarrow$ `fact_dept_finance_budgets[department_id]` (`*`)
* **Tableau Logical Relationship & Granularity:** In Tableau Public, `vw_employee_detail.csv` (`311` employee rows) is related to `vw_department_cost_efficiency.csv` (`6` department rows) on `department_name` (`Many-to-One`), preventing fan-out duplication of department revenue and overhead while enabling full cross-filtering across Department, Manager, Hire Cohort, and Exit Reason. `vw_executive_kpis.csv` (`1` row) anchors enterprise top-line KPI cards.

---

## 5. Core KPI Definitions & SQL Logic

All business metrics are standardized in PostgreSQL views (`sql/04_core_hr_kpis.sql` & `sql/05_financial_org_effectiveness.sql`):

### Workforce Structure & Organizational Effectiveness KPIs
* **`Active Headcount`:** `COUNT(emp_id)` where `hire_date <= snapshot_date` AND (`termination_date IS NULL OR termination_date > snapshot_date`).
* **`Span of Control`:** Ratio of active individual contributors (`emp_id NOT IN manager_id`) divided by distinct active people managers (`COUNT(DISTINCT manager_id)`).
* **`Revenue per FTE`:** `annual_revenue_usd / NULLIF(active_fte, 0)` measuring top-line economic output per full-time equivalent.

### Attrition, Tenure & Engagement KPIs
* **`Overall Turnover Rate %`:** `(Total Separations / Average Headcount) * 100`.
* **`Voluntary vs. Involuntary Turnover %`:** Conditional aggregation using `FILTER (WHERE exit_category = 'Voluntary')` vs. `'Involuntary'` divided by average headcount.
* **`Average & Median Tenure (Years)`:** `AVG((snapshot_date - hire_date) / 365.25)` paired with `PERCENTILE_CONT(0.5)` to prevent long-tenured outliers from skewing the mean.
* **`Avg Engagement & Satisfaction Score`:** `ROUND(AVG(engagement_score), 2)` and `ROUND(AVG(satisfaction_score), 2)` sliced by department, manager, and exit status.

### Financial & Workforce Cost KPIs
* **`Employer Cost (Direct Loaded Cost)`:** `SUM(annual_base_salary_usd * (1 + employer_tax_benefit_rate))`, capturing direct gross pay plus mandatory employer taxes and benefits.
* **`Total Cost of Workforce (TCOW)`:** `Employer Cost + contingent_contractor_spend_usd + hr_recruiting_overhead_usd`, capturing complete enterprise human capital spend.
* **`Cost per Hire (CPH)`:** `hr_recruiting_overhead_usd / NULLIF(new_hires_count, 0)` tracked alongside hiring volume by `recruitment_source`.

---

## 6. Dashboard Preview & Portfolio Hub
* **Live Portfolio Case Study (Notion):** *(Add Notion project sub-page link here once published)*
* **Interactive Dashboard (Tableau Public):** *(Add Tableau Public workbook link here once published)*
* **Dashboard Screenshots:**
  * *View 1: Workforce Cost, TCOW & Revenue Efficiency* (Employer Cost vs. TCOW Breakdown, Revenue per FTE by Department, Cost per Hire by Department)
    ![Workforce Cost & Revenue Efficiency](assets/page1_workforce_cost_overview.png)
  * *View 2: Hire Cohorts, Attrition Drivers & Span of Control* (Employee Status by Hire Cohort, Voluntary vs. Involuntary Exit Reasons, Manager Span of Control, Departmental Health Matrix)
    ![Attrition Drivers & Span of Control](assets/page2_attrition_org_structure.png)

---

## 7. Governance & Data Attribution Note
* **Core Employee Dataset:** Adapted from Dr. Rich Huebner’s public *Human Resources Data Set (`HRDataset_v14.csv`)*, available on [Kaggle](https://www.kaggle.com/datasets/rhuebner/human-resources-data-set/data).
* **Supplemental Financial Table:** The 6-row `dept_finance_budgets.csv` lookup table is synthetically modeled for portfolio demonstration purposes to illustrate multi-table SQL joins and financial HR metrics (`TCOW`, `Revenue per FTE`, `Cost per Hire`) without altering the underlying employee records.
