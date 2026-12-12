-- よく買う物（F-013）：家族で共有する「前回追加した内容と回数」。
-- テーブルを足すだけで、既存の在庫・家族のデータは変えない。
CREATE TABLE IF NOT EXISTS quick_adds (
    household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
    -- 名前の前後の空白を除いて小文字にしたもの（同じ物をまとめる鍵）
    name_key     TEXT NOT NULL,
    name         TEXT NOT NULL,
    category     TEXT NOT NULL DEFAULT 'other',
    quantity     REAL NOT NULL DEFAULT 1,
    unit         TEXT NOT NULL DEFAULT '',
    location     TEXT NOT NULL DEFAULT 'fridge'
                 CHECK (location IN ('fridge', 'freezer', 'vegetable', 'pantry')),
    -- 追加した日から期限までの日数（期限なしは NULL）
    expiry_days  INTEGER,
    count        INTEGER NOT NULL DEFAULT 1,
    last_used    TEXT NOT NULL,
    PRIMARY KEY (household_id, name_key)
);
CREATE INDEX IF NOT EXISTS idx_quick_adds_last_used ON quick_adds (household_id, last_used);
