"""Generate a SYNTHETIC home-care operations dataset (Dec 2025 - Nov 2026).

Every row is made up. Names, IDs and amounts are random; patterns (for example a state with more
missed visits) were planted on purpose so the SQL analysis has something real to find.

    python data/generate.py            # writes data/*.csv
"""
from __future__ import annotations

import csv
import random
from datetime import date, datetime, timedelta
from pathlib import Path

random.seed(20261214)
OUT = Path(__file__).parent
START, END = date(2025, 12, 1), date(2026, 11, 30)
AS_OF = date(2026, 12, 10)          # claims status is as of this day

STATES = {"NY": 0.40, "NJ": 0.25, "PA": 0.20, "FL": 0.15}
PAYERS = [  # payer_id, name, type, share of clients, hourly rate by state
    (1, "Medicaid Managed Care", "Medicaid", 0.48, {"NY": 28.5, "NJ": 27.0, "PA": 25.5, "FL": 24.0}),
    (2, "Medicaid Fee-for-Service", "Medicaid", 0.17, {"NY": 27.0, "NJ": 26.0, "PA": 24.5, "FL": 23.0}),
    (3, "Private Pay", "Private Pay", 0.20, {"NY": 34.0, "NJ": 33.0, "PA": 31.0, "FL": 30.0}),
    (4, "Long-Term Care Insurance", "LTC Insurance", 0.15, {"NY": 31.0, "NJ": 30.5, "PA": 29.0, "FL": 28.0}),
]
CARE_TYPES = [("Personal Care", 0.55), ("Companion Care", 0.30), ("Specialized Care", 0.15)]
DENIAL_REASONS = ["Missing authorization", "Eligibility lapsed", "Duplicate claim", "Coding error"]


def pick(weighted):
    r, acc = random.random(), 0.0
    for value, w in weighted:
        acc += w
        if r <= acc:
            return value
    return weighted[-1][0]


def rand_date(a: date, b: date) -> date:
    return a + timedelta(days=random.randint(0, (b - a).days))


def month_end(d: date) -> date:
    nxt = date(d.year + (d.month == 12), d.month % 12 + 1, 1)
    return nxt - timedelta(days=1)


# --- caregivers -----------------------------------------------------------------------------------
caregivers = []
for cid in range(1, 461):
    state = pick(list(STATES.items()))
    hired = rand_date(date(2022, 1, 1), date(2025, 11, 30)) if cid <= 380 else rand_date(START, date(2026, 10, 31))
    left = None
    if random.random() < 0.26 and hired + timedelta(days=30) <= END:   # about a quarter leave during the year
        left = rand_date(max(hired + timedelta(days=30), START), END)
    caregivers.append(dict(caregiver_id=f"CG{cid:04d}", state=state, hire_date=hired, termination_date=left,
                           employment_type=pick([("Full-time", 0.55), ("Part-time", 0.45)])))


def active_caregivers(state, d):
    return [c for c in caregivers if c["state"] == state and c["hire_date"] <= d
            and (c["termination_date"] is None or c["termination_date"] >= d)]


# --- clients --------------------------------------------------------------------------------------
clients = []
for n in range(1, 721):
    state = pick(list(STATES.items()))
    payer = pick([(p[0], p[3]) for p in PAYERS])
    started = rand_date(date(2023, 1, 1), date(2025, 11, 30)) if n <= 540 else rand_date(START, date(2026, 11, 15))
    ended = None
    if random.random() < 0.22 and started + timedelta(days=21) <= END:
        ended = rand_date(max(started + timedelta(days=21), START), END)
    clients.append(dict(client_id=f"CL{n:04d}", state=state, payer_id=payer, care_type=pick(CARE_TYPES),
                        weekly_hours=random.choice([8, 12, 16, 20, 24, 30, 40]), start_date=started, end_date=ended))

