-- Dashboard data: small aggregates by month x state x payer type, so the dashboard can filter in the browser.

-- name: cube_visits
SELECT to_char(date_trunc('month', v.visit_date), 'YYYY-MM')                 AS month,
       c.state, p.payer_type,
       CASE WHEN extract(isodow FROM v.visit_date) >= 6 THEN 'Weekend' ELSE 'Weekday' END AS day_type,
       count(*)                                                              AS scheduled,
       count(*) FILTER (WHERE v.status = 'Completed')                        AS completed,
       count(*) FILTER (WHERE v.status = 'Missed')                           AS missed,
       count(*) FILTER (WHERE v.status = 'Cancelled by client')              AS cancelled,
       count(*) FILTER (WHERE v.clock_in > v.scheduled_start + interval '15 minutes') AS late,
       count(*) FILTER (WHERE v.evv_verified = false)                        AS unverified,
       round(coalesce(sum(extract(epoch FROM v.clock_out - v.clock_in) / 3600), 0), 1) AS hours
FROM visits v
JOIN clients c USING (client_id)
JOIN payers p USING (payer_id)
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;

-- name: cube_claims
SELECT to_char(cl.service_month, 'YYYY-MM')                                  AS month,
       c.state, p.payer_type,
       count(*)                                                              AS claims,
       count(*) FILTER (WHERE cl.status = 'Denied')                          AS denied,
       count(*) FILTER (WHERE cl.status = 'Paid')                            AS paid,
       round(sum(cl.billed_amount), 2)                                       AS billed,
       round(coalesce(sum(cl.paid_amount), 0), 2)                            AS collected,
       coalesce(sum(cl.paid_date - cl.submitted_date) FILTER (WHERE cl.status = 'Paid'), 0) AS days_to_pay_sum,
       round(coalesce(sum(cl.billed_amount) FILTER (WHERE cl.status = 'Pending'), 0), 2) AS pending
FROM claims cl
JOIN clients c USING (client_id)
JOIN payers p ON p.payer_id = cl.payer_id
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- name: cube_denials
SELECT to_char(cl.service_month, 'YYYY-MM') AS month, c.state, p.payer_type, cl.denial_reason AS reason,
       count(*) AS denied, round(sum(cl.billed_amount), 2) AS denied_usd
FROM claims cl
JOIN clients c USING (client_id)
JOIN payers p ON p.payer_id = cl.payer_id
WHERE cl.status = 'Denied'
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;

-- name: cube_evv
WITH month_evv AS (
    SELECT client_id, date_trunc('month', visit_date)::date AS service_month,
           count(*) FILTER (WHERE evv_verified = false)     AS unverified
    FROM visits WHERE status = 'Completed' GROUP BY 1, 2
)
SELECT to_char(cl.service_month, 'YYYY-MM') AS month, c.state, p.payer_type,
       CASE WHEN e.unverified = 0 THEN '0' WHEN e.unverified = 1 THEN '1' ELSE '2+' END AS manual_entries,
       count(*) AS claims, count(*) FILTER (WHERE cl.status = 'Denied') AS denied
FROM claims cl
JOIN month_evv e USING (client_id, service_month)
JOIN clients c ON c.client_id = cl.client_id
JOIN payers p ON p.payer_id = cl.payer_id
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;
