"""Batch maker: turns the Synthea claims extract into daily delivery files.

Written by Claude (Anthropic) as test equipment for this project. It is not part
of the pipeline: it only creates the messy input the pipeline has to handle.

What it does
------------
Synthea gives one clean file per table. A real claims feed arrives in pieces,
and the pieces are not clean. This script splits claims.csv and
claims_transactions.csv into:

  * one history batch (the oldest 90% of claims, by service date), dated 2026-12-31
  * 10 daily batches (the newest 10%), dated 2027-01-01 to 2027-01-10

and mixes four problems into the daily batches:

  duplicate   a claim from the previous batch is sent again, unchanged
  correction  a claim already sent comes back with a new status and a corrected
              charge amount (only the changed rows are sent)
  late        a claim is held back and arrives two batches after it should have
  stale       an old version of a corrected claim arrives after the correction

Every row gets one extra last column, SOURCE_UPDATED_AT: when the source system
last changed that row. It is how the pipeline tells a newer version from an
older one, whatever order the files arrive in.

Output (in data/batches/)
-------------------------
  claims_<date>.csv, claims_transactions_<date>.csv   the delivery files
  manifest_<date>.csv     what the sender says each file contains (rows, charge total)
  _answer_key.csv         which claim got which problem. Try to find them in
                          Snowflake before you open this.

Run:  python -I tools/make_batches.py data/synthea data/batches
The same input always gives the same output (fixed random seed).
"""

import csv
import random
import sys
from collections import defaultdict
from datetime import date, datetime, timedelta
from decimal import Decimal
from pathlib import Path

SEED = 42
HISTORY_SHARE = 0.90
DAILY_BATCHES = 10
HISTORY_DATE = date(2026, 12, 31)
FIRST_DAILY_DATE = date(2027, 1, 1)

DUPLICATES_PER_BATCH = 3
CORRECTIONS_PER_BATCH = 2
LATE_PER_BATCH = 2       # held back in batches 1-8, delivered two batches later
LATE_DELAY = 2
STALE_FROM_BATCH = 4     # stale versions start once there are corrections to undo

STAMP = "SOURCE_UPDATED_AT"


def read_csv(path):
    with open(path, newline="", encoding="utf-8") as f:
        reader = csv.DictReader(f)
        return reader.fieldnames, list(reader)


def write_csv(path, fieldnames, rows):
    with open(path, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)


def stamp_for(batch_date, minute=0):
    """Extraction time of a batch: 06:00 UTC on its date, plus a few minutes."""
    t = datetime(batch_date.year, batch_date.month, batch_date.day, 6, 0) + timedelta(minutes=minute)
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


