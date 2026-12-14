-- Home-care operations: schema (PostgreSQL 16)
-- Synthetic data, Dec 2025 - Nov 2026. See data/generate.py.

DROP TABLE IF EXISTS claims, visits, clients, caregivers, payers CASCADE;

CREATE TABLE payers (
    payer_id     integer PRIMARY KEY,
    payer_name   text    NOT NULL,
    payer_type   text    NOT NULL CHECK (payer_type IN ('Medicaid', 'Private Pay', 'LTC Insurance'))
);

CREATE TABLE caregivers (
    caregiver_id     text PRIMARY KEY,
    state            char(2) NOT NULL,
    hire_date        date    NOT NULL,
    termination_date date,
    employment_type  text    NOT NULL,
    CHECK (termination_date IS NULL OR termination_date >= hire_date)
);

CREATE TABLE clients (
    client_id     text PRIMARY KEY,
    state         char(2) NOT NULL,
    payer_id      integer NOT NULL REFERENCES payers,
    care_type     text    NOT NULL,
    weekly_hours  integer NOT NULL CHECK (weekly_hours > 0),   -- authorised hours per week
    start_date    date    NOT NULL,
    end_date      date
);

CREATE TABLE visits (
    visit_id         integer PRIMARY KEY,
    client_id        text      NOT NULL REFERENCES clients,
    caregiver_id     text      NOT NULL REFERENCES caregivers,
    visit_date       date      NOT NULL,
    scheduled_start  timestamp NOT NULL,
    scheduled_hours  numeric(4,1) NOT NULL,
    status           text      NOT NULL CHECK (status IN ('Completed', 'Missed', 'Cancelled by client')),
    clock_in         timestamp,           -- EVV clock-in; only for completed visits
    clock_out        timestamp,
    evv_verified     boolean,             -- false = entered manually, not verified by EVV
    CHECK (status <> 'Completed' OR (clock_in IS NOT NULL AND clock_out > clock_in))
);

CREATE TABLE claims (
    claim_id        text PRIMARY KEY,
    client_id       text    NOT NULL REFERENCES clients,
    payer_id        integer NOT NULL REFERENCES payers,
    service_month   date    NOT NULL,     -- first day of the month billed
    billed_hours    numeric(8,2)  NOT NULL,
    billed_amount   numeric(12,2) NOT NULL,
    submitted_date  date    NOT NULL,
    status          text    NOT NULL CHECK (status IN ('Paid', 'Denied', 'Pending')),
    denial_reason   text,
    paid_amount     numeric(12,2),
    paid_date       date,
    UNIQUE (client_id, service_month)
);

CREATE INDEX visits_client_date ON visits (client_id, visit_date);
CREATE INDEX visits_caregiver   ON visits (caregiver_id);
CREATE INDEX claims_payer_month ON claims (payer_id, service_month);
