/* ================================================================================================
   GEN BUS 895 — Assignment 1 (Parts 1, 2, 3 combined)
   Dataset: subscription_data.project_data.ol_subscriptions, ol_customer_demog

   Annotated version: every query as run, with commentary on the reasoning behind it.

   READING NOTE — three near-duplicate "row-level ARR" views exist in this file:
     - Part 1: ol_arr_row_level              (unqualified name, uses 365)
     - Part 2: ...project_data.ol_arr_row_level  (schema-qualified, uses 365.0)
     - Part 3: ...project_data.ol_row_arr        (different name entirely, uses 365)
   All three do the same thing: annualize subscription_amount into a run-rate ARR figure.
   This isn't a bug — each part was written independently across different weeks, and each
   part's CREATE OR REPLACE VIEW only touches its own view name, so nothing gets clobbered
   when this file runs top to bottom. It IS redundant compute, though. If this were going into
   a production pipeline (or the team project), collapsing all three into one shared view
   would be the right move. Left as-is here since each part needs to stand on its own for
   grading, and rewriting Part 1/Part 3 to point at Part 2's view risks changing something
   that already scored.
   ================================================================================================ */


/* ================================================================================================
   PART 1 — ARR Snapshot (Overall and by Product), Dec 1st 2019-2024
   ================================================================================================ */
--Assignment 1

/* WHY row_arr and not raw subscription_amount:
   subscription_amount is CONTRACTED value — whatever was actually paid for that specific
   subscription term (could be a $50 monthly plan or a $600 annual plan). ARR needs to be
   an ANNUALIZED RUN RATE, i.e. "if this subscription ran for a full year, what would it be
   worth." So we take the dollar amount and scale it by (365 / actual days in the term).
   A monthly $50 sub (30-day term) becomes ~$608/yr; annual $600 stays ~$600/yr.
   This contracted-vs-annualized-run-rate distinction is one of those "confuse them and
   your numbers are wrong" traps — the whole point of row_arr is to normalize different
   subscription lengths onto the same annual footing so they can be summed meaningfully. */

-- Step 1: row-level annualized run rate for every subscription
CREATE OR REPLACE VIEW ol_arr_row_level AS
SELECT
  *,
  CASE WHEN DATEDIFF(DAY, subscription_start_date, subscription_end_date) <> 0
  THEN subscription_amount * 365 / DATEDIFF(DAY, subscription_start_date, subscription_end_date)
  ELSE 0 END AS row_arr
FROM subscription_data.project_data.ol_subscriptions;
-- Defensive coding note: the CASE/ELSE 0 guard exists so a same-day start/end (0-day term,
-- which shouldn't occur given the 7-day-minimum rule in the data, but cheap insurance
-- either way) doesn't throw a divide-by-zero and blow up the whole view.

/* WHY the INNER JOIN pattern for Step 2:
   This is effectively "for each of the 6 Dec-1 snapshot dates, keep this subscription row
   ONLY IF that snapshot date falls inside the subscription's [start_date, end_date] window."
   It's a classic point-in-time membership join: cross every subscription against every
   candidate date, then use the ON clause as a filter rather than a true join key. A sub
   that ran 2021-03-01 to 2022-03-01 will match Dec-21 (yes, inside the window) but not
   Dec-19, Dec-20, Dec-22, etc. INNER JOIN (not LEFT) is deliberate — a subscription that
   wasn't active on any of the 6 snapshot dates contributes zero rows, which is correct;
   we don't want phantom rows with NULL ARR cluttering the aggregation below. */

-- Step 2: tag each subscription with which Dec-1 snapshot dates it was active on
CREATE OR REPLACE VIEW ol_arr_snapshot AS
SELECT customer_id, product, snapshot_date, row_arr
FROM ol_arr_row_level
INNER JOIN (
  SELECT * FROM (VALUES
    (DATE '2019-12-01'),
    (DATE '2020-12-01'),
    (DATE '2021-12-01'),
    (DATE '2022-12-01'),
    (DATE '2023-12-01'),
    (DATE '2024-12-01')
  ) AS snaps(snapshot_date)
) X
ON subscription_start_date <= snapshot_date AND subscription_end_date >= snapshot_date;

-- Question 1: total company ARR as of Dec 1, each year
-- Reporting-layer pattern: pivot the long-form snapshot view into wide "Dec-19...Dec-24"
-- columns using SUM(CASE WHEN...) — same pivot idiom you'll reuse constantly this course.
-- Column aliases are quoted ("Dec-19") specifically so they render as the exact header
-- text the assignment PDF asks for, hyphen and all.
SELECT
  SUM(CASE WHEN snapshot_date = '2019-12-01' THEN row_arr END) AS "Dec-19",
  SUM(CASE WHEN snapshot_date = '2020-12-01' THEN row_arr END) AS "Dec-20",
  SUM(CASE WHEN snapshot_date = '2021-12-01' THEN row_arr END) AS "Dec-21",
  SUM(CASE WHEN snapshot_date = '2022-12-01' THEN row_arr END) AS "Dec-22",
  SUM(CASE WHEN snapshot_date = '2023-12-01' THEN row_arr END) AS "Dec-23",
  SUM(CASE WHEN snapshot_date = '2024-12-01' THEN row_arr END) AS "Dec-24"
FROM ol_arr_snapshot;

