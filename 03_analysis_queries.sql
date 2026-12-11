-- name: reliability
-- Chapter 1. Separate failed and pending attempts and value both at product amount.
-- Leave wallet.payment_method unset for all methods or set it to a CSV label.
-- Grouping sets give the overall total, the method breakdown, and the device breakdown.
WITH attempts AS (
    SELECT payment_method, device_type, transaction_status, product_amount
    FROM transactions
    WHERE payment_method = COALESCE(
        NULLIF(current_setting('wallet.payment_method', true), ''), payment_method
    )
)
SELECT
    CASE
        WHEN GROUPING(payment_method) = 0 THEN 'method'
        WHEN GROUPING(device_type) = 0 THEN 'device'
        ELSE 'overall'
    END AS breakdown,
    COALESCE(payment_method, device_type, 'All') AS segment,
    COUNT(*) AS attempts,
    COUNT(*) FILTER (WHERE transaction_status = 'Successful') AS successful_attempts,
    COUNT(*) FILTER (WHERE transaction_status = 'Failed') AS failed_attempts,
    COUNT(*) FILTER (WHERE transaction_status = 'Pending') AS pending_attempts,
    ROUND(100.0 * COUNT(*) FILTER (WHERE transaction_status = 'Successful')
          / NULLIF(COUNT(*), 0), 2) AS success_rate,
    ROUND(100.0 * COUNT(*) FILTER (WHERE transaction_status = 'Failed')
          / NULLIF(COUNT(*), 0), 2) AS failure_rate,
    ROUND(100.0 * COUNT(*) FILTER (WHERE transaction_status = 'Pending')
          / NULLIF(COUNT(*), 0), 2) AS pending_rate,
    ROUND(100.0 * COUNT(*) FILTER (WHERE transaction_status IN ('Failed', 'Pending'))
          / NULLIF(COUNT(*), 0), 2) AS non_success_rate,
    COALESCE(SUM(product_amount), 0) AS gross_volume,
    COALESCE(SUM(CASE WHEN transaction_status = 'Successful' THEN product_amount ELSE 0 END), 0)
        AS successful_volume,
    COALESCE(SUM(CASE WHEN transaction_status = 'Failed' THEN product_amount ELSE 0 END), 0)
        AS failed_volume,
    COALESCE(SUM(CASE WHEN transaction_status = 'Pending' THEN product_amount ELSE 0 END), 0)
        AS pending_volume,
    COALESCE(SUM(CASE WHEN transaction_status IN ('Failed', 'Pending')
                      THEN product_amount ELSE 0 END), 0) AS lost_volume
FROM attempts
GROUP BY GROUPING SETS ((), (payment_method), (device_type))
ORDER BY CASE WHEN GROUPING(payment_method) = 0 THEN 1
              WHEN GROUPING(device_type) = 0 THEN 2 ELSE 0 END,
         non_success_rate DESC NULLS LAST, segment;

-- name: growth
-- Chapter 2. Compare successful payment value with the previous calendar month.
-- The calendar includes zero-activity months. Growth uses complete month pairs.
WITH coverage AS (
    SELECT MIN(transaction_date)::date AS first_date, MAX(transaction_date)::date AS last_date
    FROM transactions
),
calendar AS (
    SELECT
        month_start::date AS month,
        month_start::date < first_date
            OR (month_start + INTERVAL '1 month - 1 day')::date > last_date AS is_partial
    FROM coverage
    CROSS JOIN LATERAL generate_series(
        date_trunc('month', first_date::timestamp),
        date_trunc('month', last_date::timestamp),
        INTERVAL '1 month'
    ) AS months(month_start)
),
monthly_success AS (
    SELECT
        date_trunc('month', transaction_date)::date AS month,
        COUNT(*) AS successful_attempts,
        SUM(product_amount) AS successful_volume
    FROM transactions
    WHERE transaction_status = 'Successful'
      AND payment_method = COALESCE(
          NULLIF(current_setting('wallet.payment_method', true), ''), payment_method
      )
    GROUP BY date_trunc('month', transaction_date)::date
),
monthly AS (
    SELECT
        c.month, c.is_partial,
        COALESCE(s.successful_attempts, 0) AS successful_attempts,
        COALESCE(s.successful_volume, 0) AS successful_volume
    FROM calendar AS c
    LEFT JOIN monthly_success AS s USING (month)
),
with_previous AS (
    SELECT monthly.*,
           LAG(successful_volume) OVER (ORDER BY month) AS previous_volume,
           LAG(is_partial) OVER (ORDER BY month) AS previous_is_partial
    FROM monthly
)
SELECT month, is_partial, successful_attempts, successful_volume,
       CASE WHEN NOT is_partial AND NOT previous_is_partial
            THEN ROUND(100.0 * (successful_volume - previous_volume)
                       / NULLIF(previous_volume, 0), 2)
       END AS mom_growth_pct
