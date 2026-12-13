
BEGIN;

CREATE TEMP TABLE affected_pairs AS
SELECT DISTINCT o.base_currency, o.quote_currency
FROM ods.exchange_rates o
LEFT JOIN dds.fact_rates_daily m
  ON m.rate_date = o.rate_date
 AND m.base_currency = o.base_currency
 AND m.quote_currency = o.quote_currency
WHERE o.rate > 0
  AND (m.rate_date IS NULL OR m.rate IS DISTINCT FROM o.rate);

INSERT INTO dds.fact_rates_daily (
    rate_date, base_currency, quote_currency, pair, rate,
    rate_prev, day_change_pct,
    period_first_rate, period_last_rate, period_change_pct,
    period_avg, period_min, period_max, volatility_pct
)
SELECT
    o.rate_date, o.base_currency, o.quote_currency,
    o.base_currency || '/' || o.quote_currency AS pair,
    o.rate,
    NULL, NULL,
    0, 0, 0, 0, 0, 0, 0
FROM ods.exchange_rates o
JOIN affected_pairs a
  ON a.base_currency = o.base_currency
 AND a.quote_currency = o.quote_currency
WHERE o.rate > 0
ON CONFLICT (rate_date, base_currency, quote_currency)
DO UPDATE SET rate = EXCLUDED.rate;

WITH ordered AS (
    SELECT
        rate_date, base_currency, quote_currency,
        LAG(rate) OVER (PARTITION BY base_currency, quote_currency ORDER BY rate_date) AS rate_prev
    FROM dds.fact_rates_daily
    WHERE (base_currency, quote_currency) IN (SELECT base_currency, quote_currency FROM affected_pairs)
)
UPDATE dds.fact_rates_daily m
SET rate_prev = o.rate_prev,
    day_change_pct = CASE WHEN o.rate_prev IS NOT NULL
                          THEN ROUND((m.rate / o.rate_prev - 1) * 100, 4)
                     END
FROM ordered o
WHERE m.rate_date = o.rate_date
  AND m.base_currency = o.base_currency
  AND m.quote_currency = o.quote_currency;

WITH agg AS (
    SELECT
        base_currency, quote_currency,
        FIRST_VALUE(rate) OVER w AS period_first_rate,
        LAST_VALUE(rate)  OVER w AS period_last_rate,
        AVG(rate)         OVER w AS period_avg,
        MIN(rate)         OVER w AS period_min,
        MAX(rate)         OVER w AS period_max
    FROM dds.fact_rates_daily
    WHERE (base_currency, quote_currency) IN (SELECT base_currency, quote_currency FROM affected_pairs)
    WINDOW w AS (
        PARTITION BY base_currency, quote_currency
        ORDER BY rate_date
        ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
    )
)
UPDATE dds.fact_rates_daily m
SET period_first_rate = a.period_first_rate,
    period_last_rate = a.period_last_rate,
    period_change_pct = ROUND((a.period_last_rate / a.period_first_rate - 1) * 100, 4),
    period_avg = ROUND(a.period_avg, 6),
    period_min = a.period_min,
    period_max = a.period_max,
    volatility_pct = ROUND((a.period_max - a.period_min) / a.period_avg * 100, 4)
FROM agg a
WHERE m.base_currency = a.base_currency
  AND m.quote_currency = a.quote_currency;

COMMIT;