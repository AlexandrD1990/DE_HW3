
-- ПРОВЕРКА 1. Ключ и обязательные поля

WITH ods_keys AS (
    SELECT COUNT(*) AS ods_rows
    FROM ods.exchange_rates o
    JOIN ref.currencies c1 ON c1.code = o.base_currency
    JOIN ref.currencies c2 ON c2.code = o.quote_currency
    WHERE o.rate > 0
),
mart_check AS (
    SELECT
        COUNT(*)                              AS mart_rows,
        COUNT(DISTINCT (rate_date, base_currency, quote_currency)) AS mart_distinct,
        COUNT(*) FILTER (WHERE rate IS NULL
                               OR period_first_rate IS NULL
                               OR period_last_rate IS NULL
                               OR period_avg IS NULL
                               OR volatility_pct IS NULL) AS null_required
    FROM dds.fact_rates_daily
)
SELECT
    CASE WHEN o.ods_rows = m.mart_rows
          AND m.mart_rows = m.mart_distinct
          AND m.null_required = 0
         THEN 'PASS' ELSE 'FAIL' END AS check_status,
    o.ods_rows,
    m.mart_rows,
    m.mart_distinct,
    m.null_required
FROM ods_keys o, mart_check m;

-- ПРОВЕРКА 2. Содержательная сверка показателя с независимым расчётом

WITH indep AS (
    SELECT
        o.base_currency,
        o.quote_currency,
        LAG(o.rate) OVER (PARTITION BY o.base_currency, o.quote_currency ORDER BY o.rate_date) AS prev_rate,
        MAX(o.rate) OVER (PARTITION BY o.base_currency, o.quote_currency) AS max_rate,
        MIN(o.rate) OVER (PARTITION BY o.base_currency, o.quote_currency) AS min_rate,
        AVG(o.rate) OVER (PARTITION BY o.base_currency, o.quote_currency) AS avg_rate,
        o.rate,
        o.rate_date
    FROM ods.exchange_rates o
    JOIN ref.currencies c1 ON c1.code = o.base_currency
    JOIN ref.currencies c2 ON c2.code = o.quote_currency
    WHERE o.rate > 0
),
diff AS (
    SELECT
        m.pair,
        m.rate_date,
        abs(m.day_change_pct - ROUND((i.rate / i.prev_rate - 1) * 100, 4)) AS day_diff,
        abs(m.volatility_pct - ROUND((i.max_rate - i.min_rate) / i.avg_rate * 100, 4)) AS vol_diff
    FROM dds.fact_rates_daily m
    JOIN indep i
      ON i.rate_date = m.rate_date
     AND i.base_currency = m.base_currency
     AND i.quote_currency = m.quote_currency
    WHERE m.day_change_pct IS NOT NULL
)
SELECT
    CASE WHEN max(day_diff) <= 0.0001 AND max(vol_diff) <= 0.0001
         THEN 'PASS' ELSE 'FAIL' END AS check_status,
    max(day_diff) AS max_day_change_diff,
    max(vol_diff) AS max_volatility_diff,
    count(*) AS compared_rows
FROM diff;
