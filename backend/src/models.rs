use chrono::{DateTime, NaiveDate, Utc};
use serde::{Deserialize, Deserializer, Serialize};

/// 保管場所
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "lowercase")]
#[sqlx(type_name = "TEXT", rename_all = "lowercase")]
pub enum Location {
    /// 冷蔵室
    #[default]
    Fridge,
    /// 冷凍室
    Freezer,
    /// 野菜室
    Vegetable,
    /// 常温（パントリー）
    Pantry,
}

/// 在庫アイテム
#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow)]
pub struct Item {
    pub id: String,
    pub name: String,
    pub category: String,
    pub quantity: f64,
    pub unit: String,
    pub location: Location,
    pub expiry_date: Option<NaiveDate>,
    pub note: Option<String>,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Deserialize)]
pub struct CreateItem {
    pub name: String,
    #[serde(default = "default_category")]
    pub category: String,
    #[serde(default = "default_quantity")]
    pub quantity: f64,
    #[serde(default = "default_unit")]
    pub unit: String,
    #[serde(default)]
    pub location: Location,
    pub expiry_date: Option<NaiveDate>,
    pub note: Option<String>,
}

/// 部分更新。`expiry_date` / `note` は `null` を送るとクリア、省略すると変更なし。
#[derive(Debug, Default, Deserialize)]
pub struct UpdateItem {
    pub name: Option<String>,
    pub category: Option<String>,
    pub quantity: Option<f64>,
    pub unit: Option<String>,
    pub location: Option<Location>,
    #[serde(default, deserialize_with = "double_option")]
    pub expiry_date: Option<Option<NaiveDate>>,
    #[serde(default, deserialize_with = "double_option")]
    pub note: Option<Option<String>>,
}

#[derive(Debug, Deserialize)]
pub struct ConsumeItem {
    pub amount: f64,
}

#[derive(Debug, Default, Deserialize)]
pub struct ListQuery {
    pub location: Option<Location>,
    pub category: Option<String>,
    /// 名前の部分一致検索
    pub q: Option<String>,
    /// 今日から N 日以内に期限が切れるもの（期限切れを含む）
    pub expiring_within_days: Option<i64>,
}

#[derive(Debug, Serialize)]
pub struct Summary {
    pub total: i64,
    pub expired: i64,
    pub expiring_soon: i64,
    pub by_location: Vec<LocationCount>,
}

#[derive(Debug, Serialize, sqlx::FromRow)]
pub struct LocationCount {
    pub location: Location,
    pub count: i64,
}

fn default_category() -> String {
    "other".into()
}
fn default_quantity() -> f64 {
    1.0
}
fn default_unit() -> String {
    "個".into()
}

fn double_option<'de, T, D>(de: D) -> Result<Option<Option<T>>, D::Error>
where
    T: Deserialize<'de>,
    D: Deserializer<'de>,
{
    Option::<T>::deserialize(de).map(Some)
}
