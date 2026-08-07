# Architecture and decisions

This document exists so that a reviewer can disagree with the decisions rather
than guess at them. Each decision states what was chosen, what was rejected, and
what would have to change for the rejected option to win.

## 1. Context

*Clínicas Meridiana* is a fictional three-site private hospital group used as the
client for this case. It has ~180 beds, ~10k inpatient encounters a year and a
data team of one. (The bed count is the binding constraint: at ~180 beds and a
mean stay of about five days, the physical ceiling is ~12k admissions a year.)
It already runs a Databricks lakehouse for clinical engineering workloads.
It has now signed a value-based contract with the (equally fictional) insurer
**Nortia**, which pays on activity and penalises 30-day unplanned readmissions
above an agreed threshold.

The constraint that shapes everything below: **the insurer's auditors read the
same numbers the clinic reports.** A metric whose definition lives in three
dashboards and one analyst's head is not auditable.

## 2. End-to-end flow

```mermaid
flowchart LR
    subgraph SRC["Source systems"]
        EHR1["EHR — site 1"]
        EHR2["EHR — site 2"]
        EHR3["EHR — site 3"]
    end

    subgraph SF["Snowflake"]
        RAW["RAW<br/>landed by Airbyte<br/>read-only"]
        STG["staging<br/>views · typed · renamed"]
        INT["intermediate<br/>ephemeral · business rules"]
        MRT["marts<br/>tables · Kimball"]
    end

    subgraph OUT["Consumers"]
        REP["Nortia monthly report<br/>(exposure)"]
        DSH["Clinical ops dashboard<br/>(exposure)"]
        SHR["Secure Data Sharing<br/>to the insurer"]
    end

    EHR1 & EHR2 & EHR3 -->|Airbyte EL| RAW
    RAW --> STG --> INT --> MRT
    MRT --> REP
    MRT --> DSH
    MRT --> SHR
```

## 3. Dimensional model

```mermaid
erDiagram
    DIM_PATIENT      ||--o{ FCT_ENCOUNTERS : "valid on admission date"
    DIM_SERVICE      ||--o{ FCT_ENCOUNTERS : ""
    DIM_PRACTITIONER ||--o{ FCT_ENCOUNTERS : "attending"
    DIM_SERVICE      ||--o{ FCT_READMISSIONS_MONTHLY : ""

    DIM_PATIENT {
        string patient_sk PK
        string patient_id
        string service_code
        date   valid_from
        date   valid_to
        bool   is_current
    }
    FCT_ENCOUNTERS {
        string encounter_sk PK
        string encounter_id
        string patient_sk FK
        string service_sk FK
        string assigned_service_sk FK
        string attending_practitioner_sk FK
        int    practitioner_count
        date   admission_date
        date   discharge_date
        int    length_of_stay_days
        bool   is_index_stay
        bool   is_readmitted_within_window
    }
    FCT_READMISSIONS_MONTHLY {
        string readmission_month_sk PK
        date   discharge_month
        string service_sk FK
        int    index_stays
        int    readmissions_within_window
        float  readmission_rate_pct
        date   last_discharge_day
        date   fully_observed_through
        bool   is_observation_complete
    }
```

**Declared grains.** `fct_encounters` is one row per encounter — one hospital
stay, one row. `fct_readmissions_monthly` is one row per (discharge month,
clinical service). `dim_patient` is one row per patient per validity period.
These grains are contractual: activity is invoiced from the first one.

## 4. Decisions

### Decision 1 — Snowflake for the reporting layer, alongside the existing Databricks lakehouse

**Chosen:** land the EHR extracts in Snowflake and model the contractual layer
there, rather than extending the existing Databricks lakehouse.

**Why:** the counterparty is the deciding factor. Nortia already runs on
Snowflake, so the monthly report can be delivered as a **Secure Data Share**
instead of as a file. That removes the failure mode that actually hurts in
contract reporting — the insurer holding a copy that has drifted from the
clinic's copy, and neither side being able to say which is right.