-- Question 2: same thing, broken out by product
SELECT
  product AS "Product",
  SUM(CASE WHEN snapshot_date = '2019-12-01' THEN row_arr END) AS "Dec-19",
  SUM(CASE WHEN snapshot_date = '2020-12-01' THEN row_arr END) AS "Dec-20",
  SUM(CASE WHEN snapshot_date = '2021-12-01' THEN row_arr END) AS "Dec-21",
  SUM(CASE WHEN snapshot_date = '2022-12-01' THEN row_arr END) AS "Dec-22",
  SUM(CASE WHEN snapshot_date = '2023-12-01' THEN row_arr END) AS "Dec-23",
  SUM(CASE WHEN snapshot_date = '2024-12-01' THEN row_arr END) AS "Dec-24"
FROM ol_arr_snapshot
GROUP BY product
ORDER BY product;

/* ================================================================================================
   PART 2 — ARR Waterfall (New/Expansion/Contraction/Churn), Net & Gross Retention Rate
   ================================================================================================ */

/*************************************************************************************************************
GEN BUS 895 – Assignment 1, Part 2
Dataset: subscription_data.project_data.ol_subscriptions
Key differences from practice set:
  - Snapshot dates: December 1st of each year (not January 1st)
  - subscription_amount  → replaces bookings
  - subscription_start_date / subscription_end_date → replaces start_date / end_date
  - customer_id          → replaces customer_name
  - product              → replaces product_family
  - Change metrics MUST be calculated at customer_id + product level before any rollup
*************************************************************************************************************/


/*************************************************************************************************************
FOUNDATION LAYER 1: Row-level ARR
Annualizes each subscription row. Divide-by-zero guard retained per standing preference.
*************************************************************************************************************/

CREATE OR REPLACE VIEW subscription_data.project_data.ol_arr_row_level AS
SELECT *,
    CASE WHEN DATEDIFF(DAY, subscription_start_date, subscription_end_date) <> 0
         THEN subscription_amount * 365.0
              / DATEDIFF(DAY, subscription_start_date, subscription_end_date)
         ELSE 0
    END AS row_arr
FROM subscription_data.project_data.ol_subscriptions;


/*************************************************************************************************************
FOUNDATION LAYER 2: Dec 1st Snapshot
Cross joins every subscription row against six Dec 1st snapshot dates.
Sums row_arr only when the snapshot date falls within the subscription window.
Aggregates at customer_id + product level as required by the assignment note.

WHY customer_id + product, and why this matters more here than in Part 1:
The assignment's Note under Q5 is explicit: new/expansion/contraction/churn MUST be
calculated at the customer_id (+ product, for the by-product cut) level BEFORE rolling up
to a total. This is not a style preference — it changes the actual numbers. Example: if
Customer A drops Product X (-$500) but adds Product Y (+$800) in the same period, computing
change metrics on the ALREADY-SUMMED total ARR ($500 -> $800, net +$300) would misclassify
this as pure "expansion." Computed correctly at the customer+product grain first, it's
$500 of churn on Product X blended with $800 of new business on Product Y — two completely
different signals that a leadership team would want to act on differently. Roll up AFTER
classifying, never before.
*************************************************************************************************************/

CREATE OR REPLACE VIEW subscription_data.project_data.ol_arr_row_dec AS
SELECT
    s.customer_id,
    s.product,
    x.dec_dates,
    SUM(
        CASE WHEN x.dec_dates BETWEEN s.subscription_start_date AND s.subscription_end_date
             THEN s.row_arr
             ELSE 0
        END
    ) AS dec_arr
FROM subscription_data.project_data.ol_arr_row_level s
CROSS JOIN (
    SELECT * FROM (VALUES
        (DATE '2019-12-01'),
        (DATE '2020-12-01'),
        (DATE '2021-12-01'),
        (DATE '2022-12-01'),
        (DATE '2023-12-01'),
        (DATE '2024-12-01')
    ) AS dates(dec_dates)
) x
GROUP BY s.customer_id, s.product, x.dec_dates;

-- Spot check
SELECT * FROM subscription_data.project_data.ol_arr_row_dec
ORDER BY customer_id, product, dec_dates;


/*************************************************************************************************************
Q1a: OVERALL ARR SUMMARY (long form, Dec 1st snapshots, all products combined)

Architecture:
  CTE 1 – cust_rollup   : total Dec ARR per customer per period
  CTE 2 – cust_w_next   : LEAD brings next period into current row, partitioned by customer_id
  CTE 3 – arr_variations: applies change metric logic at customer level
  Final SELECT           : rolls up to company total, adds YoY and % columns
*************************************************************************************************************/

/* CTE-by-CTE walkthrough of the LEAD architecture:
   1. cust_rollup   — collapse row-level snapshot ARR to ONE beg_arr number per
                      customer per Dec-1 date (a customer can have multiple products/
                      multiple subscription rows contributing to the same date).
   2. cust_w_next   — the key trick. LEAD(beg_arr) OVER (PARTITION BY customer_id ORDER BY
                      dec_dates) grabs the SAME customer's ARR from the NEXT snapshot date
                      and puts it on the CURRENT row as nxt_arr. So each row now holds a
                      "before" (beg_arr) and "after" (nxt_arr) pair for one customer across
                      one year-over-year transition, without a self-join.
   3. arr_variations — classifies that before/after pair into exactly one bucket:
        - new_arr:         had $0, now has something          -> brand-new customer
        - expansion_arr:   had something, now has MORE        -> upsell/cross-sell
        - contraction_arr: had something, now has less but >0 -> partial churn
        - churn_arr:       had something, now has $0          -> full churn (negative number)
      Each row can only hit ONE of these CASE branches, which is exactly what makes the
      final SUM()s in the outer SELECT add up to a clean waterfall (beg + new + expansion
      + contraction + churn = ending, no double-counting).

   CAVEAT carried over from the practice dataset: the LAST snapshot (Dec-24) has no "next"
   period to LEAD into, so nxt_arr is NULL for every customer on that date, and ending_arr
   is explicitly set to NULL for Dec-24 in the final SELECT below. Don't read anything into
   a missing Dec-24 ending_arr — it's a structural artifact of being at the edge of the data,
   not a signal about the business. */