# --- visits ---------------------------------------------------------------------------------------
visits, vid = [], 0
for cl in clients:
    first, last = max(cl["start_date"], START), min(cl["end_date"] or END, END)
    if first > last:
        continue
    hours_per_visit = 4 if cl["weekly_hours"] <= 16 else random.choice([4, 6, 8])
    per_week = max(1, round(cl["weekly_hours"] / hours_per_visit))
    days = sorted(random.sample(range(7), min(per_week, 7)))
    start_hour = random.choice([7, 8, 9, 10, 12, 14, 16])
    pool = active_caregivers(cl["state"], first) or [c for c in caregivers if c["state"] == cl["state"]]
    primary = random.choice(pool)
    d = first - timedelta(days=first.weekday())
    while d <= last:
        for wd in days:
            day = d + timedelta(days=wd)
            if day < first or day > last:
                continue
            vid += 1
            weekend = day.weekday() >= 5
            cg = primary
            if (primary["termination_date"] and primary["termination_date"] < day) or random.random() < 0.18:
                cover = active_caregivers(cl["state"], day)
                cg = random.choice(cover) if cover else primary
                if primary["termination_date"] and primary["termination_date"] < day and cover:
                    primary = cg
            # planted patterns: PA misses more visits; December and weekends are worse
            p_missed = 0.022 + (0.025 if cl["state"] == "PA" else 0) + (0.015 if day.month == 12 else 0) + (0.01 if weekend else 0)
            p_cancel = 0.025
            r = random.random()
            status = "Missed" if r < p_missed else "Cancelled by client" if r < p_missed + p_cancel else "Completed"
            sched = datetime.combine(day, datetime.min.time()) + timedelta(hours=start_hour)
            clock_in = clock_out = None
            evv_verified = None
            if status == "Completed":
                # planted: weekends and NJ have more late clock-ins (>15 min)
                p_late = 0.07 + (0.07 if weekend else 0) + (0.04 if cl["state"] == "NJ" else 0)
                late = random.random() < p_late
                delay = random.randint(16, 75) if late else random.randint(-10, 14)
                clock_in = sched + timedelta(minutes=delay)
                worked = hours_per_visit * 60 - max(0, delay) + random.randint(-10, 10)
                clock_out = clock_in + timedelta(minutes=max(60, worked))
                # manual (unverified) EVV entries: more common for fee-for-service Medicaid
                evv_verified = random.random() > (0.07 if cl["payer_id"] == 2 else 0.025)
            visits.append(dict(visit_id=vid, client_id=cl["client_id"], caregiver_id=cg["caregiver_id"],
                               visit_date=day, scheduled_start=sched, scheduled_hours=hours_per_visit,
                               status=status, clock_in=clock_in, clock_out=clock_out, evv_verified=evv_verified))
        d += timedelta(days=7)

# --- claims (one per client per service month) ----------------------------------------------------
by_client_month = {}
for v in visits:
    if v["status"] == "Completed":
        key = (v["client_id"], v["visit_date"].replace(day=1))
        h = (v["clock_out"] - v["clock_in"]).total_seconds() / 3600
        agg = by_client_month.setdefault(key, [0.0, 0])
        agg[0] += h
        agg[1] += 0 if v["evv_verified"] else 1
client_by_id = {c["client_id"]: c for c in clients}
payer_by_id = {p[0]: p for p in PAYERS}
claims, clm = [], 0
for (client_id, month), (hours, unverified) in sorted(by_client_month.items()):
    cl = client_by_id[client_id]
    payer = payer_by_id[cl["payer_id"]]
    clm += 1
    hours = round(hours, 2)
    billed = round(hours * payer[4][cl["state"]], 2)
    submitted = month_end(month) + timedelta(days=random.randint(3, 12))
    base = {"Medicaid": 0.045, "Private Pay": 0.015, "LTC Insurance": 0.06}[payer[2]]
    p_deny = base + min(0.30, 0.12 * unverified)          # planted: unverified EVV visits drive denials
    status, reason, paid, paid_date = "Paid", None, None, None
    if random.random() < p_deny:
        status = "Denied"
        reason = "EVV mismatch" if unverified and random.random() < 0.7 else random.choice(DENIAL_REASONS)
    else:
        lag = {"Medicaid": (22, 48), "Private Pay": (5, 18), "LTC Insurance": (28, 65)}[payer[2]]
        paid_date = submitted + timedelta(days=random.randint(*lag))
        if paid_date > AS_OF:
            status, paid_date = "Pending", None
        else:
            paid = billed if random.random() > 0.08 else round(billed * random.uniform(0.85, 0.98), 2)
    claims.append(dict(claim_id=f"CLM{clm:06d}", client_id=client_id, payer_id=cl["payer_id"], service_month=month,
                       billed_hours=hours, billed_amount=billed, submitted_date=submitted, status=status,
                       denial_reason=reason, paid_amount=paid, paid_date=paid_date))


def write(name, rows, cols):
    with open(OUT / f"{name}.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(cols)
        for r in rows:
            w.writerow(["" if r[c] is None else r[c].isoformat(sep=" ") if isinstance(r[c], datetime)
                        else r[c].isoformat() if isinstance(r[c], date) else r[c] for c in cols])
    print(f"{name:11s} {len(rows):7,d} rows")


write("payers", [dict(payer_id=p[0], payer_name=p[1], payer_type=p[2]) for p in PAYERS], ["payer_id", "payer_name", "payer_type"])
write("caregivers", caregivers, ["caregiver_id", "state", "hire_date", "termination_date", "employment_type"])
write("clients", clients, ["client_id", "state", "payer_id", "care_type", "weekly_hours", "start_date", "end_date"])
write("visits", visits, ["visit_id", "client_id", "caregiver_id", "visit_date", "scheduled_start", "scheduled_hours",
                         "status", "clock_in", "clock_out", "evv_verified"])
write("claims", claims, ["claim_id", "client_id", "payer_id", "service_month", "billed_hours", "billed_amount",
                         "submitted_date", "status", "denial_reason", "paid_amount", "paid_date"])
