-- 捨てた物（F-004）：「使い切った」と分けて、食品ロスを数えられるようにする。
-- テーブルを足すだけで、既存の在庫・家族のデータは変えない。家族を消すと一緒に消える。
CREATE TABLE IF NOT EXISTS discards (
    id           TEXT PRIMARY KEY NOT NULL,
    household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
    name         TEXT NOT NULL,
    category     TEXT NOT NULL DEFAULT 'other',
    quantity     REAL NOT NULL,
    unit         TEXT NOT NULL DEFAULT '',
    -- 捨てた物の期限（期限切れで捨てたのか、期限前に傷んだのかを後で見分けるため）
    expiry_date  TEXT,
    discarded_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_discards_household ON discards (household_id, discarded_at);
