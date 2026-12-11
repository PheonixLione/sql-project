"""Load a Digital Wallet Transactions CSV or its ZIP and export dashboard summaries."""

import argparse
from contextlib import closing
from datetime import date
from decimal import Decimal, InvalidOperation
import json
import os
from pathlib import Path
import re
from tempfile import NamedTemporaryFile
from uuid import NAMESPACE_URL, uuid5

import pandas as pd
import psycopg2
from psycopg2.extras import RealDictCursor, execute_values


PROJECT = Path(__file__).resolve().parent
TRANSACTION_COLUMNS = (
    "transaction_id", "user_id", "merchant_id", "transaction_date",
    "product_amount", "transaction_fee", "cashback", "payment_method",
    "device_type", "transaction_status",
)
SOURCE_COLUMNS = (*TRANSACTION_COLUMNS, "location", "merchant_name", "product_category")
MONEY_COLUMNS = ("product_amount", "transaction_fee", "cashback")
STATUSES = {"Successful", "Failed", "Pending"}
CHAPTERS = ("reliability", "growth", "merchants", "engagement")
CENT = Decimal("0.01")
MAX_AMOUNT = Decimal("999999999999.99")


def read_source(csv_path):
    source = pd.read_csv(csv_path, dtype="string", encoding="utf-8-sig", keep_default_na=False)
    raw_columns = list(source.columns)
    source.columns = [re.sub(r"[^a-z0-9]+", "_", name.strip().lower()).strip("_")
                      for name in raw_columns]
    print("CSV columns:", ", ".join(raw_columns))
    print("Normalized columns:", ", ".join(source.columns))
    if source.columns.duplicated().any():
        raise ValueError("Two CSV columns normalize to the same name.")

    missing = set(SOURCE_COLUMNS).difference(source.columns)
    if missing:
        raise ValueError(f"Missing required columns: {', '.join(sorted(missing))}")
    if source.empty:
        raise ValueError("The CSV contains no transactions.")

    frame = source.loc[:, list(SOURCE_COLUMNS)].apply(lambda column: column.str.strip())
    blanks = frame.columns[frame.eq("").any()]
    if len(blanks):
        raise ValueError(f"Blank values in required columns: {', '.join(blanks)}")
    if frame["transaction_id"].duplicated().any():
        raise ValueError("Transaction IDs must be unique.")

    frame["transaction_date"] = pd.to_datetime(frame["transaction_date"], format="mixed")
    if frame["transaction_date"].isna().any() or not pd.api.types.is_datetime64_any_dtype(
        frame["transaction_date"]
    ) or frame["transaction_date"].dt.tz is not None:
        raise ValueError("Transaction dates must be valid timestamps without a timezone.")

    frame["transaction_status"] = frame["transaction_status"].str.title()
    unknown = set(frame["transaction_status"]).difference(STATUSES)
    if unknown:
        raise ValueError(f"Unknown transaction statuses: {', '.join(sorted(unknown))}")

    for column in MONEY_COLUMNS:
        try:
            amounts = frame[column].map(Decimal)
        except InvalidOperation as error:
            raise ValueError(f"{column} contains a value that is not numeric.") from error
        if not amounts.map(
            lambda amount: amount.is_finite()
            and 0 <= amount <= MAX_AMOUNT
            and amount == amount.quantize(CENT)
        ).all():
            raise ValueError(f"{column} must contain nonnegative amounts with up to 2 decimal places.")
        frame[column] = amounts
    return frame


def split_tables(frame):
    user_location_conflicts = int(frame.groupby("user_id")["location"].nunique().gt(1).sum())
    merchant_columns = ["merchant_name", "product_category"]
    source_merchant_conflicts = int(
        frame[["merchant_id", *merchant_columns]].drop_duplicates()
        .groupby("merchant_id").size().gt(1).sum()
    )
    print(f"Users with multiple locations: {user_location_conflicts:,}")
    print(f"Source merchant IDs with multiple name/category pairs: {source_merchant_conflicts:,}")

    users = (
        frame.sort_values(["transaction_date", "transaction_id"])
        .drop_duplicates("user_id", keep="last")[["user_id", "location"]]
    )
    merchants = frame[merchant_columns].drop_duplicates().copy()
    merchants["merchant_id"] = [
        str(uuid5(NAMESPACE_URL, "wallet-portfolio/merchant/" + json.dumps(pair, ensure_ascii=False)))
        for pair in merchants.itertuples(index=False, name=None)
    ]
    transactions = frame.drop(columns="merchant_id").merge(
        merchants, how="left", on=merchant_columns, validate="many_to_one"
    )
    return (
        users,
        merchants[["merchant_id", *merchant_columns]],
        transactions[list(TRANSACTION_COLUMNS)],
    )