**Rejected — keep everything in Databricks and use Delta Sharing.** Technically
equivalent and cheaper, since the platform is already paid for. It loses on one
point only: the reader would have to consume an open-protocol share rather than
a native object. **If Nortia were on Databricks, or on nothing in particular,
this option wins** and the dbt code would move with a change of adapter, which is
precisely why the models avoid vendor-specific SQL.

**Rejected — monthly CSV/SFTP extracts.** This is what the clinic was already
doing by hand. It is a copy, and copies drift. It was the origin of the problem.

### Decision 2 — dbt Core as the transformation engine

**Chosen:** dbt Core 1.12 with the Snowflake adapter.

**Why:** the contract needs three things a warehouse-native transform does not
give: version control with reviewable diffs of a metric definition, tests that
run before the number is published, and documentation and lineage generated from
the code rather than maintained beside it.

**Rejected — Snowflake Dynamic Tables.** Excellent at incremental refresh, and
genuinely simpler to operate. They do not provide Git-native review, a test
suite, generated docs, or exposure-level lineage. For a pipeline whose output is
audited, those are the requirement, not a nicety. Dynamic Tables remain the right
answer for latency-driven pipelines, which this is not: the report is monthly.

**Not pinned here — the dbt Fusion engine.** As of August 2026 Fusion is what you
get when you install dbt, and it is substantially faster, with static analysis that
catches column errors before they reach the warehouse. Adapter maturity is uneven,
and that is what decides it for *this* repository rather than for a client project:
Snowflake is generally available, BigQuery, Databricks and Redshift are in Preview,
and **DuckDB is Beta and CLI-only**
([supported features](https://docs.getdbt.com/docs/fusion/supported-features),
checked 2026-08-07). The property this repository exists to demonstrate is that a
stranger can clone it and get a green build with no warehouse, and that build runs
on DuckDB — so pinning the engine whose DuckDB support is still beta would trade a
reproducible public build for a speed-up nobody cloning it would notice on 4.8k
rows. On a client project on Snowflake, Fusion is the starting point today. This
code moves there without a rewrite, because it contains no vendor-specific SQL.

### Decision 3 — the Type 2 patient dimension is derived from the source change log, not from `dbt snapshot`

**Chosen:** build `dim_patient` from `raw.patient_transfers`, the change log the
EHR already emits when a patient is reassigned to a different clinical service.

**Why:** `dbt snapshot` can only record history from the first time it runs. This
contract is settled against two and a half years of past activity, and a snapshot
started today would produce one version per patient and quietly answer every
historical question with today's answer.

**What the dimension is actually used for, precisely.** Two service keys reach
`fct_encounters` and they are not interchangeable:

| Column | Source | What it answers |
|---|---|---|
| `service_sk` | the episode itself | which service **treated** the stay — this is what the activity is invoiced under |
| `assigned_service_sk` | `dim_patient`, resolved as of the admission date | which service the patient was **assigned to** at the time — this is what panel-level readmission analysis attributes to |

On the synthetic data the two disagree on 4,168 of 4,770 encounters (87%), which
is the whole reason both are carried. The Type 2 dimension earns its complexity
on the second column and only on the second column: resolving the assignment
against the *current* version instead would silently rewrite two and a half years
of history every time a patient is transferred, which is the failure this
decision exists to prevent. The contractual report groups by `service_sk`; if the
insurer ever moves to panel attribution, the column is already there and the
history behind it is already correct.

**Rejected — `dbt snapshot` on the patient master.** It is the standard tool and
would be the right one if the source system overwrote in place with no change
log. Here the history already exists upstream; recreating it forward-only would
be a strictly worse copy. If the EHR ever stops emitting transfer events, a
snapshot becomes the fallback and the two would have to be unioned.

### Decision 4 — deduplication is in `intermediate`, not in `staging`

**Chosen:** staging models type and rename but keep every delivered row;
`int_encounters__deduplicated` applies "the latest delivery of a business key
wins".

**Why:** deduplication is a business decision that the clinical data owner signed
off on, not a technical cleanup. Keeping it one layer up means it is a single
readable model with a name, rather than a `qualify` clause buried in a staging
view, and the raw delivery history stays queryable when someone asks why a number
changed between two runs.

### Decision 5 — one physical location per metric definition

**Chosen:** the readmission rule — index stay, 30-day window, planned admissions
excluded — exists only in `int_encounters__readmission_flagged.sql`, and the
window length is a project variable.

**Why:** the original failure at this client was two analysts computing two
different rates. The fix is structural, not procedural: make it impossible to
express the metric in a second place without deleting it from the first.

### Decision 6 — CI runs on DuckDB, not on Snowflake

**Chosen:** GitHub Actions builds the whole project and runs every test against
DuckDB, using committed synthetic seeds as the raw layer, and re-runs the
generator to prove the seeds have not drifted from it.

**Why:** it gives a public repository a test suite that actually executes, with
no credentials in the repo and no warehouse bill. The cost is stated in the
README rather than hidden: Snowflake-specific behaviour is not exercised.

**Rejected — CI against an ephemeral Snowflake schema with Slim CI.** This is the
correct production answer and is what a deployment repo should do
(`dbt build --select state:modified+ --defer --state <prod manifest>`). It needs
credentials, so it cannot live in a public repository.

**Rejected — no CI, "the analyst runs dbt locally".** That is the state this
project was hired to replace.

### Decision 7 — many-to-many relationships do not enter the fact table

An encounter involves an attending practitioner and, often, one or more
consulting practitioners. `raw.encounter_practitioners` is therefore a bridge at
(encounter, practitioner) grain.

**Chosen policy:** `fct_encounters` stays at encounter grain. A relationship that
is many-to-many with the fact belongs in a separate bridge fact or, where the
question allows, in an aggregated attribute (`attending_practitioner_sk`,
`practitioner_count`) — never as a join that multiplies the fact rows.

**Why:** every additive measure on the fact table (activity invoiced, length of
stay, readmission counts) is only additive at the declared grain. A join that
silently changes the grain does not raise an error; it changes what the clinic
gets paid.

**How it is enforced, and why the obvious test is not enough.** The bridge is
collapsed to encounter grain in a CTE before the final select, and the surrogate
key of the fact is built from `encounter_id` **alone**. That second half matters:
a surrogate key built from more columns than the declared grain stays unique
while the grain is broken, so a `unique` test on it would pass and guard nothing.
The `unique` test therefore sits on the **business key** as well, which is the
only key that carries the grain the documentation promises. The aggregate itself
rests on an assumption — one attending practitioner per encounter — and that
assumption has its own singular test rather than being left as a comment.

### Decision 8 — an incompletely observed month is published flagged, not dropped

The readmission metric needs 30 days of follow-up after each discharge. A month
whose last day is nearer to the extract cut-off than that window is
**right-censored**: its numerator can still grow, its denominator cannot. Its
rate is biased downwards and rises on later runs — which is, precisely, the
client complaint that opened this engagement ("the number for a closed month
changed after we sent it").

**Chosen:** compute the observation status explicitly
(`last_discharge_day <= extract_cutoff_date - readmission_window_days`), expose
it as `is_observation_complete`, and publish the incomplete month with the flag
set to false. A singular test recomputes the condition and fails if any month
flagged complete is not.

**Why:** the two candidate failures are not symmetric. A provisional number
published as final gets compared with final numbers and triggers a contractual
conversation on a figure that is going to move. A month that silently disappears
from the report reads as *no activity*, which is worse: it is wrong and it is
invisible. Flagged, it is wrong in a way the reader can see.

**Rejected — filter incomplete months out of the model.** Simpler, and it makes
the series stable by construction. It also deletes the operational question
"where is July?" and puts the burden on whoever notices. Correct only when the
consumer cannot render a flag at all.

**Rejected — publish it unflagged and explain it in a footnote.** This is what
the spreadsheets did. A footnote is not a column: it does not survive a copy into
another deck, and it is not available to the exposure that reads the table.

## 5. Testing strategy

| What is tested | How |
|---|---|
| Grain of every table | `unique` + `not_null` on the key each model declares, and on the **business key** where a surrogate key could outlive the grain |
| Referential integrity | `relationships` **plus** `not_null` on every fact foreign key: `relationships` ignores nulls by design, so on its own it lets an unresolved left join through |
| Domain values | `accepted_values` on admission type and discharge disposition |
| Ranges | `dbt_utils.accepted_range` on length of stay and on the rate |
| Type 2 correctness | Singular tests: exactly one current version per patient; no overlapping validity periods |
| Physical sanity | Singular test: a discharge is never at or before its admission, compared on the timestamps rather than on the date casts |
| Assumptions behind an aggregate | Singular test: exactly one attending practitioner per encounter, driven from the encounters rather than from the bridge so that zero is caught as well as two |
| Comparability of a published period | Singular test: no month flagged complete has an open follow-up window |
| Data/code drift | CI regenerates the seeds and fails on any diff |

Overlapping validity periods get their own singular test because they are the
quiet way an as-of join multiplies fact rows: the join condition looks correct,
the dimension is wrong, and no generic test on either table catches it.

The unifying idea across those last three rows: **a green test proves what that
test measures, not what the documentation promises.** Every place where the two
could come apart — a surrogate key wider than the grain, an aggregate resting on
an unasserted source rule, a flag that a consumer trusts — gets a test written
against the promise, not against the implementation.

## 6. What this architecture does not do

- No incremental materialisation. At the client's real volume — ~10k encounters a
  year over a two-and-a-half-year contract, so ~25k rows, not the ~4.8k in the
  synthetic seeds — a full refresh is still seconds, and incremental logic would
  be complexity bought with nothing. It becomes necessary somewhere around the
  tens of millions of rows, and the first candidate is `fct_encounters` on
  `discharge_date`.
- No row-level security or masking policies. The production deployment applies
  them in Snowflake (special-category data under GDPR Art. 9); they are not in
  this repository because there is nothing sensitive here to protect.
- No orchestration. Airbyte and dbt are triggered by the deployment repository;
  scheduling is out of scope for the modelling layer.
- `dim_date` is built for the BI layer to join against, not for the fact tables:
  `fct_encounters` carries plain dates rather than date surrogate keys, because at
  this volume the join buys nothing. It is listed here rather than left as a silent
  inconsistency between the diagram and the code.

## 7. References

- CMS, *Hospital Readmissions Reduction Program* — definition of index admission
  and exclusion of planned readmissions.
  <https://www.cms.gov/medicare/payment/prospective-payment-systems/acute-inpatient-pps/hospital-readmissions-reduction-program-hrrp>
- dbt Labs, *Best practice guides — how we structure our dbt projects*.
  <https://docs.getdbt.com/best-practices/how-we-structure/1-guide-overview>
- dbt Labs, *Snapshots*. <https://docs.getdbt.com/docs/build/snapshots>
- dbt Labs, *Exposures*. <https://docs.getdbt.com/docs/build/exposures>
- dbt Labs, *Fusion — supported features*. <https://docs.getdbt.com/docs/fusion/supported-features>
- Snowflake, *Introduction to Secure Data Sharing*.
  <https://docs.snowflake.com/en/user-guide/data-sharing-intro>
- Snowflake, *Dynamic tables*. <https://docs.snowflake.com/en/user-guide/dynamic-tables-about>
- Kimball & Ross, *The Data Warehouse Toolkit*, 3rd ed. — declared grain, and
  bridge tables for many-to-many relationships.
