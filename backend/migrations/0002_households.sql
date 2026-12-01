-- 家族（世帯）ごとに在庫を分ける
CREATE TABLE IF NOT EXISTS households (
    id          TEXT PRIMARY KEY NOT NULL,
    name        TEXT NOT NULL,
    -- ハイフンなし・大文字で保存（表示時に XXXX-XXXX に整形）
    invite_code TEXT NOT NULL UNIQUE,
    created_at  TEXT NOT NULL
);

-- 端末ごとの合言葉。平文は保存せず SHA-256 のハッシュだけ持つ
CREATE TABLE IF NOT EXISTS device_tokens (
    token_hash   TEXT PRIMARY KEY NOT NULL,
    household_id TEXT NOT NULL REFERENCES households(id) ON DELETE CASCADE,
    created_at   TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_device_tokens_household ON device_tokens (household_id);

ALTER TABLE items ADD COLUMN household_id TEXT REFERENCES households(id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS idx_items_household ON items (household_id);

-- 既存の在庫があれば「既存の在庫」家族にまとめる（招待コードは起動ログに出る）
INSERT INTO households (id, name, invite_code, created_at)
SELECT 'legacy', '既存の在庫', upper(hex(randomblob(4))), strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
WHERE EXISTS (SELECT 1 FROM items);

UPDATE items SET household_id = 'legacy' WHERE household_id IS NULL;