CREATE OR REPLACE VIEW subscription_data.project_data.ol_arr_summary AS
WITH cust_rollup AS (
    SELECT
        customer_id,
        dec_dates,
        SUM(dec_arr) AS beg_arr
    FROM subscription_data.project_data.ol_arr_row_dec
    GROUP BY customer_id, dec_dates
),
cust_w_next AS (
    SELECT *,
        LEAD(beg_arr) OVER (
            PARTITION BY customer_id
            ORDER BY dec_dates
        ) AS nxt_arr
    FROM cust_rollup
),
arr_variations AS (
    SELECT *,
        CASE WHEN beg_arr = 0 AND nxt_arr > 0
             THEN nxt_arr ELSE 0
        END AS new_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr > beg_arr
             THEN nxt_arr - beg_arr ELSE 0
        END AS expansion_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr > 0 AND nxt_arr < beg_arr
             THEN nxt_arr - beg_arr ELSE 0
        END AS contraction_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr = 0
             THEN nxt_arr - beg_arr ELSE 0
        END AS churn_arr
    FROM cust_w_next
)
SELECT
    dec_dates                                                                 AS year_dates,
    SUM(beg_arr)                                                              AS beginning_arr,
    SUM(new_arr)                                                              AS new_arr,
    SUM(expansion_arr)                                                        AS expansion_arr,
    SUM(contraction_arr)                                                      AS contraction_arr,
    SUM(churn_arr)                                                            AS churn_arr,
    CASE WHEN dec_dates = '2024-12-01' THEN NULL
         ELSE SUM(beg_arr + new_arr + expansion_arr + contraction_arr + churn_arr)
    END                                                                       AS ending_arr
FROM arr_variations
GROUP BY dec_dates
ORDER BY dec_dates;


-- Full output with YoY change and all % columns for Q1a submission
SELECT
    year_dates,
    beginning_arr,
    new_arr,
    expansion_arr,
    contraction_arr,
    churn_arr,
    ending_arr,

    -- YoY change in beginning ARR
    beginning_arr
        - LAG(beginning_arr) OVER (ORDER BY year_dates)                       AS y_o_y_change,

    -- YoY % change; NULL-safe divide-by-zero guard
    CASE WHEN LAG(beginning_arr) OVER (ORDER BY year_dates) IS NULL
              OR LAG(beginning_arr) OVER (ORDER BY year_dates) = 0
         THEN NULL
         ELSE ROUND(
                (beginning_arr - LAG(beginning_arr) OVER (ORDER BY year_dates))
                * 100.0
                / LAG(beginning_arr) OVER (ORDER BY year_dates), 2)
    END                                                                       AS y_o_y_change_pct,

    -- Change metrics as % of beginning ARR
    CASE WHEN beginning_arr = 0 THEN NULL
         ELSE ROUND(new_arr         * 100.0 / beginning_arr, 2) END           AS new_pct,
    CASE WHEN beginning_arr = 0 THEN NULL
         ELSE ROUND(expansion_arr   * 100.0 / beginning_arr, 2) END           AS expansion_pct,
    CASE WHEN beginning_arr = 0 THEN NULL
         ELSE ROUND(contraction_arr * 100.0 / beginning_arr, 2) END           AS contraction_pct,
    CASE WHEN beginning_arr = 0 THEN NULL
         ELSE ROUND(churn_arr       * 100.0 / beginning_arr, 2) END           AS churn_pct,

    -- Landed vs expanded split of total new revenue
    -- "Landed" = brand-new logos (new_arr), "expanded" = revenue growth from customers
    -- already in the door (expansion_arr). This is the metric behind the "shear a sheep
    -- many times, skin it only once" framing — landed_pct_of_new answer the question
    -- "how much of this period's revenue growth came from finding NEW sheep to skin
    -- vs. shearing the ones we already have?" Watching this ratio invert over time
    -- (see Part 2 write-up takeaways) is the headline signal in this whole dataset.
    CASE WHEN new_arr + expansion_arr = 0 THEN 0
         ELSE ROUND(new_arr       * 100.0 / (new_arr + expansion_arr), 2) END AS landed_pct_of_new,
    CASE WHEN new_arr + expansion_arr = 0 THEN 0
         ELSE ROUND(expansion_arr * 100.0 / (new_arr + expansion_arr), 2) END AS expanded_pct_of_new

FROM subscription_data.project_data.ol_arr_summary
ORDER BY year_dates;


/*************************************************************************************************************
Q1b: LINE CHART – Overall ARR Trend (beginning, new, expansion, contraction, churn ARR)

Run this SELECT in Snowsight, then configure the chart:
  1. Click "Chart" tab above results
  2. Chart type: Line
  3. X-Axis:  YEAR_DATES
  4. Add lines for: BEGINNING_ARR, NEW_ARR, EXPANSION_ARR, CONTRACTION_ARR, CHURN_ARR
  5. Each metric will auto-assign a different color
  6. Set chart title: "OptimaLife – Overall ARR Trend (Dec 1 Snapshots)"
*************************************************************************************************************/

