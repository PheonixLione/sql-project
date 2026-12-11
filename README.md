# Digital Wallet & Merchant Payment Flow SQL Analysis

[View the live dashboard](https://pheonixlione.github.io/sql-project/)

I wanted to see where wallet payments fail and what drives payment volume. I cleaned 5,000 payment attempts with Python, loaded them into PostgreSQL, and used four SQL queries to build a dashboard you can filter by payment method. [Source data on Kaggle](https://www.kaggle.com/datasets/harunrai/digital-wallet-transactions)

## Database schema

| Table | Primary key | What it stores |
| --- | --- | --- |
| `users` | `user_id` | One row per user, with their last observed location |
| `merchants` | `merchant_id` | One row per merchant name and product category |
| `transactions` | `transaction_id` | One row per payment attempt, with the amount, fee, cashback, date, method, device, and status |

Each transaction links to a user by `user_id` and a merchant by `merchant_id`.

## What I found

- Failed and pending payments totaled **$1.23M** out of $24.79M attempted. Web had the highest failure rate at **4.18%**.
- July 2024 had the highest successful volume at **$2.14M**. The first and last months in the dataset were partial.
- Streaming Service and Water Bill led successful payment volume at **$1.39M** and **$1.35M**, respectively.
- Repeat buyers were **23% of users** and accounted for **39.3% of attempted volume**. They averaged **$10,781 per user**, compared with **$4,969** for one-time buyers.
