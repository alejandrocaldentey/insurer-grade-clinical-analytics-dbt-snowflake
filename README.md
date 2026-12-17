# Insurer-grade clinical analytics — dbt on Snowflake

[![dbt CI](https://github.com/alejandrocaldentey/insurer-grade-clinical-analytics-dbt-snowflake/actions/workflows/ci.yml/badge.svg)](https://github.com/alejandrocaldentey/insurer-grade-clinical-analytics-dbt-snowflake/actions/workflows/ci.yml)

A governed analytics layer that turns a hospital group's raw EHR extracts into
the two numbers a value-based insurance contract is settled on: **activity** and
the **30-day unplanned readmission rate**.

The interesting part of this project is not the star schema. It is that the
report is *contractual*: if the number moves, money moves. So every definition
has one physical location in the codebase, the grain of every table is declared
and tested, and the whole project builds and tests itself on every pull request
without a warehouse and without credentials.

```
Airbyte  ──▶  Snowflake RAW  ──▶  dbt staging  ──▶  intermediate  ──▶  marts  ──▶  insurer report
  (EL)         (landing)          (typed)        (business rules)   (Kimball)      (exposure)
```

---

## The business problem

*Clínicas Meridiana* (fictional, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md))
is a three-site private hospital group that signed a value-based contract with an
insurer. Under Annex II of that contract the group reports, monthly and per
clinical service:

1. **Activity** — index stays discharged in the month. This is what gets invoiced.
2. **Quality** — unplanned readmissions within 30 days of discharge, as a rate.
   Above the agreed threshold, a penalty applies. The window is a project
   variable (`readmission_window_days`), not a literal scattered through the
   models: 30 is the current contract, not a property of the code.

The most recent month is always published with `is_observation_complete = false`:
its 30-day follow-up window has not closed, so its rate is provisional and will
rise. That is a column, not a footnote — see decision 8.

Before this project both numbers were assembled by hand in spreadsheets from
monthly exports. Two analysts produced two different readmission rates in the
same month, and nobody could explain why last month's figure had changed since
it was first sent. That is a governance failure, not an arithmetic one.

## Is it ready for an AI agent?

An agent is only as reliable as the architecture under it. Every case in
[my portfolio](https://github.com/alejandrocaldentey) is checked against the same five layers.

| Layer | Status | In this repository |
|---|---|---|
| **1. Tested data** | ✅ | 79 tests on every pull request, including the grain of every table |
| **2. Certified metrics** | ✅ | The readmission rule is written once, in [one file](models/intermediate/int_encounters__readmission_flagged.sql) |
| **3. Tools for the agent** | ⚪ | A reviewer that builds the project before and after a change and compares the contractual rate |
| **4. Measured agent** | ⚪ | Planted changes that alter the definition without breaking a single test: does it catch them? |
| **5. A person decides** | 🟡 | Changes already go through a pull request. The agent would comment on it, never merge it |

✅ works · 🟡 in part · ⚪ designed only

**Why it matters here:** the number is contractual. The risk is not an agent that answers badly, but a
change that nobody notices.

## What this repository contains

| Layer | What it does | Why it exists |
|---|---|---|
| `models/staging` | Types, renames and lightly derives. One model per source table. No business logic, **no deduplication**. | Keeps "what the source said" separable from "what we decided it means". |
| `models/intermediate` | Deduplication of re-delivered rows, and the contractual readmission definition. Ephemeral. | The readmission rule is written **once**, in one file, and can be diffed in a pull request. |
| `models/marts` | Kimball star schema: `dim_patient` (Type 2), `dim_service`, `dim_practitioner`, `dim_date`, `fct_encounters`, `fct_readmissions_monthly`. | The shape the insurer report and the internal dashboards read. |
| `models/marts/_exposures.yml` | Declares the insurer report and the ops dashboard as dbt exposures. | Lineage does not stop at the warehouse boundary: `dbt ls --select +exposure:nortia_monthly_quality_report` answers "what can break the contract". |
| `snapshots` | *(none — deliberate, see decision 3 in ARCHITECTURE.md)* | |
| `LICENSE` | MIT. | |
| `tools/generate_synthetic_data.py` | Deterministic generator for the synthetic raw layer. | Anyone can clone and build. No patient data, real or derived, is involved. |
| `.github/workflows/regenerate-seeds.yml` | Manual workflow that re-runs the generator and commits the resulting CSVs. | The seeds are generated, so refreshing them is a button, not a local ritual. |
| `.github/workflows/ci.yml` | Two independent jobs: one builds every model and runs every test on DuckDB, the other scans the repository for credentials and warehouse identifiers. | See *What CI does and does not prove*, below. |

## Running it

```bash
pip install dbt-core~=1.12.0 dbt-duckdb~=1.10.0   # add dbt-snowflake~=1.10.0 for Snowflake
dbt deps
DBT_PROFILES_DIR=./ci dbt build --target ci     # 14 models, 6 seeds, 79 tests
DBT_PROFILES_DIR=./ci dbt docs generate --target ci
```

To run it against Snowflake instead: `pip install dbt-snowflake~=1.10.0`, copy
`profiles.example.yml` to `~/.dbt/profiles.yml`, fill in your account, and set
`use_seeds_as_raw: false` in `dbt_project.yml` so the staging models read from
the declared sources rather than from the seeds. The landing database and schema
default to `MERIDIANA.RAW` and are overridable with the `raw_database` and
`raw_schema` variables, so no file needs editing to point it somewhere else.

## What CI does and does not prove

CI builds the entire project and runs all 79 tests against **DuckDB**, using the
committed synthetic seeds as the raw layer. It also re-runs the data generator
and fails if the committed CSVs have drifted from it.

It does **not** run against Snowflake. A public repository has no warehouse
credentials, and inventing a way to give it some would be worse than the gap.
The consequence is stated plainly rather than papered over: **Snowflake-specific
behaviour is not exercised by CI.** The mitigation is that the models are written
with dbt's cross-database macros (`dbt.datediff`, `dbt.date_trunc`,
`dbt.dateadd`, `dbt_utils.generate_surrogate_key`) instead of vendor SQL, which
is what makes the same code run on both engines in the first place. In a real
deployment this job would be followed by a Slim CI job
(`dbt build --select state:modified+ --defer --state prod-manifest`) against an
ephemeral Snowflake schema; that job needs credentials, so it lives in the
private deployment repo, not here.

## Honest notes

- All data is **synthetic and generated by the script in this repository**. No
  real patient record, and nothing derived from one, is present. The clinic, the
  insurer and the contract are invented.
- Thresholds and the readmission definition are modelled on the CMS Hospital
  Readmissions Reduction Program (planned readmissions excluded), simplified to
  what a single-tenant contract needs. They are not a clinical standard and
  should not be read as one.
- The synthetic volume (≈4.8k encounters, 900 patients) is sized to make the
  modelling decisions visible, not to benchmark a warehouse. The fictional
  client is described as ~10k inpatient encounters a year; the seeds are a
  smaller slice so that a full build stays under five seconds on a CI runner.

## Reading order, if you are reviewing this

1. `docs/ARCHITECTURE.md` — the decisions, and the alternatives that were rejected.
2. `models/intermediate/int_encounters__readmission_flagged.sql` — the contractual definition.
3. `models/marts/_marts__models.yml` — the declared grain of every table.
4. `models/marts/fct_encounters.sql` — the table everything downstream is built on.
5. `docs/ARCHITECTURE.md`, decisions 7 and 8 — the two places where a table can
   be wrong while its test suite is green, and what is done about each.

## Stack

dbt Core 1.12 · Snowflake (production) · DuckDB (CI) · Airbyte (EL) ·
dbt-utils · GitHub Actions

## Licence

MIT for the code. The synthetic data is generated and carries no licence
restriction.