SELECT
    year_dates,
    beginning_arr,
    new_arr,
    expansion_arr,
    contraction_arr,
    churn_arr
FROM subscription_data.project_data.ol_arr_summary
ORDER BY year_dates;


/*************************************************************************************************************
Q2a: ARR SUMMARY BY PRODUCT (long form, Dec 1st snapshots)

Same CTE architecture as Q1 but adds product to every partition and group by.
Customer-level aggregation happens first (cust_rollup groups by product + customer_id)
before rolling up to product level in the final SELECT.
*************************************************************************************************************/

CREATE OR REPLACE VIEW subscription_data.project_data.ol_arr_summary_product AS
WITH cust_rollup AS (
    SELECT
        product,
        customer_id,
        dec_dates,
        SUM(dec_arr) AS beg_arr
    FROM subscription_data.project_data.ol_arr_row_dec
    GROUP BY product, customer_id, dec_dates
),
cust_w_next AS (
    SELECT *,
        LEAD(beg_arr) OVER (
            PARTITION BY product, customer_id
            ORDER BY dec_dates
        ) AS nxt_arr
    FROM cust_rollup
),
arr_variations AS (
    SELECT *,
        CASE WHEN beg_arr = 0 AND nxt_arr > 0
             THEN nxt_arr ELSE 0
        END AS new_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr > beg_arr
             THEN nxt_arr - beg_arr ELSE 0
        END AS expansion_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr > 0 AND nxt_arr < beg_arr
             THEN nxt_arr - beg_arr ELSE 0
        END AS contraction_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr = 0
             THEN nxt_arr - beg_arr ELSE 0
        END AS churn_arr
    FROM cust_w_next
)
SELECT
    product,
    dec_dates                                                                 AS year_dates,
    SUM(beg_arr)                                                              AS beginning_arr,
    SUM(new_arr)                                                              AS new_arr,
    SUM(expansion_arr)                                                        AS expansion_arr,
    SUM(contraction_arr)                                                      AS contraction_arr,
    SUM(churn_arr)                                                            AS churn_arr,
    CASE WHEN dec_dates = '2024-12-01' THEN NULL
         ELSE SUM(beg_arr + new_arr + expansion_arr + contraction_arr + churn_arr)
    END                                                                       AS ending_arr
FROM arr_variations
GROUP BY product, dec_dates
ORDER BY product, dec_dates;


-- Full output with YoY and % columns for Q2a submission
SELECT
    product,
    year_dates,
    beginning_arr,
    new_arr,
    expansion_arr,
    contraction_arr,
    churn_arr,
    ending_arr,

    beginning_arr
        - LAG(beginning_arr) OVER (PARTITION BY product ORDER BY year_dates) AS y_o_y_change,

    CASE WHEN LAG(beginning_arr) OVER (PARTITION BY product ORDER BY year_dates) IS NULL
              OR LAG(beginning_arr) OVER (PARTITION BY product ORDER BY year_dates) = 0
         THEN NULL
         ELSE ROUND(
                (beginning_arr - LAG(beginning_arr) OVER (PARTITION BY product ORDER BY year_dates))
                * 100.0
                / LAG(beginning_arr) OVER (PARTITION BY product ORDER BY year_dates), 2)
    END                                                                       AS y_o_y_change_pct,

    CASE WHEN beginning_arr = 0 THEN NULL
         ELSE ROUND(new_arr         * 100.0 / beginning_arr, 2) END           AS new_pct,
    CASE WHEN beginning_arr = 0 THEN NULL
         ELSE ROUND(expansion_arr   * 100.0 / beginning_arr, 2) END           AS expansion_pct,
    CASE WHEN beginning_arr = 0 THEN NULL
         ELSE ROUND(contraction_arr * 100.0 / beginning_arr, 2) END           AS contraction_pct,
    CASE WHEN beginning_arr = 0 THEN NULL
         ELSE ROUND(churn_arr       * 100.0 / beginning_arr, 2) END           AS churn_pct,

    CASE WHEN new_arr + expansion_arr = 0 THEN 0
         ELSE ROUND(new_arr       * 100.0 / (new_arr + expansion_arr), 2) END AS landed_pct_of_new,
    CASE WHEN new_arr + expansion_arr = 0 THEN 0
         ELSE ROUND(expansion_arr * 100.0 / (new_arr + expansion_arr), 2) END AS expanded_pct_of_new

FROM subscription_data.project_data.ol_arr_summary_product
ORDER BY product, year_dates;


/*************************************************************************************************************
Q2b: 5 LINE CHARTS – ARR Metrics by Product
Each chart below is a separate query. Run each one in Snowsight independently.

Snowsight chart configuration for ALL FIVE charts:
  1. Click "Chart" tab above results
  2. Chart type: Line
  3. X-Axis: YEAR_DATES
  4. Series: check all product columns (Snowsight will auto-group if you use the
     column as the "Color" dimension — see note below)
  5. Set chart title as noted for each query

  NOTE ON SNOWSIGHT SERIES SETUP:
  Snowsight handles multi-series line charts best when data is in long form.
  The queries below keep long form (one row per product per date).
  In the Chart panel: set X-axis = YEAR_DATES, set "Series" grouping field = PRODUCT,
  and set Value = the metric column. Snowsight will draw one line per product.
*************************************************************************************************************/

