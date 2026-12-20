# Healthcare claims pipeline on Snowflake: plan

## Why
A public portfolio project for data engineering roles. It shows, on Snowflake, the kind of
work done on Azure at Infosys: incremental loads, corrections, reconciliation and
controlled access to patient data.

## Rules
- Synthetic data only (Synthea). Nothing from Molina or Infosys: no data, code, schema names or documents.
- Sreerag writes the pipeline: SQL, dbt models and tests. Claude sets tasks, gives hints and reviews.
- Claude writes one helper, the batch maker (task 2). It is test equipment, and the README says so.
- Everything needed to rebuild the project is in Git. The Snowflake trial will expire.
- No passwords, keys or data files in Git.

## Approaches considered
- **Claims pipeline (chosen):** closest to past work, most new Snowflake evidence. Cost: synthetic data, more work.
- **Move the Irish property pipeline to Snowflake:** real data and quicker, but shows less that is new.

## Design
    Synthea CSVs -> batch maker -> stage -> RAW -> Stream + Task -> CLEAN -> dbt -> MART -> Power BI
                        |                                            |
                        +--- manifest (expected counts, totals) ---> RECON

| Part | What it does |
|---|---|
| RAW | Every row exactly as received, plus file name, row number and load time. Never updated. |
| CLEAN | One current row per claim and per transaction. Corrections update; duplicates and stale versions do nothing. |
| MART | dbt star schema: fct_claim, dim_patient, dim_payer, dim_date. |
| RECON | One row per batch and table: expected vs loaded rows and amounts, and PASS or FAIL. |
| Access | Engineer role sees everything. Analyst role sees masked names and birth dates, and no SSN. |

Source tables: patients, payers, encounters, claims, claims_transactions.
A claim's charge is the sum of its CHARGE rows in claims_transactions.

## Tasks
| # | Build | Done when |
|---|---|---|
| 1 | Database, warehouse, RAW tables; load the original patients, payers and claims files | Row counts match the files; a second load adds 0 rows |
| 2 | Batch maker output: one history batch, then 10 daily batches with late, duplicate and corrected rows | All batches load to RAW, and you can find one example of each problem |
| 3 | Stream + Task + MERGE into CLEAN | Running batches twice, or a late batch after a newer one, gives the same result |
| 4 | RECON table from the batch manifest | Good batches PASS; a batch with a row removed on purpose FAILS |
| 5 | dbt star schema with tests | dbt build passes; total charges in MART equal CLEAN |
| 6 | Roles, masking policy, resource monitor | The same query as analyst shows masked values |
| 7 | Power BI page: cost by payer, month and patient group | Every number on the page matches a SQL query |
| 8 | README: diagram, decisions, a failure you fixed, what production would need | Someone else could rebuild it from the repo |

Tasks 1 to 4 are a complete story on their own. If the trial runs short, stop the Snowflake work
there and write the README.

## Left out on purpose
Snowpipe and cloud storage (described in the README instead), Airflow, machine learning, real-time loading.

## To check along the way
- Trial end date and credits left, in Snowsight. Before it ends: take screenshots and export the Power BI data.
- dbt's supported Python versions before task 5. This laptop has Python 3.14, which may be too new.
