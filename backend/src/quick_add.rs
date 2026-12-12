//! よく買う物（F-013）。家族の誰かが追加した食材の「前回の内容と回数」を家族で共有する。
//! 端末ごとの履歴（アプリの shared_preferences）は `import` で一度だけ家族の履歴に合流させる。

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sqlx::SqlitePool;

use crate::error::{AppError, AppResult};
use crate::models::Location;

/// 家族ごとに覚えておく最大件数（古く使っていない物から忘れる）
pub const MAX_PER_HOUSEHOLD: i64 = 100;
/// 一度に合流させられる件数
pub const MAX_IMPORT: usize = 200;

const SELECT: &str =
    "SELECT name, category, quantity, unit, location, expiry_days, count, last_used FROM quick_adds";

#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq)]
pub struct QuickAdd {
    pub name: String,
    pub category: String,
    pub quantity: f64,
    pub unit: String,
    pub location: Location,
    pub expiry_days: Option<i64>,
    pub count: i64,
    pub last_used: DateTime<Utc>,
}

/// 追加した内容（回数と日時はサーバーが決める）
#[derive(Debug, Deserialize)]
pub struct RecordQuickAdd {
    pub name: String,
    #[serde(default = "default_category")]
    pub category: String,
    #[serde(default = "default_quantity")]
    pub quantity: f64,
    #[serde(default)]
    pub unit: String,
    #[serde(default)]
    pub location: Location,
    pub expiry_days: Option<i64>,
}

#[derive(Debug, Deserialize)]
pub struct ImportQuickAdds {
    pub items: Vec<QuickAdd>,
}

#[derive(Debug, Deserialize)]
pub struct ForgetQuery {
    pub name: String,
}

fn default_category() -> String {
    "other".into()
}
fn default_quantity() -> f64 {
    1.0
}

/// 同じ物をまとめる鍵（アプリの `QuickAddStore.keyOf` と同じ）
pub fn key_of(name: &str) -> String {
    name.trim().to_lowercase()
}

fn check_text(value: &str, label: &str, max: usize) -> AppResult<String> {
    let v = value.trim();
    if v.chars().count() > max {
        return Err(AppError::BadRequest(format!("{label}は{max}文字以内にしてください")));
    }
    Ok(v.to_string())
}

/// 値を確かめて整える。おかしな値は 400
fn normalize(mut t: QuickAdd) -> AppResult<QuickAdd> {
    let name = t.name.trim();
    if name.is_empty() {
        return Err(AppError::BadRequest("名前を入力してください".into()));
    }
    t.name = check_text(name, "名前", 100)?;
    t.category = check_text(&t.category, "カテゴリ", 50)?;
    t.unit = check_text(&t.unit, "単位", 20)?;
    if !t.quantity.is_finite() || t.quantity <= 0.0 || t.quantity > 100_000.0 {
        return Err(AppError::BadRequest("数量は0より大きい数値にしてください".into()));
    }
    // 期限切れ（マイナス）は次回の目安にならないので覚えない。10年より先も目安にしない
    t.expiry_days = t.expiry_days.filter(|d| (0..=3650).contains(d));
    t.count = t.count.clamp(1, 1_000_000);
    Ok(t)
}

pub async fn list(pool: &SqlitePool, hh: &str) -> AppResult<Vec<QuickAdd>> {
    Ok(sqlx::query_as::<_, QuickAdd>(&format!(
        "{SELECT} WHERE household_id = ? ORDER BY count DESC, last_used DESC LIMIT ?"
    ))
    .bind(hh)
    .bind(MAX_PER_HOUSEHOLD)
    .fetch_all(pool)
    .await?)
}

async fn get(pool: &SqlitePool, hh: &str, key: &str) -> AppResult<Option<QuickAdd>> {
    Ok(sqlx::query_as::<_, QuickAdd>(&format!("{SELECT} WHERE household_id = ? AND name_key = ?"))
        .bind(hh)
        .bind(key)
        .fetch_optional(pool)
        .await?)
}