-- CHART 1: Beginning ARR by Product
-- Title: "OptimaLife – Beginning ARR by Product (Dec 1 Snapshots)"
-- X-Axis: YEAR_DATES | Series: PRODUCT | Value: BEGINNING_ARR
SELECT product, year_dates, beginning_arr
FROM subscription_data.project_data.ol_arr_summary_product
ORDER BY product, year_dates;


-- CHART 2: New ARR by Product
-- Title: "OptimaLife – New ARR by Product (Dec 1 Snapshots)"
-- X-Axis: YEAR_DATES | Series: PRODUCT | Value: NEW_ARR
SELECT product, year_dates, new_arr
FROM subscription_data.project_data.ol_arr_summary_product
ORDER BY product, year_dates;


-- CHART 3: Expansion ARR by Product
-- Title: "OptimaLife – Expansion ARR by Product (Dec 1 Snapshots)"
-- X-Axis: YEAR_DATES | Series: PRODUCT | Value: EXPANSION_ARR
SELECT product, year_dates, expansion_arr
FROM subscription_data.project_data.ol_arr_summary_product
ORDER BY product, year_dates;


-- CHART 4: Contraction ARR by Product
-- Title: "OptimaLife – Contraction ARR by Product (Dec 1 Snapshots)"
-- X-Axis: YEAR_DATES | Series: PRODUCT | Value: CONTRACTION_ARR
SELECT product, year_dates, contraction_arr
FROM subscription_data.project_data.ol_arr_summary_product
ORDER BY product, year_dates;


-- CHART 5: Churn ARR by Product
-- Title: "OptimaLife – Churn ARR by Product (Dec 1 Snapshots)"
-- X-Axis: YEAR_DATES | Series: PRODUCT | Value: CHURN_ARR
SELECT product, year_dates, churn_arr
FROM subscription_data.project_data.ol_arr_summary_product
ORDER BY product, year_dates;


/*************************************************************************************************************
Q3: NET RETENTION RATE – Overall, Dec 1st snapshots

Architecture mirrors Retention_Rates.sql from the demo but uses:
  - customer_id (not customer_name)
  - dec_dates snapshot points
  - No product dimension (company-wide NRR)

Snowsight chart configuration:
  1. Run the SELECT below
  2. Click "Chart" tab
  3. Chart type: Line
  4. X-Axis: YEAR_DATES
  5. Value: NET_RETENTION_RATE
  6. Title: "OptimaLife – Net Retention Rate by Period (Dec 1 Snapshots)"
  7. Add a reference line at 100% if Snowsight allows (marks the breakeven threshold)
*************************************************************************************************************/

