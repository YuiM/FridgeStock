//! 捨てた物（F-004）。「使った」と分けて記録し、家族で「この30日で何を捨てたか」を数える。
//! 在庫から減らす（0 になったら消す）のと、記録を残すのを 1 つのトランザクションで行う。

use chrono::{DateTime, Duration, NaiveDate, Utc};
use serde::{Deserialize, Serialize};
use sqlx::SqlitePool;
use uuid::Uuid;

use crate::db;
use crate::error::{AppError, AppResult};
use crate::models::Item;

/// 集計で名前ごとに返す件数（既定）
pub const TOP_NAMES: i64 = 5;
/// 集計で名前ごとに返す件数の上限（買い物リストが全部の名前を読むとき用）
pub const MAX_TOP_NAMES: i64 = 100;

#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq)]
pub struct Discard {
    pub id: String,
    pub name: String,
    pub category: String,
    pub quantity: f64,
    pub unit: String,
    pub expiry_date: Option<NaiveDate>,
    pub discarded_at: DateTime<Utc>,
}

/// 捨てる量。省略すると残り全部
#[derive(Debug, Default, Deserialize)]
pub struct DiscardItem {
    pub amount: Option<f64>,
}

/// `POST /api/items/{id}/discard` の結果。在庫を全部捨てたら `item` は null
#[derive(Debug, Serialize)]
pub struct DiscardOutcome {
    pub item: Option<Item>,
    pub discard: Discard,
}

#[derive(Debug, Deserialize)]
pub struct SummaryQuery {
    pub days: Option<i64>,
    /// 名前ごとに返す件数（1〜[MAX_TOP_NAMES]、既定 [TOP_NAMES]）
    pub limit: Option<i64>,
}

#[derive(Debug, Serialize, sqlx::FromRow, PartialEq)]
pub struct DiscardedName {
    pub name: String,
    /// 捨てた回数
    pub times: i64,
    /// 捨てた量の合計。単位がそろっていないときは null（足せないため）
    pub quantity: Option<f64>,
    /// 捨てた量の単位（`quantity` が null のときは、どれか1つ）
    pub unit: String,
    /// いちばん最近捨てた日時（買い物リストが「前回買った後に捨てたか」を見る）
    pub last_discarded_at: DateTime<Utc>,
}

#[derive(Debug, Serialize)]
pub struct DiscardSummary {
    /// 何日分か
    pub days: i64,
    /// 捨てた回数（行の数）
    pub count: i64,
    /// よく捨てる物（回数の多い順、最大 [TOP_NAMES] 件）
    pub top: Vec<DiscardedName>,
}

/// 在庫から捨てる（量を減らし、0 になったら消す）。捨てた記録を返す
pub async fn discard(pool: &SqlitePool, hh: &str, id: &str, input: DiscardItem) -> AppResult<DiscardOutcome> {
    let item = db::get_item(pool, hh, id).await?;
    let amount = match input.amount {
        None => item.quantity,
        Some(a) if a.is_finite() && a > 0.0 => a.min(item.quantity),
        Some(_) => return Err(AppError::BadRequest("捨てた量は0より大きい数値にしてください".into())),
    };
    let remaining = item.quantity - amount;
    let record = Discard {
        id: Uuid::new_v4().to_string(),
        name: item.name.clone(),
        category: item.category.clone(),
        // 数量 0 の在庫を捨てても「1回捨てた」は数える
        quantity: amount.max(0.0),
        unit: item.unit.clone(),
        expiry_date: item.expiry_date,
        discarded_at: Utc::now(),
    };

    let mut tx = pool.begin().await?;
    if remaining <= 1e-9 {
        sqlx::query("DELETE FROM items WHERE id = ? AND household_id = ?")
            .bind(id)
            .bind(hh)
            .execute(&mut *tx)
            .await?;
    } else {
        sqlx::query("UPDATE items SET quantity = ?, updated_at = ? WHERE id = ? AND household_id = ?")
            .bind(remaining)
            .bind(Utc::now())
            .bind(id)
            .bind(hh)
            .execute(&mut *tx)
            .await?;
    }
    sqlx::query(
        "INSERT INTO discards (id, household_id, name, category, quantity, unit, expiry_date, discarded_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
    )
    .bind(&record.id)
    .bind(hh)
    .bind(&record.name)
    .bind(&record.category)
    .bind(record.quantity)
    .bind(&record.unit)
    .bind(record.expiry_date)
    .bind(record.discarded_at)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;

    let item = if remaining <= 1e-9 { None } else { Some(db::get_item(pool, hh, id).await?) };
    Ok(DiscardOutcome { item, discard: record })
}

/// 捨てた記録を消す（「取り消す」用）。ほかの家族の記録は「ない」扱い
pub async fn delete(pool: &SqlitePool, hh: &str, id: &str) -> AppResult<()> {
    let result = sqlx::query("DELETE FROM discards WHERE id = ? AND household_id = ?")
        .bind(id)
        .bind(hh)
        .execute(pool)
        .await?;
    if result.rows_affected() == 0 {
        return Err(AppError::NotFound);
    }
    Ok(())
}

/// この N 日で捨てた回数と、よく捨てる物（最大 `limit` 件）
pub async fn summary(pool: &SqlitePool, hh: &str, days: i64, limit: i64) -> AppResult<DiscardSummary> {
    let days = days.clamp(1, 365);
    let limit = limit.clamp(1, MAX_TOP_NAMES);
    let since = Utc::now() - Duration::days(days);
    let count: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM discards WHERE household_id = ? AND discarded_at >= ?")
        .bind(hh)
        .bind(since)
        .fetch_one(pool)
        .await?;
    let top = sqlx::query_as::<_, DiscardedName>(
        "SELECT MIN(name) AS name, COUNT(*) AS times,
                CASE WHEN COUNT(DISTINCT trim(unit)) = 1 THEN SUM(quantity) END AS quantity,
                MIN(trim(unit)) AS unit,
                MAX(discarded_at) AS last_discarded_at
         FROM discards
         WHERE household_id = ? AND discarded_at >= ?
         GROUP BY lower(trim(name))
         ORDER BY times DESC, MAX(discarded_at) DESC
         LIMIT ?",
    )
    .bind(hh)
    .bind(since)
    .bind(limit)
    .fetch_all(pool)
    .await?;
    Ok(DiscardSummary { days, count, top })
}
