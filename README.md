# DE HW3: витрина курсов валют

## Связь с ДЗ2

ДЗ3 продолжает [ДЗ2](https://github.com/AlexandrD1990/DE_HW2): ODS-слой `ods.exchange_rates` (322 строки, 7 пар USD → AUD/CAD/CHF/CNY/EUR/GBP/JPY, 2026-10-01…2026-11-15) из ДЗ2 используется как вход. Витрина `dds.fact_rates_daily` строится поверх него. Extract/Load и слои STG/ODS не переделываются — берутся из ДЗ2.

## Проектирование аналитического результата

**Потребитель:** финансовый аналитик / трейдер, который отслеживает
поведение основных валютных пар к USD за отчётный период.

**Вопросы, на которые отвечает витрина:**
1. Какая пара самая волатильная за период и насколько велик разброс курса?
2. Какой день дал максимальное дневное движение по каждой паре?
3. Как изменился курс пары от начала к концу периода?

**Гранулярность:** одна строка = один курс одной пары за одну дату.
Ключ: `(rate_date, base_currency, quote_currency)`, PK — уникальность и
NOT NULL гарантированы схемой.

**Измерения:** `rate_date`, `base_currency`, `quote_currency`, `pair`.

**Показатели (все — числовые, на дату):**
- `rate` — курс пары (факт из ODS);
- `rate_prev` — курс предыдущей торговой даты той же пары;
- `day_change_pct` — дневное изменение, % = (rate / rate_prev − 1) × 100;
- `period_first_rate`, `period_last_rate`, `period_change_pct` — уровни
  и изменение за весь период, %;
- `period_avg`, `period_min`, `period_max` — статистика за период;
- `volatility_pct` — волатильность, % = (max − min) / avg × 100.

Показатели периода повторяются в каждой строке пары — это упрощает
фильтрацию и сравнение в BI без повторного агрегирования.


**Фильтры включения/исключения (бизнес-правила):**
- курс должен быть положительным (`rate > 0`);
- обе валюты пары должны быть в справочнике `ref.currencies`.

**Логическая модель:** звёздная упрощённая — одна fact-таблица с
денормализованными показателями периода (свойства уровня «пара»,
а не отдельной строки) — допустимо для read-only аналитической витрины.

**Физическое представление:** обычная таблица PostgreSQL, а не view:
- показатели периода считаются через оконные функции за один проход;
- таблица даёт стабильные планы запросов BI и возможность индексов;
- обновление — полный пересчёт внутри транзакции
  (DROP + CREATE + INSERT): при 322 строках это мгновенно и идемпотентно,
  повторный запуск не дублирует строки и не меняет показатели.


## Что сделано

На основе ODS-слоя из ДЗ2 построена витрина `dds.fact_rates_daily`
в базе `raw_data` (PostgreSQL 15, контейнер `de_postgres`).

**Источник:** `ods.exchange_rates` — 322 строки,
7 пар USD → AUD/CAD/CHF/CNY/EUR/GBP/JPY, период 2026-10-01…2026-11-15.

## Схема пути данных

```
ODS (ДЗ2): ods.exchange_rates (322)
   |  sql/mart/dds_fact_rates_daily.sql
   v
DDS: dds.fact_rates_daily (322)
   |  Metabase (3 карточки + фильтр)
   v
Dashboard «Курсы валют»
```

**Зерно витрины:** одна строка = (rate_date, base_currency, quote_currency).

**Поля:**
- `rate` — курс пары на дату;
- `rate_prev`, `day_change_pct` — предыдущий курс и дневное изменение в %
  (для первой даты пары — NULL);
- `period_first_rate`, `period_last_rate`, `period_change_pct` — первый,
  последний курс и изменение за весь период;
- `period_avg`, `period_min`, `period_max`, `volatility_pct` — средний,
  минимальный, максимальный курс и волатильность
  ((max − min) / avg × 100).

**Бизнес-логика:** строки с нулевым/отрицательным курсом и валюты,
отсутствующие в `ref.currencies`, в витрину не попадают.

## Запуск

1. Поднять Postgres (контейнер `de_postgres`) из `DE_HW3`:
    ```bash
    cd ~/inst/DE_HW3
    docker compose up -d
    docker compose ps
    ```

2. Построить витрину:
    ```bash
    docker exec -i de_postgres psql -U de_user -d raw_data < sql/mart/dds_fact_rates_daily.sql
    ```
3. Запустить Metabase:

    ```bash
    docker run -d --name metabase -p 3000:3000 metabase/metabase:latest
    docker network connect de_hw3_default metabase
    ```

Пересчёт идемпотентен: витрина пересоздаётся внутри транзакции
(DROP TABLE + CREATE TABLE + INSERT), повторный запуск не дублирует строки
(проверено: 322 строки и 322 уникальных ключа до и после повторного прогона).

## Ответы на контрольные вопросы

| Вопрос | Ответ |
|---|---|
| Самая волатильная пара за период | USD/EUR, волатильность 12.74% |
| Максимальное дневное изменение | USD/EUR, 2026-10-02: −11.40% за день |
| Максимальное изменение за период | USD/EUR: −9.65% (0.99999 → 0.90354) |
| Самые спокойные пары | USD/CNY (0.83%), USD/GBP и USD/JPY (по 1.88%) |

**Замечание о данных:** в фиксированном сэмпле 2026-10-02 курс USD/EUR
падает с 0.99999 до 0.88598 (−11.4% за день) — аномалия присутствует
уже в сырых данных ODS, витрина отражает их как есть.

## Проверки

**Автоматические проверки** (`sql/queries/checks.sql`, запуск:
`docker exec -i de_postgres psql -U de_user -d raw_data < sql/queries/checks.sql`):

**Ключ и обязательные поля** — PASS: `ods_rows = mart_rows = mart_distinct = 322`,
   `null_required = 0`. Витрина полна относительно ODS с учётом бизнес-фильтров,
   ключ уникален, обязательные показатели не NULL.
**Содержательная сверка с независимым расчётом** — PASS: показатели
   `day_change_pct` и `volatility_pct` пересчитаны из ODS напрямую
   (без обращения к логике витрины) и сравнены со значениями витрины:
   максимальное расхождение 0.0000 на 315 сравниваемых строках
   (322 − 7 первых дат пар, где дневного изменения по определению нет).

**Повтор на том же входе**: повторный запуск `sql/mart/dds_fact_rates_daily.sql`
дал снова `INSERT 0 322`, счётчики не изменились — пересчёт идемпотентен.

**Контрольные запросы**: `sql/queries/insights.sql` — ответы на вопросы
аналитика.

## BI-дашборд

**Инструмент:** Metabase (Docker).

**Подключение БД:**
1. Открыть http://localhost:3000, войти.
2. Settings → Admin settings → Databases → Add database.
3. Заполнить:
   - Type: PostgreSQL
   - Host: `de_postgres`
   - Port: `5432`
   - Database: `raw_data`
   - User: `de_user`
   - Password: из `.env`
4. Save, дождаться синхронизации.

**3 карточки (через веб-интерфейс Metabase):**

1. **KPI «Самая волатильная пара»**
   - New -> Question -> `dds.fact_rates_daily`.
   - Aggregation: Max of `volatility_pct`, Group by `pair`.
   - Visualization: Bar.
   - Save as «Самая волатильная пара».

2. **Динамика USD/EUR**
   - New -> Question -> `dds.fact_rates_daily`.
   - Filter: `pair = USD/EUR`.
   - Summarize: без агрегации (Raw data), X = `rate_date`, Y = `rate`.
   - Visualization: Line.
   - Save as «Динамика USD/EUR».

3. **Топ-3 волатильных пар**
   - New -> Question -> `dds.fact_rates_daily`.
   - Aggregation: Max of `volatility_pct`, Group by `pair`, Sort desc, Row limit 3.
   - Visualization: Bar.
   - Save as «Топ-3 волатильных пар».

**Дашборд:**
- New -> Dashboard -> «Курсы валют».
- Добавить 3 карточки.
- Add filter -> Text -> поле `pair` -> привязать к карточкам 1 и 3.

Скриншоты дашборда: 
- `docs/dashboard_all.png` (без фильтра) и
- `docs/dashboard_filter_eur.png` (фильтр `USD/EUR`, сверка с SQL).

## Сверка BI с SQL

Карточка «Самая волатильная пара» в BI (без фильтра): `USD/EUR, 12.74`.

```sql
SELECT pair, MAX(volatility_pct) AS max_volatility_pct
FROM dds.fact_rates_daily
GROUP BY pair
ORDER BY max_volatility_pct DESC;
```

Карточка «Самая волатильная пара» с фильтром USD/EUR: `12.74`.

```sql
SELECT pair, MAX(volatility_pct) AS max_volatility_pct
FROM dds.fact_rates_daily
WHERE pair = 'USD/EUR'
ORDER BY max_volatility_pct DESC;
```

## Оптимизация

Запрос карточки «Динамика USD/EUR»:
```sql
SELECT rate_date, rate
FROM dds.fact_rates_daily
WHERE pair = 'USD/EUR'
ORDER BY rate_date;
```

**До индекса:** Seq Scan + Sort, Rows Removed by Filter: 276, Buffers: shared hit=3 read=5, Execution Time: 0.756 ms.

**Индекс:**
```sql
CREATE INDEX idx_fact_rates_pair_date ON dds.fact_rates_daily (pair, rate_date);
```

**После:** (enable_seqscan=off): Bitmap Index Scan on idx_fact_rates_pair_date + Bitmap Heap Scan, Index Cond: (pair = 'USD/EUR'), Heap Blocks: exact=2, Buffers: shared hit=5 read=2, Execution Time: 0.126 ms.

## Инкрементальное обновление

Полный пересчёт: `sql/mart/dds_fact_rates_daily.sql` (DROP + CREATE + INSERT).
Инкрементальное обновление: `sql/mart/dds_fact_rates_daily_incremental.sql`.

**Как работает инкремент:**
1. `affected_pairs` - находит пары, у которых в ODS есть новые/изменённые строки (сравнение с витриной по ключу и `rate`).
2. `INSERT ... ON CONFLICT DO UPDATE` - добавляет/обновляет только эти строки.
3. `rate_prev`, `day_change_pct` - пересчитывает `LAG` только для затронутых пар.
4. `period_*`, `volatility_pct` - пересчитывает оконные агрегаты только для затронутых пар.
5. Всё в транзакции (`BEGIN ... COMMIT`).

**Демонстрация (`evidence/incremental.log`):**
- до: ODS 322, витрина 322, `2026-10-01..2026-11-15`;
- вставка новой даты в ODS: `2026-11-16 USD/EUR 0.900000` (`INSERT 0 1`);
- инкремент: `affected_pairs = 1` (USD/EUR), `INSERT 0 47`, `UPDATE 47`, `UPDATE 47`;
- после: ODS 323, витрина 323, `MAX=2026-11-16`;
- `USD/EUR`: `period_last_rate = 0.900000`, `period_change_pct = -9.9991`, `volatility_pct = 12.7353`;
- другие пары (`USD/AUD`, `USD/CAD`, `USD/CHF`, `USD/CNY`, `USD/GBP`, `USD/JPY`): `max_date = 2026-11-15` - не тронуты;
- повтор инкремента: `SELECT 0`, `INSERT 0 0`, `UPDATE 0` - витрина 323 (не изменилась);
- cleanup: тестовая строка удалена, витрина возвращена к 322.

**Когда использовать:** полный пересчёт — при пересоздании витрины с нуля; инкремент - при появлении новых дат/изменении курсов в ODS (обновляются только затронутые пары).