FROM with_previous
ORDER BY month;

-- name: merchants
-- Chapter 3. Sum successful payments for each brand across every matching merchant ID.
-- Rank brands within categories and calculate full category totals before limiting the ranks.
WITH merchant_revenue AS (
    SELECT m.product_category, m.merchant_name, SUM(t.product_amount) AS total_revenue
    FROM transactions AS t
    JOIN merchants AS m ON m.merchant_id = t.merchant_id
    WHERE t.transaction_status = 'Successful'
      AND t.payment_method = COALESCE(
          NULLIF(current_setting('wallet.payment_method', true), ''), t.payment_method
      )
    GROUP BY m.product_category, m.merchant_name
),
ranked AS (
    SELECT merchant_revenue.*,
           SUM(total_revenue) OVER (PARTITION BY product_category) AS category_revenue,
           -- Break equal amounts by name so the chart displays at most three brands.
           RANK() OVER (
               PARTITION BY product_category
               ORDER BY total_revenue DESC, merchant_name
           ) AS merchant_rank
    FROM merchant_revenue
)
SELECT product_category, category_revenue, merchant_name, total_revenue, merchant_rank
FROM ranked
WHERE merchant_rank <= 3
ORDER BY category_revenue DESC, product_category, merchant_rank;

-- name: engagement
-- Chapter 4. Define buyers by their number of attempts within the selected method.
-- Use all statuses for gross volume, then average each user's total attempted spend.
WITH attempts AS (
    SELECT user_id, product_amount
    FROM transactions
    WHERE payment_method = COALESCE(
        NULLIF(current_setting('wallet.payment_method', true), ''), payment_method
    )
),
repeat_buyers AS (
    SELECT user_id
    FROM attempts
    GROUP BY user_id
    HAVING COUNT(*) >= 2
),
user_totals AS (
    SELECT
        a.user_id,
        CASE WHEN r.user_id IS NULL THEN 'One-Time Buyers' ELSE 'Repeat Buyers' END AS cohort,
        SUM(a.product_amount) AS gross_volume
    FROM attempts AS a
    LEFT JOIN repeat_buyers AS r ON r.user_id = a.user_id
    GROUP BY a.user_id, r.user_id
),
cohort_totals AS (
    SELECT cohort, COUNT(*) AS users, SUM(gross_volume) AS gross_volume,
           ROUND(AVG(gross_volume), 2) AS avg_spend_per_user
    FROM user_totals
    GROUP BY cohort
)
SELECT cohort, users, gross_volume, avg_spend_per_user,
       ROUND(100.0 * users / NULLIF(SUM(users) OVER (), 0), 1) AS user_share_pct,
       ROUND(100.0 * gross_volume / NULLIF(SUM(gross_volume) OVER (), 0), 1) AS volume_share_pct
FROM cohort_totals
ORDER BY CASE WHEN cohort = 'One-Time Buyers' THEN 1 ELSE 2 END;
