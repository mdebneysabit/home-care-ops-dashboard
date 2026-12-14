-- Home-care operations: analysis queries (PostgreSQL 16)
-- Each query starts with "-- name: <id> | <title>". scripts/run_analysis.py runs them in order and saves
-- every result to results/<id>.csv. Data are synthetic; "today" for receivables is 2026-12-10.


-- name: q01_kpis | Headline KPIs for the year
WITH v AS (
    SELECT count(*)                                              AS visits_scheduled,
           count(*) FILTER (WHERE status = 'Completed')          AS visits_completed,
           count(*) FILTER (WHERE status = 'Missed')             AS visits_missed,
           sum(extract(epoch FROM clock_out - clock_in) / 3600)  AS hours_delivered,
           count(*) FILTER (WHERE clock_in > scheduled_start + interval '15 minutes') AS late_clock_ins,
           count(DISTINCT client_id)                             AS clients_served,
           count(DISTINCT caregiver_id)                          AS caregivers_active
    FROM visits
), c AS (
    SELECT sum(billed_amount)                                       AS billed,
           sum(paid_amount)                                         AS collected,
           count(*) FILTER (WHERE status = 'Denied')::numeric / count(*) AS denial_rate,
           avg(paid_date - submitted_date) FILTER (WHERE status = 'Paid') AS avg_days_to_pay
    FROM claims
)
SELECT v.clients_served, v.caregivers_active, v.visits_scheduled,
       round(100.0 * v.visits_completed / v.visits_scheduled, 1)   AS completion_rate_pct,
       round(100.0 * v.visits_missed    / v.visits_scheduled, 2)   AS missed_rate_pct,
       round(v.hours_delivered)                                    AS hours_delivered,
       round(100.0 * v.late_clock_ins / v.visits_completed, 1)     AS late_clock_in_pct,
       round(c.billed)                                             AS billed_usd,
       round(c.collected)                                          AS collected_usd,
       round(100 * c.denial_rate, 1)                               AS denial_rate_pct,
       round(c.avg_days_to_pay, 1)                                 AS avg_days_to_pay
FROM v, c;


-- name: q02_monthly_trend | Monthly hours with month-over-month change and 3-month rolling average
WITH m AS (
    SELECT date_trunc('month', visit_date)::date AS month,
           count(*)                                              AS scheduled,
           count(*) FILTER (WHERE status = 'Missed')             AS missed,
           round(sum(extract(epoch FROM clock_out - clock_in) / 3600)) AS hours
    FROM visits
    GROUP BY 1
)
SELECT to_char(month, 'YYYY-MM')                                   AS month,
       scheduled,
       round(100.0 * missed / scheduled, 2)                        AS missed_rate_pct,
       hours,
       round(100.0 * (hours - lag(hours) OVER w) / lag(hours) OVER w, 1) AS hours_mom_pct,
       round(avg(hours) OVER (w ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)) AS hours_3m_avg
FROM m
WINDOW w AS (ORDER BY month)
ORDER BY month;


-- name: q03_missed_by_state | Missed-visit rate by state, weekdays vs weekends
SELECT c.state,
       count(*)                                                                    AS visits,
       round(100.0 * count(*) FILTER (WHERE v.status = 'Missed') / count(*), 2)    AS missed_rate_pct,
       round(100.0 * count(*) FILTER (WHERE v.status = 'Missed' AND extract(isodow FROM v.visit_date) < 6)
                   / nullif(count(*) FILTER (WHERE extract(isodow FROM v.visit_date) < 6), 0), 2)  AS weekday_missed_pct,
       round(100.0 * count(*) FILTER (WHERE v.status = 'Missed' AND extract(isodow FROM v.visit_date) >= 6)
                   / nullif(count(*) FILTER (WHERE extract(isodow FROM v.visit_date) >= 6), 0), 2) AS weekend_missed_pct
FROM visits v
JOIN clients c USING (client_id)
GROUP BY c.state
ORDER BY missed_rate_pct DESC;


-- name: q04_punctuality | Late EVV clock-ins (more than 15 minutes) by state and day type
SELECT c.state,
       CASE WHEN extract(isodow FROM v.visit_date) >= 6 THEN 'Weekend' ELSE 'Weekday' END AS day_type,
       count(*)                                                                                AS completed_visits,
       round(100.0 * count(*) FILTER (WHERE v.clock_in > v.scheduled_start + interval '15 minutes') / count(*), 1) AS late_pct,
       round(avg(extract(epoch FROM v.clock_in - v.scheduled_start) / 60)
             FILTER (WHERE v.clock_in > v.scheduled_start + interval '15 minutes'), 0)      AS avg_minutes_late_when_late
FROM visits v
JOIN clients c USING (client_id)
WHERE v.status = 'Completed'
GROUP BY c.state, day_type
ORDER BY c.state, day_type;


-- name: q05_claims_by_payer | Claim outcomes and collection by payer type
SELECT p.payer_type,
       count(*)                                                                   AS claims,
       round(sum(cl.billed_amount))                                               AS billed_usd,
       round(sum(cl.paid_amount))                                                 AS collected_usd,
       round(100.0 * count(*) FILTER (WHERE cl.status = 'Denied') / count(*), 1)  AS denial_rate_pct,
       round(100.0 * sum(cl.paid_amount) / sum(cl.billed_amount) FILTER (WHERE cl.status = 'Paid'), 1) AS paid_claims_collected_pct,
       round(avg(cl.paid_date - cl.submitted_date) FILTER (WHERE cl.status = 'Paid'), 1) AS avg_days_to_pay,
       round(sum(cl.billed_amount) FILTER (WHERE cl.status = 'Pending'))          AS pending_usd
