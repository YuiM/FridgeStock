use chrono::{Duration, Local, NaiveDate, Utc};
use sqlx::{QueryBuilder, Sqlite, SqlitePool};
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::models::{CreateItem, Item, ListQuery, LocationCount, Summary, UpdateItem};

const SELECT_ITEMS: &str = "SELECT id, name, category, quantity, unit, location, expiry_date, note, created_at, updated_at FROM items";

fn today() -> NaiveDate {
    Local::now().date_naive()
}

fn validate_name(name: &str) -> AppResult<String> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err(AppError::BadRequest("名前を入力してください".into()));
    }
    if trimmed.chars().count() > 100 {
        return Err(AppError::BadRequest("名前は100文字以内にしてください".into()));
    }
    Ok(trimmed.to_string())
}

fn validate_quantity(q: f64) -> AppResult<f64> {
    if !q.is_finite() || q < 0.0 {
        return Err(AppError::BadRequest("数量は0以上の数値にしてください".into()));
    }
    Ok(q)
}

pub async fn list_items(pool: &SqlitePool, hh: &str, query: &ListQuery) -> AppResult<Vec<Item>> {
    let mut qb: QueryBuilder<Sqlite> = QueryBuilder::new(SELECT_ITEMS);
    qb.push(" WHERE household_id = ").push_bind(hh.to_string());
    if let Some(loc) = query.location {
        qb.push(" AND location = ").push_bind(loc);
    }
    if let Some(cat) = query.category.as_deref().filter(|c| !c.is_empty()) {
        qb.push(" AND category = ").push_bind(cat.to_string());
    }
    if let Some(q) = query.q.as_deref().map(str::trim).filter(|q| !q.is_empty()) {
        qb.push(" AND name LIKE ").push_bind(format!("%{q}%"));
    }
    if let Some(days) = query.expiring_within_days {
        let limit = today() + Duration::days(days.max(0));
        qb.push(" AND expiry_date IS NOT NULL AND expiry_date <= ").push_bind(limit);
    }
    qb.push(" ORDER BY expiry_date IS NULL, expiry_date ASC, name ASC");
    Ok(qb.build_query_as::<Item>().fetch_all(pool).await?)
}

pub async fn get_item(pool: &SqlitePool, hh: &str, id: &str) -> AppResult<Item> {
    // 他の家族のアイテムは「存在しない」扱いにする
    sqlx::query_as::<_, Item>(&format!("{SELECT_ITEMS} WHERE id = ? AND household_id = ?"))
        .bind(id)
        .bind(hh)
        .fetch_optional(pool)
        .await?
        .ok_or(AppError::NotFound)
}

pub async fn create_item(pool: &SqlitePool, hh: &str, input: CreateItem) -> AppResult<Item> {
    let name = validate_name(&input.name)?;
    let quantity = validate_quantity(input.quantity)?;
    let id = Uuid::new_v4().to_string();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO items (id, household_id, name, category, quantity, unit, location, expiry_date, note, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    )
    .bind(&id)
    .bind(hh)
    .bind(name)
    .bind(input.category.trim())
    .bind(quantity)
    .bind(input.unit.trim())
    .bind(input.location)
    .bind(input.expiry_date)
    .bind(input.note)
    .bind(now)
    .bind(now)
    .execute(pool)
    .await?;
    get_item(pool, hh, &id).await
}

pub async fn update_item(pool: &SqlitePool, hh: &str, id: &str, input: UpdateItem) -> AppResult<Item> {
    let mut item = get_item(pool, hh, id).await?;
    if let Some(name) = input.name {
        item.name = validate_name(&name)?;
    }
    if let Some(category) = input.category {
        item.category = category.trim().to_string();
    }
    if let Some(quantity) = input.quantity {
        item.quantity = validate_quantity(quantity)?;
    }
    if let Some(unit) = input.unit {
        item.unit = unit.trim().to_string();
    }
    if let Some(location) = input.location {
        item.location = location;
    }
    if let Some(expiry) = input.expiry_date {
        item.expiry_date = expiry;
    }
    if let Some(note) = input.note {
        item.note = note;
    }
    save(pool, &item).await?;
    get_item(pool, hh, id).await
}

/// 数量を減らす。0 以下になったら削除して `None` を返す。
pub async fn consume_item(pool: &SqlitePool, hh: &str, id: &str, amount: f64) -> AppResult<Option<Item>> {
    if !amount.is_finite() || amount <= 0.0 {
        return Err(AppError::BadRequest("使用量は0より大きい数値にしてください".into()));
    }
    let mut item = get_item(pool, hh, id).await?;
    let remaining = item.quantity - amount;
    if remaining <= 1e-9 {
        delete_item(pool, hh, id).await?;
        return Ok(None);
    }
    item.quantity = remaining;
    save(pool, &item).await?;
    Ok(Some(get_item(pool, hh, id).await?))
}

pub async fn delete_item(pool: &SqlitePool, hh: &str, id: &str) -> AppResult<()> {
    let result = sqlx::query("DELETE FROM items WHERE id = ? AND household_id = ?")
        .bind(id)
        .bind(hh)
        .execute(pool)
        .await?;
    if result.rows_affected() == 0 {
        return Err(AppError::NotFound);
    }
    Ok(())
}

pub async fn summary(pool: &SqlitePool, hh: &str, soon_days: i64) -> AppResult<Summary> {
    let today = today();
    let soon = today + Duration::days(soon_days);
    let total: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM items WHERE household_id = ?")
        .bind(hh)
        .fetch_one(pool)
        .await?;
    let expired: i64 =
        sqlx::query_scalar("SELECT COUNT(*) FROM items WHERE household_id = ? AND expiry_date IS NOT NULL AND expiry_date < ?")
            .bind(hh)
            .bind(today)
            .fetch_one(pool)
            .await?;
    let expiring_soon: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM items WHERE household_id = ? AND expiry_date IS NOT NULL AND expiry_date >= ? AND expiry_date <= ?",
    )
    .bind(hh)
    .bind(today)
    .bind(soon)
    .fetch_one(pool)
    .await?;
    let by_location = sqlx::query_as::<_, LocationCount>(
        "SELECT location, COUNT(*) AS count FROM items WHERE household_id = ? GROUP BY location ORDER BY location",
    )
    .bind(hh)
    .fetch_all(pool)
    .await?;
    Ok(Summary {
        total,
        expired,
        expiring_soon,
        by_location,
    })
}

async fn save(pool: &SqlitePool, item: &Item) -> AppResult<()> {
    sqlx::query(
        "UPDATE items SET name = ?, category = ?, quantity = ?, unit = ?, location = ?, expiry_date = ?, note = ?, updated_at = ?
         WHERE id = ?",
    )
    .bind(&item.name)
    .bind(&item.category)
    .bind(item.quantity)
    .bind(&item.unit)
    .bind(item.location)
    .bind(item.expiry_date)
    .bind(&item.note)
    .bind(Utc::now())
    .bind(&item.id)
    .execute(pool)
    .await?;
    Ok(())
}