CREATE OR REPLACE VIEW subscription_data.project_data.ol_nrr AS
WITH cust_rollup AS (
    SELECT
        customer_id,
        dec_dates,
        SUM(dec_arr) AS beg_arr
    FROM subscription_data.project_data.ol_arr_row_dec
    GROUP BY customer_id, dec_dates
),
cust_w_next AS (
    SELECT *,
        LEAD(beg_arr) OVER (
            PARTITION BY customer_id
            ORDER BY dec_dates
        ) AS nxt_arr
    FROM cust_rollup
),
arr_variations AS (
    SELECT *,
        CASE WHEN beg_arr > 0 AND nxt_arr > beg_arr
             THEN nxt_arr - beg_arr ELSE 0
        END AS expansion_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr > 0 AND nxt_arr < beg_arr
             THEN nxt_arr - beg_arr ELSE 0
        END AS contraction_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr = 0
             THEN nxt_arr - beg_arr ELSE 0
        END AS churn_arr
    FROM cust_w_next
),
retention_calc AS (
    -- THE key structural difference between NRR and GRR, spelled out:
    -- net_retention_dollar INCLUDES expansion_arr — a customer paying MORE this year
    -- than last year can push net retention above 100%, and expansion revenue from your
    -- healthiest accounts can literally paper over churn happening elsewhere in the base.
    -- gross_retention_dollar EXCLUDES expansion_arr entirely — it only ever goes down
    -- (contraction_arr and churn_arr are both <= 0, new_arr isn't in either formula).
    -- GRR is capped at 100% by construction; NRR is not. That's why GRR is the metric
    -- that can't be inflated/hidden, and why it's treated as the "real" retention signal
    -- underneath the more optimistic-looking NRR number.
    SELECT *,
        CASE WHEN beg_arr > 0
             THEN beg_arr + expansion_arr + contraction_arr + churn_arr
             ELSE 0
        END AS net_retention_dollar,
        CASE WHEN beg_arr > 0
             THEN beg_arr + contraction_arr + churn_arr
             ELSE 0
        END AS gross_retention_dollar
    FROM arr_variations
)
SELECT
    dec_dates                                                                 AS year_dates,
    CASE WHEN SUM(beg_arr) = 0 THEN NULL
         ELSE ROUND(SUM(net_retention_dollar)   * 100.0 / SUM(beg_arr), 2)
    END                                                                       AS net_retention_rate,
    CASE WHEN SUM(beg_arr) = 0 THEN NULL
         ELSE ROUND(SUM(gross_retention_dollar) * 100.0 / SUM(beg_arr), 2)
    END                                                                       AS gross_retention_rate
FROM retention_calc
GROUP BY dec_dates
ORDER BY dec_dates;

-- Reminder for the write-up (Q5): this view's Dec-24 row is built off nxt_arr = NULL for
-- every customer (no Dec-25 snapshot exists to LEAD into), so treat Dec-24 NRR/GRR as a
-- LEAD-function artifact, not a real operational read on the business. Same caveat as
-- the practice dataset.

-- Q3 chart query
SELECT year_dates, net_retention_rate
FROM subscription_data.project_data.ol_nrr
ORDER BY year_dates;


/*************************************************************************************************************
Q4: GROSS RETENTION RATE BY PRODUCT – Dec 1st snapshots

Same retention logic as Q3 but adds product dimension.
Partition in LEAD must include both product and customer_id.

Snowsight chart configuration:
  1. Run the SELECT below
  2. Click "Chart" tab
  3. Chart type: Line
  4. X-Axis: YEAR_DATES
  5. Series grouping: PRODUCT (gives one line per product, auto-colored)
  6. Value: GROSS_RETENTION_RATE
  7. Title: "OptimaLife – Gross Retention Rate by Product (Dec 1 Snapshots)"
*************************************************************************************************************/

CREATE OR REPLACE VIEW subscription_data.project_data.ol_retention_product AS
WITH cust_rollup AS (
    SELECT
        product,
        customer_id,
        dec_dates,
        SUM(dec_arr) AS beg_arr
    FROM subscription_data.project_data.ol_arr_row_dec
    GROUP BY product, customer_id, dec_dates
),
cust_w_next AS (
    SELECT *,
        LEAD(beg_arr) OVER (
            PARTITION BY product, customer_id
            ORDER BY dec_dates
        ) AS nxt_arr
    FROM cust_rollup
),
arr_variations AS (
    SELECT *,
        CASE WHEN beg_arr > 0 AND nxt_arr > beg_arr
             THEN nxt_arr - beg_arr ELSE 0
        END AS expansion_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr > 0 AND nxt_arr < beg_arr
             THEN nxt_arr - beg_arr ELSE 0
        END AS contraction_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr = 0
             THEN nxt_arr - beg_arr ELSE 0
        END AS churn_arr
    FROM cust_w_next
),
retention_calc AS (
    SELECT *,
        CASE WHEN beg_arr > 0
             THEN beg_arr + expansion_arr + contraction_arr + churn_arr
             ELSE 0
        END AS net_retention_dollar,
        CASE WHEN beg_arr > 0
             THEN beg_arr + contraction_arr + churn_arr
             ELSE 0
        END AS gross_retention_dollar
    FROM arr_variations
)
SELECT
    product,
    dec_dates                                                                 AS year_dates,
    CASE WHEN SUM(beg_arr) = 0 THEN NULL
         ELSE ROUND(SUM(net_retention_dollar)   * 100.0 / SUM(beg_arr), 2)
    END                                                                       AS net_retention_rate,
    CASE WHEN SUM(beg_arr) = 0 THEN NULL
         ELSE ROUND(SUM(gross_retention_dollar) * 100.0 / SUM(beg_arr), 2)
    END                                                                       AS gross_retention_rate
FROM retention_calc
GROUP BY product, dec_dates
ORDER BY product, dec_dates;


-- Q4 chart query
SELECT product, year_dates, gross_retention_rate
FROM subscription_data.project_data.ol_retention_product
ORDER BY product, year_dates;


/*************************************************************************************************************
BONUS: Q5 DATA PULL – run these to feed your write-up analysis
These pull the key signals needed to comment on growth, acquisition, retention,
expansion and churn. Paste results into your write-up notes before drafting Q5.
*************************************************************************************************************/

-- Overall ARR waterfall with all metrics
SELECT * FROM subscription_data.project_data.ol_arr_summary ORDER BY year_dates;

-- Landed vs expanded split by year (how much new revenue came from new logos vs upsell)
SELECT year_dates, landed_pct_of_new, expanded_pct_of_new
FROM (
    SELECT
        year_dates,
        new_arr,
        expansion_arr,
        CASE WHEN new_arr + expansion_arr = 0 THEN 0
             ELSE ROUND(new_arr       * 100.0 / (new_arr + expansion_arr), 2) END AS landed_pct_of_new,
        CASE WHEN new_arr + expansion_arr = 0 THEN 0
             ELSE ROUND(expansion_arr * 100.0 / (new_arr + expansion_arr), 2) END AS expanded_pct_of_new
    FROM subscription_data.project_data.ol_arr_summary
)
ORDER BY year_dates;

-- Churn rate by year
SELECT year_dates,
       ROUND(churn_arr * 100.0 / NULLIF(beginning_arr, 0), 2) AS churn_pct
FROM subscription_data.project_data.ol_arr_summary
ORDER BY year_dates;

-- NRR and GRR together
SELECT year_dates, net_retention_rate, gross_retention_rate
FROM subscription_data.project_data.ol_nrr
ORDER BY year_dates;

-- Product-level beginning ARR trend (which products grew/declined)
SELECT product, year_dates, beginning_arr, ending_arr
FROM subscription_data.project_data.ol_arr_summary_product
ORDER BY product, year_dates;

-- Product-level GRR (which products retained best)
SELECT product, year_dates, gross_retention_rate, net_retention_rate
FROM subscription_data.project_data.ol_retention_product
ORDER BY year_dates, product;

/* ================================================================================================
   PART 3 — Customer Renewal Rates (Overall & by Product), Average CLTR by Income Level
   ================================================================================================ */
/* ================================================================
   GEN BUS 895 — Assignment 1, Part 3
   Schema: subscription_data.project_data
   Tables: ol_subscriptions, ol_customer_demog
   ================================================================ */


/* ----------------------------------------------------------------
   QUESTION 1: Customer renewal rate by year (2019-2024)

   Adapted from the code given in the assignment. Only real change:
   BETWEEN 2020 AND 2024 -> BETWEEN 2019 AND 2024, since the answer
   table in the assignment starts at 2019. Also wrapped the
   denominator in NULLIF so a year with zero endings doesn't throw
   a divide-by-zero instead of just returning NULL.

   WHAT THE WHERE CLAUSE IS ACTUALLY DOING (the "beginning universe" logic the
   assignment PDF references, adapted from the practice dataset video):
     subs_year = YEAR(subscription_end_date) — a subscription belongs to the year its
     TERM ENDS, because that's the moment a renew/don't-renew decision actually happens.
     subscription_start_date < DATE_TRUNC('year', subscription_end_date)  -- started
       before this calendar year began
     subscription_end_date  >= DATE_TRUNC('year', subscription_end_date)  -- true by
       construction (redundant given subs_year is derived from end_date), kept for
       symmetry/readability with the start_date condition and to make the "window" logic
       explicit rather than implicit.
     Net effect: only subscriptions that STARTED in a prior year and ENDED in the target
     year count toward that year's renewal universe. This deliberately excludes
     subscriptions that both started and ended within the same calendar year (e.g. a
     short monthly plan signed and lapsed within Q1) — those never had a prior-year
     "beginning" balance to renew FROM, so including them would understate/distort the
     renewal rate for reasons that have nothing to do with actual retention behavior.

   DENOMINATOR: COUNT(DISTINCT customer_id) — every customer whose subscription ended in
   that year (the "at risk of renewal" population that year).
   NUMERATOR: COUNT(DISTINCT ... CASE WHEN renewed = 1 ...) — the subset of that same
   population who did renew. This is a CUSTOMER COUNT rate (headcount), not a dollar-
   weighted rate — a whale customer and a $50/month customer count the same. That's a
   distinct metric from GRR/NRR in Part 2, which are dollar-weighted. Both are legitimate,
   they just answer different questions ("what fraction of customers stuck around" vs.
   "what fraction of revenue stuck around").
   ---------------------------------------------------------------- */

SELECT
    YEAR(subscription_end_date)                                            AS subs_year,
    COUNT(DISTINCT CASE WHEN renewed = 1 THEN customer_id ELSE NULL END)
        / NULLIF(COUNT(DISTINCT customer_id), 0)                          AS customer_renewal_rate
FROM
    subscription_data.project_data.ol_subscriptions
WHERE
    YEAR(subscription_end_date) BETWEEN 2019 AND 2024
    AND subscription_start_date < DATE_TRUNC('year', subscription_end_date::DATE)
    AND subscription_end_date   >= DATE_TRUNC('year', subscription_end_date::DATE)
GROUP BY
    subs_year
ORDER BY
    subs_year;


/* ----------------------------------------------------------------
   QUESTION 2: Customer renewal rate by year AND product

   Same universe logic as Q1, just add PRODUCT to the SELECT and
   GROUP BY. Column name confirmed from the Part 1 data dictionary
   (ol_subscriptions.product) — values are Daily Fitness, Healthy
   Meals, Mindful Living, Premium Health, Wellness Tracker.
   ---------------------------------------------------------------- */

SELECT
    YEAR(subscription_end_date)                                            AS subs_year,
    product,
    COUNT(DISTINCT CASE WHEN renewed = 1 THEN customer_id ELSE NULL END)
        / NULLIF(COUNT(DISTINCT customer_id), 0)                          AS renewal_rate
FROM
    subscription_data.project_data.ol_subscriptions
WHERE
    YEAR(subscription_end_date) BETWEEN 2019 AND 2024
    AND subscription_start_date < DATE_TRUNC('year', subscription_end_date::DATE)
    AND subscription_end_date   >= DATE_TRUNC('year', subscription_end_date::DATE)
GROUP BY
    subs_year, product
ORDER BY
    product, subs_year;

/* --- Building the Snowsight chart (no native chart syntax, so it's
   documented here instead, same convention as the earlier ARR views) ---

   1. Run the query above.
   2. Click "Chart" next to the Results grid.
   3. Chart type: Line.
   4. X-axis: SUBS_YEAR.
      - If Snowsight auto-picks it up as a numeric/aggregatable field,
        it'll try to bucket or average it. Force it to be treated as
        a dimension/category, not a measure.
   5. "Line" / series field: PRODUCT. This is what gives you one
      colored line per product and populates the "PRODUCT ▼" legend
      selector shown in the assignment's sample chart.
   6. Y-axis: RENEWAL_RATE.
      - Right-click the axis / field -> Format -> set to Percentage.
        The underlying value is a decimal (0.43), so without this
        step your axis will read 0.43 instead of 43%.
   7. Title: "Renewal Rate by Product (2019-2024)"
   8. X-axis label: "Year"    Y-axis label: "Renewal Rate"
   9. Legend: on by default once a Line field is set — confirm it's
      visible (top-right in the sample chart).
*/


/* ----------------------------------------------------------------
   QUESTION 3: Average CLTR by income level

   ARR snapshot as of Dec 1, 2023; gross retention measured over the
   12-month window to Dec 1, 2024. Same Margin-Retention CLTR formula
   used on the practice data (Gross Retention $ / (customer_count *
   (1 + discount_rate - Gross Retention Rate))), just re-pointed at
   ol_subscriptions and rolled up by income_level instead of location
   or account owner.

   NOTE: income_level's exact string values (casing/spacing - "very
   high" vs "Very High") aren't nailed down by the data dictionary.
   Run this first and eyeball it before trusting the final ORDER BY:

       SELECT DISTINCT income_level
       FROM subscription_data.project_data.ol_customer_demog;

   Also worth flagging in the write-up: the data is described as
   "updated to Dec 2024," so the Dec 1, 2024 snapshot sits right at
   the edge of the dataset. Any subscriptions that end exactly around
   that date are more likely a data-boundary artifact than a real
   signal — same caveat as the Dec 2024 LEAD-artifact issue from the
   practice dataset. Don't over-read it.

   CLTR FORMULA REMINDER (the thing that got caught and corrected once already —
   worth over-documenting so it doesn't slip again):
     CLTR = Gross Retention $ / (customer_count * (1 + discount_rate - Gross Retention Rate))
   CAC is NOT part of this formula at all in this query — this is pre-CAC customer lifetime
   REVENUE (CLTR), not lifetime VALUE net of acquisition cost. If/when a downstream step asks
   for true CLTV, CAC gets SUBTRACTED at the very end, once, from the final per-customer CLTR
   figure — it is never placed in the denominator. Dropping it into the denominator would
   make CAC compound against the retention-rate term instead of being a simple one-time
   deduction, which silently understates lifetime value for any segment with a non-trivial
   CAC. Flagging this here since it's the exact mistake that got made and fixed on the
   practice dataset — easy to reintroduce when re-pointing the same formula at a new table.
   ---------------------------------------------------------------- */

CREATE OR REPLACE VIEW subscription_data.project_data.ol_row_arr AS
SELECT
    *,
    CASE WHEN DATEDIFF(day, subscription_start_date, subscription_end_date) <> 0
         THEN subscription_amount * 365
                / DATEDIFF(day, subscription_start_date, subscription_end_date)
         ELSE 0
    END AS row_arr
FROM
    subscription_data.project_data.ol_subscriptions;

-- cust_snapshot: two hand-built point-in-time snapshots (Dec-1-2023 as "beginning," Dec-1-2024
-- as "12 months later") rather than the LEAD-based multi-period approach from Part 2 — this
-- question only needs ONE 12-month window, so a direct two-column snapshot is simpler and
-- avoids spinning up a 6-date LEAD chain for a single before/after comparison.
WITH cust_snapshot AS (
    SELECT
        customer_id,
        SUM(CASE WHEN subscription_start_date <= '2023-12-01'
                  AND subscription_end_date   >= '2023-12-01'
                 THEN row_arr ELSE 0 END) AS beg_arr,
        SUM(CASE WHEN subscription_start_date <= '2024-12-01'
                  AND subscription_end_date   >= '2024-12-01'
                 THEN row_arr ELSE 0 END) AS nxt_arr
    FROM
        subscription_data.project_data.ol_row_arr
    GROUP BY
        customer_id
),
-- arr_variation / gross_retention: same GRR logic as Part 2 (contraction + churn only,
-- expansion deliberately excluded — see the GRR-vs-NRR note earlier in this file), just
-- collapsed to a single period since there's only one beg->nxt comparison here.
arr_variation AS (
    SELECT
        customer_id,
        beg_arr,
        nxt_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr > 0 AND nxt_arr < beg_arr
             THEN nxt_arr - beg_arr ELSE 0 END AS contraction_arr,
        CASE WHEN beg_arr > 0 AND nxt_arr = 0
             THEN nxt_arr - beg_arr ELSE 0 END AS churn_arr
    FROM
        cust_snapshot
),
gross_retention AS (
    SELECT
        customer_id,
        beg_arr,
        CASE WHEN beg_arr > 0
             THEN beg_arr + contraction_arr + churn_arr
             ELSE 0 END AS gross_retention_dollars
    FROM
        arr_variation
),
-- by_income: brings in demographics via the join to ol_customer_demog, THEN rolls up
-- to income_level. customer_count deliberately only counts customers with beg_arr > 0 —
-- i.e. customers who actually had a subscription active at the Dec-2023 starting snapshot.
-- Including customers with $0 beg_arr in the denominator would understate CLTR for no
-- good reason (they weren't part of the "at risk of retention" population being measured).
by_income AS (
    SELECT
        d.income_level,
        SUM(g.beg_arr)                                                  AS total_beg_arr,
        SUM(g.gross_retention_dollars)                                  AS total_gross_retention,
        COUNT(DISTINCT CASE WHEN g.beg_arr > 0 THEN g.customer_id END)  AS customer_count
    FROM
        gross_retention g
    INNER JOIN
        subscription_data.project_data.ol_customer_demog d
        ON g.customer_id = d.customer_id
    GROUP BY
        d.income_level
)
SELECT
    income_level                                                        AS "Income Level",
    total_gross_retention
        / NULLIF(customer_count * (1 + 0.08
              - total_gross_retention / NULLIF(total_beg_arr, 0)), 0)   AS "Average CLTR for the 12-month beginning Dec 1, 2023"
FROM
    by_income
ORDER BY
    CASE income_level
        WHEN 'very high' THEN 1
        WHEN 'high'      THEN 2
        WHEN 'medium'    THEN 3
        WHEN 'low'       THEN 4
        ELSE 5
    END;