async fn upsert(pool: &SqlitePool, hh: &str, t: &QuickAdd) -> AppResult<()> {
    sqlx::query(
        "INSERT INTO quick_adds (household_id, name_key, name, category, quantity, unit, location, expiry_days, count, last_used)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT (household_id, name_key) DO UPDATE SET
           name = excluded.name, category = excluded.category, quantity = excluded.quantity,
           unit = excluded.unit, location = excluded.location, expiry_days = excluded.expiry_days,
           count = excluded.count, last_used = excluded.last_used",
    )
    .bind(hh)
    .bind(key_of(&t.name))
    .bind(&t.name)
    .bind(&t.category)
    .bind(t.quantity)
    .bind(&t.unit)
    .bind(t.location)
    .bind(t.expiry_days)
    .bind(t.count)
    .bind(t.last_used)
    .execute(pool)
    .await?;
    Ok(())
}

/// 多すぎる分を、最後に使ったのが古い物から忘れる
async fn trim(pool: &SqlitePool, hh: &str) -> AppResult<()> {
    sqlx::query(
        "DELETE FROM quick_adds WHERE household_id = ?1 AND name_key IN (
           SELECT name_key FROM quick_adds WHERE household_id = ?1
           ORDER BY last_used DESC LIMIT -1 OFFSET ?2)",
    )
    .bind(hh)
    .bind(MAX_PER_HOUSEHOLD)
    .execute(pool)
    .await?;
    Ok(())
}

/// 追加したことを覚える（回数を1増やし、内容は今回のものにする）
pub async fn record(pool: &SqlitePool, hh: &str, input: RecordQuickAdd) -> AppResult<QuickAdd> {
    let t = normalize(QuickAdd {
        name: input.name,
        category: input.category,
        quantity: input.quantity,
        unit: input.unit,
        location: input.location,
        expiry_days: input.expiry_days,
        count: 1,
        last_used: Utc::now(),
    })?;
    // 同時に2人が追加しても回数を取りこぼさないよう、1つの文で足す
    let saved = sqlx::query_as::<_, QuickAdd>(
        "INSERT INTO quick_adds (household_id, name_key, name, category, quantity, unit, location, expiry_days, count, last_used)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1, ?)
         ON CONFLICT (household_id, name_key) DO UPDATE SET
           name = excluded.name, category = excluded.category, quantity = excluded.quantity,
           unit = excluded.unit, location = excluded.location, expiry_days = excluded.expiry_days,
           count = MIN(quick_adds.count + 1, 1000000), last_used = excluded.last_used
         RETURNING name, category, quantity, unit, location, expiry_days, count, last_used",
    )
    .bind(hh)
    .bind(key_of(&t.name))
    .bind(&t.name)
    .bind(&t.category)
    .bind(t.quantity)
    .bind(&t.unit)
    .bind(t.location)
    .bind(t.expiry_days)
    .bind(t.last_used)
    .fetch_one(pool)
    .await?;
    trim(pool, hh).await?;
    Ok(saved)
}

/// 内容をそのまま置く（「取り消す」で前の状態に戻す、「候補から外す」の取り消し）
pub async fn restore(pool: &SqlitePool, hh: &str, t: QuickAdd) -> AppResult<QuickAdd> {
    let t = normalize(t)?;
    upsert(pool, hh, &t).await?;
    trim(pool, hh).await?;
    Ok(t)
}

/// 候補から外す（ないときも成功）
pub async fn forget(pool: &SqlitePool, hh: &str, name: &str) -> AppResult<()> {
    sqlx::query("DELETE FROM quick_adds WHERE household_id = ? AND name_key = ?")
        .bind(hh)
        .bind(key_of(name))
        .execute(pool)
        .await?;
    Ok(())
}

/// 端末の履歴を家族の履歴に合流させる。同じ物は回数を足し、内容は最後に使ったほうにする
pub async fn import(pool: &SqlitePool, hh: &str, input: ImportQuickAdds) -> AppResult<Vec<QuickAdd>> {
    if input.items.len() > MAX_IMPORT {
        return Err(AppError::BadRequest(format!("一度に送れるのは{MAX_IMPORT}件までです")));
    }
    let now = Utc::now();
    for item in input.items {
        // おかしな1件があっても、ほかの履歴は合流させる（候補が1つ出ないだけ）
        let Ok(mut t) = normalize(item) else { continue };
        // 未来の日時は「いま」として扱う（並び順を不当に上げない）
        t.last_used = t.last_used.min(now);
        if let Some(existing) = get(pool, hh, &key_of(&t.name)).await? {
            let count = existing.count.saturating_add(t.count);
            if existing.last_used > t.last_used {
                t = existing;
            }
            t.count = count.min(1_000_000);
        }
        upsert(pool, hh, &t).await?;
    }
    trim(pool, hh).await?;
    list(pool, hh).await
}