FROM claims cl
JOIN payers p USING (payer_id)
GROUP BY p.payer_type
ORDER BY billed_usd DESC;


-- name: q06_denial_reasons | Why claims are denied
SELECT denial_reason,
       count(*)                                              AS denied_claims,
       round(sum(billed_amount))                             AS denied_usd,
       round(100.0 * count(*) / sum(count(*)) OVER (), 1)    AS share_pct
FROM claims
WHERE status = 'Denied'
GROUP BY denial_reason
ORDER BY denied_claims DESC;


-- name: q07_evv_vs_denials | Do unverified (manual) EVV entries lead to denials?
WITH month_evv AS (
    SELECT client_id,
           date_trunc('month', visit_date)::date              AS service_month,
           count(*) FILTER (WHERE evv_verified = false)       AS unverified_visits
    FROM visits
    WHERE status = 'Completed'
    GROUP BY 1, 2
)
SELECT CASE WHEN e.unverified_visits = 0 THEN 'All visits EVV-verified'
            WHEN e.unverified_visits = 1 THEN '1 manual entry'
            ELSE '2 or more manual entries' END               AS evv_group,
       count(*)                                               AS claims,
       round(100.0 * count(*) FILTER (WHERE cl.status = 'Denied') / count(*), 1) AS denial_rate_pct
FROM claims cl
JOIN month_evv e USING (client_id, service_month)
GROUP BY 1
ORDER BY min(e.unverified_visits);


-- name: q08_ar_aging | Accounts receivable aging (pending claims, as of 2026-12-10)
SELECT CASE WHEN age <= 30 THEN '0-30 days'
            WHEN age <= 60 THEN '31-60 days'
            WHEN age <= 90 THEN '61-90 days'
            ELSE 'Over 90 days' END                           AS age_bucket,
       count(*)                                               AS pending_claims,
       round(sum(billed_amount))                              AS pending_usd
FROM (SELECT billed_amount, date '2026-12-10' - submitted_date AS age
      FROM claims WHERE status = 'Pending') p
GROUP BY 1
ORDER BY min(age);


-- name: q09_caregiver_turnover | Caregiver turnover by state over the year
WITH base AS (
    SELECT state,
           count(*) FILTER (WHERE hire_date <= date '2025-12-01'
                              AND (termination_date IS NULL OR termination_date >= date '2025-12-01')) AS headcount_start,
           count(*) FILTER (WHERE hire_date <= date '2026-11-30'
                              AND (termination_date IS NULL OR termination_date > date '2026-11-30'))  AS headcount_end,
           count(*) FILTER (WHERE termination_date BETWEEN date '2025-12-01' AND date '2026-11-30')     AS leavers,
           count(*) FILTER (WHERE hire_date BETWEEN date '2025-12-01' AND date '2026-11-30')            AS hires
    FROM caregivers
    GROUP BY state
)
SELECT state, headcount_start, hires, leavers, headcount_end,
       round(100.0 * leavers / ((headcount_start + headcount_end) / 2.0), 1) AS annual_turnover_pct
FROM base
ORDER BY annual_turnover_pct DESC;


-- name: q10_caregiver_reliability | Caregivers with the most missed visits (at least 100 visits), ranked
WITH per AS (
    SELECT v.caregiver_id, cg.state,
           count(*)                                         AS visits,
           count(*) FILTER (WHERE v.status = 'Missed')      AS missed
    FROM visits v
    JOIN caregivers cg USING (caregiver_id)
    GROUP BY v.caregiver_id, cg.state
    HAVING count(*) >= 100
)
SELECT caregiver_id, state, visits, missed,
       round(100.0 * missed / visits, 1)                              AS missed_rate_pct,
       rank() OVER (ORDER BY missed::numeric / visits DESC)           AS rank_overall,
       rank() OVER (PARTITION BY state ORDER BY missed::numeric / visits DESC) AS rank_in_state
FROM per
ORDER BY rank_overall
LIMIT 10;


-- name: q11_authorised_vs_delivered | Clients receiving less than 85% of their authorised weekly hours
-- Full weeks only: each client's first and last week are partial, so they are left out.
WITH weekly AS (
    SELECT v.client_id,
           date_trunc('week', v.visit_date)::date                              AS week,
           sum(extract(epoch FROM v.clock_out - v.clock_in) / 3600)            AS hours,
           min(date_trunc('week', v.visit_date)) OVER (PARTITION BY v.client_id) AS first_week,
           max(date_trunc('week', v.visit_date)) OVER (PARTITION BY v.client_id) AS last_week
    FROM visits v
    WHERE v.status = 'Completed'
    GROUP BY v.client_id, date_trunc('week', v.visit_date)
), full_weeks AS (
    SELECT client_id, week, hours FROM weekly WHERE week > first_week AND week < last_week
), per_client AS (
    SELECT c.client_id, c.state, p.payer_type, c.weekly_hours AS authorised_weekly_hours,
           round(avg(w.hours), 1)                                              AS delivered_weekly_hours
    FROM clients c
    JOIN payers p USING (payer_id)
    JOIN full_weeks w USING (client_id)
    GROUP BY c.client_id, c.state, p.payer_type, c.weekly_hours
)
SELECT state,
       count(*)                                                                AS clients,
       count(*) FILTER (WHERE delivered_weekly_hours < 0.85 * authorised_weekly_hours) AS under_served,
       round(100.0 * count(*) FILTER (WHERE delivered_weekly_hours < 0.85 * authorised_weekly_hours) / count(*), 1) AS under_served_pct
FROM per_client
GROUP BY state
ORDER BY under_served_pct DESC;
