"""
Synthetic data generator for the Meridiana analytics case.

Produces the CSV files that stand in for the raw landing zone (what Airbyte
writes into Snowflake RAW in production). Deterministic: same seed -> same data,
so CI results are reproducible.

No real patient data is used or derived. Everything here is generated.
"""
from __future__ import annotations

import csv
import random
from datetime import date, datetime, timedelta
from pathlib import Path

SEED = 20260804
N_PATIENTS = 900
N_PRACTITIONERS = 40
N_ENCOUNTERS = 4200
DATA_START = date(2024, 1, 1)
DATA_CUTOFF = date(2026, 7, 31)          # last day present in the extract
DUPLICATE_RATE = 0.03                     # re-delivered rows in the raw layer

SERVICES = [
    ("NEF", "Nephrology", "Medical"),
    ("CAR", "Cardiology", "Medical"),
    ("PNE", "Pneumology", "Medical"),
    ("INT", "Internal Medicine", "Medical"),
    ("TRA", "Trauma & Orthopaedics", "Surgical"),
    ("GEN", "General Surgery", "Surgical"),
    ("ONC", "Oncology", "Medical"),
    ("URG", "Emergency Medicine", "Medical"),
]
CENTERS = ["MER-01", "MER-02", "MER-03"]

OUT = Path(__file__).resolve().parents[1] / "seeds"


def iso(d: datetime) -> str:
    return d.strftime("%Y-%m-%d %H:%M:%S")


# Every CSV is written with LF line endings on every platform. csv.writer
# defaults to CRLF (RFC 4180), which would make the CI job that regenerates the
# seeds and diffs them against the committed ones fail on a Linux runner with a
# diff of every row and no real change behind it.