def main(src_dir, out_dir):
    rng = random.Random(SEED)
    src_dir, out_dir = Path(src_dir), Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    for old in out_dir.glob("*.csv"):
        old.unlink()

    claim_cols, claims = read_csv(src_dir / "claims.csv")
    tx_cols, txs = read_csv(src_dir / "claims_transactions.csv")
    claim_cols_out = claim_cols + [STAMP]
    tx_cols_out = tx_cols + [STAMP]

    tx_by_claim = defaultdict(list)
    for t in txs:
        tx_by_claim[t["CLAIMID"]].append(t)

    # 1. Natural batch of each claim: oldest 90% -> history (0), rest -> 1..10.
    claims.sort(key=lambda c: (c["SERVICEDATE"], c["Id"]))
    n_hist = int(len(claims) * HISTORY_SHARE)
    recent = claims[n_hist:]
    natural = {c["Id"]: 0 for c in claims[:n_hist]}
    per = -(-len(recent) // DAILY_BATCHES)  # ceiling division
    for i, c in enumerate(recent):
        natural[c["Id"]] = 1 + i // per

    batch_dates = [HISTORY_DATE] + [FIRST_DAILY_DATE + timedelta(days=i) for i in range(DAILY_BATCHES)]
    claim_by_id = {c["Id"]: c for c in claims}

    # 2. Late claims: picked in batches 1..8, delivered LATE_DELAY batches later.
    delivered_in = dict(natural)
    late = []
    for b in range(1, DAILY_BATCHES - LATE_DELAY + 1):
        ids = sorted(i for i, nb in natural.items() if nb == b)
        for cid in rng.sample(ids, LATE_PER_BATCH):
            delivered_in[cid] = b + LATE_DELAY
            late.append((b + LATE_DELAY, cid, b))

    # Rows to write, per batch: lists of claim rows and transaction rows.
    out_claims = defaultdict(list)
    out_txs = defaultdict(list)
    key = []  # (problem, batch, claim_id, detail)

    # 3. First delivery of every claim. A late claim keeps the stamp of the batch
    #    it was extracted in: it was ready on time, it just arrived late.
    for cid, b in delivered_in.items():
        stamp = stamp_for(batch_dates[natural[cid]])
        out_claims[b].append({**claim_by_id[cid], STAMP: stamp})
        out_txs[b].extend({**t, STAMP: stamp} for t in tx_by_claim[cid])
    for b, cid, should in late:
        key.append(("late", b, cid, f"belongs in batch {batch_dates[should]}, delivered in {batch_dates[b]}"))

    # Latest version of each claim seen so far, to build corrections and stale copies.
    corrected = []  # (batch, claim_id, old_claim_row, old_tx_row)

    for b in range(1, DAILY_BATCHES + 1):
        sent_before = sorted(cid for cid, db in delivered_in.items() if db < b)
        prev_batch = sorted(cid for cid, db in delivered_in.items() if db == b - 1)

        # 4. Duplicates: claims from the previous batch, sent again unchanged.
        for cid in rng.sample(prev_batch, DUPLICATES_PER_BATCH):
            out_claims[b].extend(r for r in out_claims[b - 1] if r["Id"] == cid)
            out_txs[b].extend(r for r in out_txs[b - 1] if r["CLAIMID"] == cid)
            key.append(("duplicate", b, cid, f"same rows as batch {batch_dates[b - 1]}"))

        # 5. Corrections: new status, and one CHARGE line's amount changed.
        already = {c[1] for c in corrected}
        candidates = [cid for cid in sent_before
                      if cid not in already and any(t["TYPE"] == "CHARGE" for t in tx_by_claim[cid])]
        for cid in rng.sample(candidates, CORRECTIONS_PER_BATCH):
            stamp = stamp_for(batch_dates[b], minute=30)
            old_claim = {**claim_by_id[cid], STAMP: stamp_for(batch_dates[natural[cid]])}
            new_claim = {**claim_by_id[cid], STAMP: stamp,
                         "STATUS1": "CLOSED", "OUTSTANDING1": "0", "STATUSP": "CLOSED", "OUTSTANDINGP": "0"}
            charge = sorted((t for t in tx_by_claim[cid] if t["TYPE"] == "CHARGE"), key=lambda t: t["ID"])[0]
            old_amount = Decimal(charge["AMOUNT"])
            factor = Decimal(rng.choice(["0.90", "0.95", "1.05", "1.10"]))
            new_amount = (old_amount * factor).quantize(Decimal("0.01"))
            old_tx = {**charge, STAMP: old_claim[STAMP]}
            new_tx = {**charge, STAMP: stamp, "AMOUNT": f"{new_amount:.2f}"}
            if charge.get("UNITAMOUNT") and charge.get("UNITS") in ("1", "1.0"):
                new_tx["UNITAMOUNT"] = f"{new_amount:.2f}"
            out_claims[b].append(new_claim)
            out_txs[b].append(new_tx)
            corrected.append((b, cid, old_claim, old_tx))
            key.append(("correction", b, cid,
                        f"charge {charge['ID']} {old_amount:.2f} -> {new_amount:.2f}; status -> CLOSED"))

        # 6. Stale: the pre-correction version of a claim corrected 2+ batches ago.
        if b >= STALE_FROM_BATCH:
            pool = [c for c in corrected if c[0] <= b - 2 and c[1] not in {k[2] for k in key if k[0] == "stale"}]
            if pool:
                cb, cid, old_claim, old_tx = rng.choice(pool)
                out_claims[b].append(old_claim)
                out_txs[b].append(old_tx)
                key.append(("stale", b, cid,
                            f"old version ({old_claim[STAMP]}) arrives after the correction in {batch_dates[cb]}"))

    # 7. Write files, manifests and the answer key.
    for b, d in enumerate(batch_dates):
        c_name, t_name = f"claims_{d}.csv", f"claims_transactions_{d}.csv"
        write_csv(out_dir / c_name, claim_cols_out, out_claims[b])
        write_csv(out_dir / t_name, tx_cols_out, out_txs[b])
        charge_total = sum((Decimal(t["AMOUNT"]) for t in out_txs[b] if t["TYPE"] == "CHARGE"), Decimal("0"))
        write_csv(out_dir / f"manifest_{d}.csv",
                  ["BATCH_DATE", "FILE_NAME", "TABLE_NAME", "ROW_COUNT", "CHARGE_AMOUNT_TOTAL"],
                  [{"BATCH_DATE": d, "FILE_NAME": c_name, "TABLE_NAME": "CLAIMS",
                    "ROW_COUNT": len(out_claims[b]), "CHARGE_AMOUNT_TOTAL": ""},
                   {"BATCH_DATE": d, "FILE_NAME": t_name, "TABLE_NAME": "CLAIMS_TRANSACTIONS",
                    "ROW_COUNT": len(out_txs[b]), "CHARGE_AMOUNT_TOTAL": f"{charge_total:.2f}"}])
    write_csv(out_dir / "_answer_key.csv", ["PROBLEM", "BATCH_DATE", "CLAIM_ID", "DETAIL"],
              [{"PROBLEM": p, "BATCH_DATE": batch_dates[b], "CLAIM_ID": c, "DETAIL": d}
               for p, b, c, d in sorted(key, key=lambda k: (k[1], k[0], k[2]))])

    check(out_dir, batch_dates, claims, txs, key)


def check(out_dir, batch_dates, claims, txs, key):
    """Re-read what was written and confirm it is what the plan says."""
    seen_claims, seen_txs = set(), set()
    for d in batch_dates:
        _, c_rows = read_csv(out_dir / f"claims_{d}.csv")
        _, t_rows = read_csv(out_dir / f"claims_transactions_{d}.csv")
        _, m_rows = read_csv(out_dir / f"manifest_{d}.csv")
        assert int(m_rows[0]["ROW_COUNT"]) == len(c_rows), d
        assert int(m_rows[1]["ROW_COUNT"]) == len(t_rows), d
        seen_claims |= {r["Id"] for r in c_rows}
        seen_txs |= {r["ID"] for r in t_rows}
        print(f"{d}: {len(c_rows):>6} claim rows {len(t_rows):>7} transaction rows")
    assert seen_claims == {c["Id"] for c in claims}, "every claim is delivered"
    assert seen_txs == {t["ID"] for t in txs}, "every transaction is delivered"
    kinds = {k[0] for k in key}
    assert kinds == {"duplicate", "correction", "late", "stale"}, kinds
    counts = {p: sum(1 for k in key if k[0] == p) for p in sorted(kinds)}
    print("problems:", counts)
    print("check passed")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: python -I tools/make_batches.py <synthea_csv_dir> <output_dir>")
    main(sys.argv[1], sys.argv[2])
