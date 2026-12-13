
CREATE SCHEMA IF NOT EXISTS dds;

BEGIN;

DROP TABLE IF EXISTS dds.fact_rates_daily;

CREATE TABLE dds.fact_rates_daily (
    rate_date           date       NOT NULL,
    base_currency       text       NOT NULL,
    quote_currency      text       NOT NULL,
    pair                text       NOT NULL,
    rate                numeric    NOT NULL,
    rate_prev           numeric,
    day_change_pct      numeric,
    period_first_rate   numeric    NOT NULL,
    period_last_rate    numeric    NOT NULL,
    period_change_pct   numeric    NOT NULL,
    period_avg          numeric    NOT NULL,
    period_min          numeric    NOT NULL,
    period_max          numeric    NOT NULL,
    volatility_pct      numeric    NOT NULL,
    PRIMARY KEY (rate_date, base_currency, quote_currency)
);

INSERT INTO dds.fact_rates_daily
WITH clean AS (
    SELECT o.rate_date, o.base_currency, o.quote_currency, o.rate
    FROM ods.exchange_rates o
    JOIN ref.currencies c1 ON c1.code = o.base_currency
    JOIN ref.currencies c2 ON c2.code = o.quote_currency
    WHERE o.rate > 0
),
enriched AS (
    SELECT
        rate_date,
        base_currency,
        quote_currency,
        base_currency || '/' || quote_currency AS pair,
        rate,
        LAG(rate) OVER (PARTITION BY base_currency, quote_currency ORDER BY rate_date) AS rate_prev,
        FIRST_VALUE(rate) OVER w AS period_first_rate,
        LAST_VALUE(rate)  OVER w AS period_last_rate,
        AVG(rate)         OVER w AS period_avg,
        MIN(rate)         OVER w AS period_min,
        MAX(rate)         OVER w AS period_max
    FROM clean
    WINDOW w AS (
        PARTITION BY base_currency, quote_currency
        ORDER BY rate_date
        ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
    )
)
SELECT
    rate_date,
    base_currency,
    quote_currency,
    pair,
    rate,
    rate_prev,
    CASE WHEN rate_prev IS NOT NULL
         THEN ROUND((rate / rate_prev - 1) * 100, 4)
    END AS day_change_pct,
    period_first_rate,
    period_last_rate,
    ROUND((period_last_rate / period_first_rate - 1) * 100, 4) AS period_change_pct,
    ROUND(period_avg, 6) AS period_avg,
    period_min,
    period_max,
    ROUND((period_max - period_min) / period_avg * 100, 4) AS volatility_pct
FROM enriched;

COMMIT;
