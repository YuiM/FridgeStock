CREATE TABLE IF NOT EXISTS items (
    id          TEXT PRIMARY KEY NOT NULL,
    name        TEXT NOT NULL,
    category    TEXT NOT NULL DEFAULT 'other',
    quantity    REAL NOT NULL DEFAULT 1,
    unit        TEXT NOT NULL DEFAULT '個',
    location    TEXT NOT NULL DEFAULT 'fridge'
                CHECK (location IN ('fridge', 'freezer', 'vegetable', 'pantry')),
    expiry_date TEXT,
    note        TEXT,
    created_at  TEXT NOT NULL,
    updated_at  TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_items_expiry ON items (expiry_date);
CREATE INDEX IF NOT EXISTS idx_items_location ON items (location);