def read_queries():
    sql_file = (PROJECT / "03_analysis_queries.sql").read_text(encoding="utf-8")
    blocks = re.split(r"^-- name: ([a-z]+)\s*\n", sql_file, flags=re.MULTILINE)
    queries = {name: sql.strip() for name, sql in zip(blocks[1::2], blocks[2::2])}
    if tuple(queries) != CHAPTERS:
        raise ValueError("The analysis file must contain one named query per chapter, in story order.")
    return queries


def load_tables(cursor, users, merchants, transactions):
    cursor.execute((PROJECT / "01_schema.sql").read_text(encoding="utf-8"))
    cursor.execute("TRUNCATE transactions, merchants, users")
    execute_values(cursor, "INSERT INTO users (user_id, location) VALUES %s",
                   users.itertuples(index=False, name=None))
    execute_values(cursor, "INSERT INTO merchants (merchant_id, merchant_name, product_category) VALUES %s",
                   merchants.itertuples(index=False, name=None))
    execute_values(cursor, """
        INSERT INTO transactions (
            transaction_id, user_id, merchant_id, transaction_date, product_amount,
            transaction_fee, cashback, payment_method, device_type, transaction_status
        ) VALUES %s
    """, transactions.itertuples(index=False, name=None))


def build_dashboard(cursor, queries):
    cursor.execute("SELECT DISTINCT payment_method FROM transactions ORDER BY payment_method")
    methods = [row["payment_method"] for row in cursor.fetchall()]
    cursor.execute("""
        SELECT MIN(transaction_date)::date AS first_date, MAX(transaction_date)::date AS last_date
        FROM transactions
    """)
    coverage = cursor.fetchone()
    segments = []
    for method in [None, *methods]:
        cursor.execute("SELECT set_config('wallet.payment_method', %s, true)", (method or "",))
        segment = {"payment_method": method}
        for chapter, query in queries.items():
            cursor.execute(query)
            segment[chapter] = cursor.fetchall()
        segments.append(segment)
    # The CSV supplies amounts without a currency code. The symbol is for display.
    return {
        "coverage": coverage,
        "amount_symbol": "$",
        "queries": queries,
        "segments": segments,
    }


def json_value(value):
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, Decimal):
        return float(value)
    raise TypeError(f"Cannot export {type(value).__name__} to JSON.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path, help="Path to the Kaggle CSV or its single-CSV ZIP.")
    parser.add_argument("--database-url", default=os.getenv("DATABASE_URL", ""),
                        help="PostgreSQL DSN. Defaults to DATABASE_URL or libpq environment variables.")
    parser.add_argument("--output", type=Path, default=PROJECT / "dashboard_data.json",
                        help="Path to the generated dashboard JSON.")
    args = parser.parse_args()

    staged = None
    try:
        users, merchants, transactions = split_tables(read_source(args.csv))
        queries = read_queries()
        with closing(psycopg2.connect(args.database_url)) as connection:
            with connection, connection.cursor(cursor_factory=RealDictCursor) as cursor:
                load_tables(cursor, users, merchants, transactions)
                dashboard = build_dashboard(cursor, queries)
                with NamedTemporaryFile(mode="w", encoding="utf-8", dir=args.output.parent,
                                        suffix=".tmp", delete=False) as output:
                    staged = Path(output.name)
                    json.dump(dashboard, output, ensure_ascii=False, default=json_value,
                              separators=(",", ":"), allow_nan=False)
                    output.write("\n")
            staged.replace(args.output)
        print(f"Loaded {len(users):,} users, {len(merchants):,} merchants, "
              f"and {len(transactions):,} transactions.")
        print(f"Exported {args.output.resolve()}")
    except (OSError, ValueError, psycopg2.Error) as error:
        parser.exit(1, f"Load failed: {error}\n")
    finally:
        if staged is not None:
            staged.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
