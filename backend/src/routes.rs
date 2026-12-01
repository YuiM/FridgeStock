use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::json;

use crate::db;
use crate::error::{AppJson, AppResult};
use crate::models::{ConsumeItem, CreateItem, Item, ListQuery, Summary, UpdateItem};
use crate::AppState;

pub fn router() -> Router<AppState> {
    Router::new()
        .route("/health", get(health))
        .route("/api/items", get(list_items).post(create_item))
        .route(
            "/api/items/{id}",
            get(get_item).patch(update_item).delete(delete_item),
        )
        .route("/api/items/{id}/consume", post(consume_item))
        .route("/api/summary", get(summary))
}

async fn health() -> Json<serde_json::Value> {
    Json(json!({ "status": "ok" }))
}

async fn list_items(
    State(state): State<AppState>,
    Query(query): Query<ListQuery>,
) -> AppResult<Json<Vec<Item>>> {
    Ok(Json(db::list_items(&state.pool, &query).await?))
}

async fn get_item(State(state): State<AppState>, Path(id): Path<String>) -> AppResult<Json<Item>> {
    Ok(Json(db::get_item(&state.pool, &id).await?))
}

async fn create_item(
    State(state): State<AppState>,
    AppJson(input): AppJson<CreateItem>,
) -> AppResult<(StatusCode, Json<Item>)> {
    let item = db::create_item(&state.pool, input).await?;
    Ok((StatusCode::CREATED, Json(item)))
}

async fn update_item(
    State(state): State<AppState>,
    Path(id): Path<String>,
    AppJson(input): AppJson<UpdateItem>,
) -> AppResult<Json<Item>> {
    Ok(Json(db::update_item(&state.pool, &id, input).await?))
}

async fn delete_item(State(state): State<AppState>, Path(id): Path<String>) -> AppResult<StatusCode> {
    db::delete_item(&state.pool, &id).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// 使った分だけ数量を減らす。使い切ったら削除して 204 を返す。
async fn consume_item(
    State(state): State<AppState>,
    Path(id): Path<String>,
    AppJson(input): AppJson<ConsumeItem>,
) -> AppResult<Response> {
    Ok(match db::consume_item(&state.pool, &id, input.amount).await? {
        Some(item) => Json(item).into_response(),
        None => StatusCode::NO_CONTENT.into_response(),
    })
}

#[derive(Debug, Deserialize)]
struct SummaryQuery {
    soon_days: Option<i64>,
}

async fn summary(
    State(state): State<AppState>,
    Query(q): Query<SummaryQuery>,
) -> AppResult<Json<Summary>> {
    let days = q.soon_days.unwrap_or(3).clamp(0, 365);
    Ok(Json(db::summary(&state.pool, days).await?))
}
