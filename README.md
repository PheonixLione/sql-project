# Digital Wallet & Merchant Payment Flow SQL Analysis

Explore losses from failed and pending payments, monthly successful volume, the categories and brands that lead, and the share of payment value from repeat buyers. The report covers 5,000 attempts from August 19, 2023 through August 18, 2024. [Digital Wallet Transactions on Kaggle](https://www.kaggle.com/datasets/harunrai/digital-wallet-transactions)

## Findings

1. **Where is the platform losing money to failed/pending payments?** Credit Card (5.95%) and Wallet Balance (5.94%) had the highest combined failed-or-pending rates, compared with Debit Card at 3.33%. Web led in failure rate at 4.18%, compared with Android at 2.40%. Failed and pending payments totaled $1.23M out of $24.79M attempted.
2. **How is monthly successful payment volume trending?** Full months ranged from $1.79M to $2.14M, with July 2024 at the peak and up 14.21% from June. August 2023 ($790K) and August 2024 ($1.23M) cover partial months. The growth calculation compares consecutive complete months.
3. **Which categories and top 3 merchants drive the most revenue?** Streaming Service ($1.39M) and Water Bill ($1.35M) led successful payment volume, and Gift Card had the lowest category total ($965K). Netflix, Hotstar, and Amazon Prime led Streaming Service. The chart shows the three largest brands within each category alongside the remaining category volume.
4. **How valuable are repeat customers compared to one-time buyers?** The 3,029 one-time buyers (77.0%) averaged $4,969 in attempted spend per user. The 903 repeat buyers (23.0%) generated 39.3% ($9.74M) of gross attempted volume and averaged $10,781 per user, or 2.17× the one-time average.

All amounts sum the CSV’s product amount and use a $ prefix for display. Gross attempted volume includes successful, failed, and pending payments. Monthly and merchant results use successful payment value as a proxy for revenue. Failed volume was unrealized at the time of the dataset, and pending outcomes were still open.

## Data model

| Table | Grain | Keys |
| --- | --- | --- |
| `users` | One row per wallet user | `user_id` is the primary key |
| `merchants` | One row per merchant name and category | `merchant_id` is the primary key and the name–category pair is unique |
| `transactions` | One row per payment attempt | `transaction_id` is the primary key. `user_id` and `merchant_id` reference their respective tables. |

One user can have many transactions, and one merchant-category pair can have many transactions. The 5,000 attempts connect 3,932 users to 100 merchant-category pairs. Among the raw IDs, 962 of 987 merchant IDs map to multiple name-category pairs, so the ETL uses a stable generated ID for each pair. For the 439 users observed in multiple locations, the loader keeps the latest observed location. The reliability analysis uses the payment method and device recorded on each attempt.

## Run locally

The HTML and generated JSON can be viewed without a database. Run the following from the project folder, then open [the local dashboard](http://localhost:8000). Tailwind CSS and Chart.js load from CDNs.

```powershell
python -m http.server 8000 --bind 127.0.0.1
```

To rebuild the data, use Python 3.10+ and PostgreSQL. Run these PowerShell commands in a terminal with the PostgreSQL tools on PATH. The loader applies `01_schema.sql` and replaces the three tables as one transaction, so use a dedicated `wallet_analysis` database.

```powershell
python -m pip install "pandas>=2.2,<4" "psycopg2-binary>=2.9.11,<3"
createdb -h localhost -U postgres --password wallet_analysis

$env:PGHOST = 'localhost'
$env:PGPORT = '5432'
$env:PGDATABASE = 'wallet_analysis'
$env:PGUSER = 'postgres'
$walletCredentials = Get-Credential -UserName $env:PGUSER -Message 'PostgreSQL password'
$env:PGPASSWORD = $walletCredentials.GetNetworkCredential().Password
python 02_etl_load.py "$env:USERPROFILE\Downloads\archive.zip"
psql -X -v ON_ERROR_STOP=1 -f 03_analysis_queries.sql
Remove-Item Env:PGPASSWORD
```

Pass either the downloaded ZIP or extracted CSV to `02_etl_load.py`. It prints the source and normalized headers, loads the three tables, and writes `dashboard_data.json` with aggregate results for All and each observed payment method, including Bank Transfer. The dashboard uses these summaries and displays the executed SQL beside each chart. To reproduce a filtered view manually, open `psql` and run the entire block from **View SQL Query**.

## SQL in an interview

| Chapter | How the SQL works |
| --- | --- |
| Payment reliability | `CASE WHEN` and filtered counts split outcomes and amounts. `GROUP BY GROUPING SETS` returns the overall, payment-method, and device breakdowns. |
| Monthly growth | Common table expressions (`CTEs`) build a gap-free calendar, add monthly successful totals, and use `LAG()` to retrieve the previous month for the growth calculation. |
| Merchants | A `JOIN` brings in merchant names and categories. The `CTE` groups by name and category across IDs, and `RANK()` restarts inside each category. A windowed sum calculates the full category total before the ranking is limited to three brands. |
| Buyer value | A `CTE` uses `GROUP BY user_id` and `HAVING COUNT(*) >= 2` to find repeat buyers in the selected payment method. A `LEFT JOIN` keeps one-time buyers in the comparison. Average attempted spend is each group’s gross volume divided by its user count. |

## Dataset license

The bundled CSV is [Digital Wallet Transactions by Harun Rai](https://www.kaggle.com/datasets/harunrai/digital-wallet-transactions). Kaggle lists the dataset under the MIT License.

```text
MIT License

Copyright (c) 2024 Harun Rai

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
