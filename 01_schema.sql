-- One row per source wallet user. Location is their last observed location.
CREATE TABLE IF NOT EXISTS users (
    user_id TEXT PRIMARY KEY,
    location TEXT NOT NULL
);

-- One row per merchant name and product category.
CREATE TABLE IF NOT EXISTS merchants (
    merchant_id TEXT PRIMARY KEY,
    merchant_name TEXT NOT NULL,
    product_category TEXT NOT NULL,
    UNIQUE (merchant_name, product_category)
);

-- One row per payment attempt, regardless of the outcome.
CREATE TABLE IF NOT EXISTS transactions (
    transaction_id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users (user_id),
    merchant_id TEXT NOT NULL REFERENCES merchants (merchant_id),
    transaction_date TIMESTAMP WITHOUT TIME ZONE NOT NULL,
    product_amount NUMERIC(14, 2) NOT NULL CHECK (product_amount >= 0),
    transaction_fee NUMERIC(14, 2) NOT NULL CHECK (transaction_fee >= 0),
    cashback NUMERIC(14, 2) NOT NULL CHECK (cashback >= 0),
    payment_method TEXT NOT NULL,
    device_type TEXT NOT NULL,
    transaction_status TEXT NOT NULL
        CHECK (transaction_status IN ('Successful', 'Failed', 'Pending'))
);