def main() -> None:
    rnd = random.Random(SEED)
    OUT.mkdir(parents=True, exist_ok=True)
    extracted_at = iso(datetime(2026, 8, 1, 2, 15, 0))

    # ---- services -------------------------------------------------------
    with (OUT / "raw_services.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, lineterminator="\n")
        w.writerow(["service_code", "service_name", "service_group"])
        w.writerows(SERVICES)

    # ---- practitioners --------------------------------------------------
    practitioners = []
    with (OUT / "raw_practitioners.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, lineterminator="\n")
        w.writerow(["practitioner_id", "speciality_code", "center_code"])
        for i in range(1, N_PRACTITIONERS + 1):
            pid = f"PRA-{i:04d}"
            svc = rnd.choice(SERVICES)[0]
            center = rnd.choice(CENTERS)
            practitioners.append((pid, svc, center))
            w.writerow([pid, svc, center])

    # ---- patients + transfer change log ---------------------------------
    patients = []
    transfers = []
    for i in range(1, N_PATIENTS + 1):
        pid = f"PAT-{i:05d}"
        center = rnd.choice(CENTERS)
        birth_year = rnd.randint(1935, 2008)
        created = DATA_START - timedelta(days=rnd.randint(0, 900))
        patients.append((pid, birth_year, rnd.choice(["F", "M"]), center, created.isoformat()))

        # initial service assignment, then 0-2 transfers over the period
        current = rnd.choice(SERVICES)[0]
        eff = created
        transfers.append((pid, current, eff))
        for _ in range(rnd.choices([0, 1, 2], weights=[62, 30, 8])[0]):
            eff = eff + timedelta(days=rnd.randint(120, 700))
            if eff > DATA_CUTOFF:
                break
            nxt = rnd.choice([s[0] for s in SERVICES if s[0] != current])
            current = nxt
            transfers.append((pid, current, eff))

    with (OUT / "raw_patients.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, lineterminator="\n")
        w.writerow(["patient_id", "birth_year", "sex", "center_code", "created_at", "_extracted_at"])
        for p in patients:
            w.writerow([*p, extracted_at])

    transfers.sort(key=lambda t: (t[0], t[2]))
    with (OUT / "raw_patient_transfers.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, lineterminator="\n")
        w.writerow(["transfer_id", "patient_id", "service_code", "effective_from", "_extracted_at"])
        for n, (pid, svc, eff) in enumerate(transfers, start=1):
            w.writerow([f"TRF-{n:06d}", pid, svc, eff.isoformat(), extracted_at])

    # ---- encounters -----------------------------------------------------
    span_days = (DATA_CUTOFF - DATA_START).days
    encounters = []
    enc_seq = 0

    def new_encounter(patient_id: str, admission: datetime, adm_type: str) -> tuple:
        nonlocal enc_seq
        enc_seq += 1
        los = max(1, int(rnd.gauss(5.5, 3.0)))
        discharge = admission + timedelta(days=los, hours=rnd.randint(0, 10))
        if discharge.date() > DATA_CUTOFF:
            # Clamp stays that would run past the extract cut-off, the way a real
            # extract truncates them. The clamp must never produce a discharge at
            # or before the admission: a stay that ends before it starts is
            # physically impossible, and a generator that emits one quietly
            # teaches the test suite to tolerate it.
            discharge = max(
                datetime.combine(DATA_CUTOFF, datetime.min.time()) + timedelta(hours=11),
                admission + timedelta(hours=1),
            )
        disposition = rnd.choices(
            ["home", "transfer", "deceased"], weights=[92, 6, 2]
        )[0]
        return (
            f"ENC-{enc_seq:06d}",
            patient_id,
            rnd.choice(CENTERS),
            rnd.choice(SERVICES)[0],
            iso(admission),
            iso(discharge),
            adm_type,
            disposition,
            f"ehr_export_{admission.strftime('%Y%m')}.csv",
        )

    for _ in range(N_ENCOUNTERS):
        pid = f"PAT-{rnd.randint(1, N_PATIENTS):05d}"
        adm = datetime.combine(
            DATA_START + timedelta(days=rnd.randint(0, span_days)), datetime.min.time()
        ) + timedelta(hours=rnd.randint(0, 23))
        adm_type = rnd.choices(["emergency", "planned"], weights=[68, 32])[0]
        enc = new_encounter(pid, adm, adm_type)
        encounters.append(enc)

        # ~14% of index stays are followed by a readmission within 30 days
        if enc[7] != "deceased" and rnd.random() < 0.14:
            back = datetime.strptime(enc[5], "%Y-%m-%d %H:%M:%S") + timedelta(
                days=rnd.randint(1, 29), hours=rnd.randint(0, 20)
            )
            if back.date() <= DATA_CUTOFF:
                # most bounce-backs are unplanned; a minority are scheduled follow-ups
                back_type = rnd.choices(["emergency", "planned"], weights=[80, 20])[0]
                encounters.append(new_encounter(pid, back, back_type))

    encounters.sort(key=lambda e: e[4])

    rows = []
    for e in encounters:
        rows.append([*e, extracted_at])
        if rnd.random() < DUPLICATE_RATE:
            # the same business key re-delivered by a pipeline retry
            rows.append([*e, iso(datetime(2026, 8, 1, 6, 40, 0))])

    with (OUT / "raw_encounters.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, lineterminator="\n")
        w.writerow([
            "encounter_id", "patient_id", "center_code", "service_code",
            "admission_ts", "discharge_ts", "admission_type",
            "discharge_disposition", "_source_file", "_extracted_at",
        ])
        w.writerows(rows)

    # ---- encounter <-> practitioner bridge (many-to-many) ---------------
    with (OUT / "raw_encounter_practitioners.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, lineterminator="\n")
        w.writerow(["encounter_id", "practitioner_id", "practitioner_role"])
        for e in encounters:
            n = rnd.choices([1, 2, 3], weights=[52, 35, 13])[0]
            chosen = rnd.sample(practitioners, n)
            for j, pr in enumerate(chosen):
                w.writerow([e[0], pr[0], "attending" if j == 0 else "consulting"])

    print(f"encounters (incl. duplicates): {len(rows)}")
    print(f"encounters (distinct):         {len(encounters)}")
    print(f"patients:                      {len(patients)}")
    print(f"transfer events:               {len(transfers)}")


if __name__ == "__main__":
    main()
