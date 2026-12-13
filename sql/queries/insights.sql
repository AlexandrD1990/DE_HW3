-- ============================================================
-- Контрольные вопросы задания: ответы из dds.fact_rates_daily
-- ============================================================

SELECT pair,
       ROUND(volatility_pct, 2) AS volatility_pct,
       period_min,
       period_max
FROM dds.fact_rates_daily
GROUP BY pair, volatility_pct, period_min, period_max
ORDER BY volatility_pct DESC
LIMIT 1;

SELECT pair,
       rate_date,
       rate,
       rate_prev,
       day_change_pct
FROM dds.fact_rates_daily
WHERE day_change_pct IS NOT NULL
  AND abs(day_change_pct) = (
      SELECT max(abs(day_change_pct))
      FROM dds.fact_rates_daily
      WHERE day_change_pct IS NOT NULL
        AND pair = dds.fact_rates_daily.pair
  )
ORDER BY abs(day_change_pct) DESC;

SELECT pair,
       period_first_rate,
       period_last_rate,
       ROUND(period_change_pct, 4) AS period_change_pct
FROM dds.fact_rates_daily
GROUP BY pair, period_first_rate, period_last_rate, period_change_pct
ORDER BY abs(period_change_pct) DESC
LIMIT 1;

SELECT pair,
       ROUND(volatility_pct, 2) AS volatility_pct
FROM dds.fact_rates_daily
GROUP BY pair, volatility_pct
ORDER BY volatility_pct
LIMIT 3;
