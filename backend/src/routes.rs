use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::json;

use crate::activity::{self, Activity, ActivityQuery};
use crate::db;
use crate::discard::{self, DiscardItem, DiscardOutcome, DiscardSummary};
use crate::error::{AppError, AppJson, AppResult};
use crate::household::{self, CreateHousehold, CurrentHousehold, Household, JoinHousehold, Session};
use crate::models::{ConsumeItem, CreateItem, Item, ListQuery, Summary, UpdateItem};
use crate::quick_add::{self, ForgetQuery, ImportQuickAdds, QuickAdd, RecordQuickAdd};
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
        // 捨てた（F-004）。使い切ったのとは分けて数える
        .route("/api/items/{id}/discard", post(discard_item))
        .route("/api/discards/summary", get(discard_summary))
        .route("/api/discards/{id}", axum::routing::delete(delete_discard))
        .route("/api/summary", get(summary))
        // この N 日の記録（F-024）
        .route("/api/activity", get(get_activity))
        // よく買う物（家族で共有）
        .route(
            "/api/quick-adds",
            get(list_quick_adds).post(record_quick_add).delete(forget_quick_add),
        )
        // 取り消し用。PUT は CORS で許可していないので POST にする
        .route("/api/quick-adds/restore", post(restore_quick_add))
        .route("/api/quick-adds/import", post(import_quick_adds))
        // 家族
        .route("/api/households", post(create_household))
        .route("/api/households/join", post(join_household))
        .route("/api/household", get(get_household).delete(delete_household))
        .route("/api/household/invite-code", post(regenerate_invite_code))
        .route("/api/session", axum::routing::delete(leave_household))
}

async fn health() -> Json<serde_json::Value> {
    Json(json!({ "status": "ok" }))
}

async fn list_items(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Query(query): Query<ListQuery>,
) -> AppResult<Json<Vec<Item>>> {
    Ok(Json(db::list_items(&state.pool, &hh.id, &query).await?))
}

async fn get_item(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Path(id): Path<String>,
) -> AppResult<Json<Item>> {
    Ok(Json(db::get_item(&state.pool, &hh.id, &id).await?))
}

async fn create_item(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    AppJson(input): AppJson<CreateItem>,
) -> AppResult<(StatusCode, Json<Item>)> {
    let item = db::create_item(&state.pool, &hh.id, input).await?;
    Ok((StatusCode::CREATED, Json(item)))
}

async fn update_item(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Path(id): Path<String>,
    AppJson(input): AppJson<UpdateItem>,
) -> AppResult<Json<Item>> {
    Ok(Json(db::update_item(&state.pool, &hh.id, &id, input).await?))
}

async fn delete_item(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Path(id): Path<String>,
) -> AppResult<StatusCode> {
    db::delete_item(&state.pool, &hh.id, &id).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// 使った分だけ数量を減らす。使い切ったら削除して 204 を返す。
async fn consume_item(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Path(id): Path<String>,
    AppJson(input): AppJson<ConsumeItem>,
) -> AppResult<Response> {
    Ok(match db::consume_item(&state.pool, &hh.id, &id, input.amount).await? {
        Some(item) => Json(item).into_response(),
        None => StatusCode::NO_CONTENT.into_response(),
    })
}

/// 捨てる（量を省略すると全部）。在庫と捨てた記録を返す
async fn discard_item(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Path(id): Path<String>,
    AppJson(input): AppJson<DiscardItem>,
) -> AppResult<Json<DiscardOutcome>> {
    Ok(Json(discard::discard(&state.pool, &hh.id, &id, input).await?))
}

/// 捨てた記録を消す（「取り消す」用。在庫の戻しはアプリが行う）
async fn delete_discard(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Path(id): Path<String>,
) -> AppResult<StatusCode> {
    discard::delete(&state.pool, &hh.id, &id).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// この N 日（既定 30 日）で捨てた回数と、よく捨てる物
async fn discard_summary(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Query(q): Query<discard::SummaryQuery>,
) -> AppResult<Json<DiscardSummary>> {
    Ok(Json(discard::summary(&state.pool, &hh.id, q.days.unwrap_or(30), q.limit.unwrap_or(discard::TOP_NAMES)).await?))
}

/// この N 日（既定 7 日）に記録のあった日と、追加・捨てた数
async fn get_activity(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Query(q): Query<ActivityQuery>,
) -> AppResult<Json<Activity>> {
    Ok(Json(activity::activity(&state.pool, &hh.id, q.days.unwrap_or(activity::DEFAULT_DAYS)).await?))
}

async fn list_quick_adds(
    State(state): State<AppState>,
    hh: CurrentHousehold,
) -> AppResult<Json<Vec<QuickAdd>>> {
    Ok(Json(quick_add::list(&state.pool, &hh.id).await?))
}

/// 追加したことを覚える（回数 +1）
async fn record_quick_add(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    AppJson(input): AppJson<RecordQuickAdd>,
) -> AppResult<Json<QuickAdd>> {
    Ok(Json(quick_add::record(&state.pool, &hh.id, input).await?))
}

/// 内容をそのまま置く（取り消し用）
async fn restore_quick_add(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    AppJson(input): AppJson<QuickAdd>,
) -> AppResult<Json<QuickAdd>> {
    Ok(Json(quick_add::restore(&state.pool, &hh.id, input).await?))
}

/// 候補から外す
async fn forget_quick_add(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Query(q): Query<ForgetQuery>,
) -> AppResult<StatusCode> {
    quick_add::forget(&state.pool, &hh.id, &q.name).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// 端末の履歴を家族の履歴に合流させ、合流後の一覧を返す
async fn import_quick_adds(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    AppJson(input): AppJson<ImportQuickAdds>,
) -> AppResult<Json<Vec<QuickAdd>>> {
    Ok(Json(quick_add::import(&state.pool, &hh.id, input).await?))
}

#[derive(Debug, Deserialize)]
struct SummaryQuery {
    soon_days: Option<i64>,
}

async fn summary(
    State(state): State<AppState>,
    hh: CurrentHousehold,
    Query(q): Query<SummaryQuery>,
) -> AppResult<Json<Summary>> {
    let days = q.soon_days.unwrap_or(3).clamp(0, 365);
    Ok(Json(db::summary(&state.pool, &hh.id, days).await?))
}

/// 家族を作る。作った端末のトークンを返す
async fn create_household(
    State(state): State<AppState>,
    AppJson(input): AppJson<CreateHousehold>,
) -> AppResult<(StatusCode, Json<Session>)> {
    Ok((StatusCode::CREATED, Json(household::create(&state.pool, input).await?)))
}

/// 接続元 IP（招待コードの回数制限に使う）。
///
/// 直接つながった相手の IP を使う。同じ機械（127.0.0.1 / ::1）のリバースプロキシから来たときだけ、
/// プロキシが書いた X-Forwarded-For の**最後の値**を使う（F-002：家族用サーバーは `tailscale serve` の
/// 後ろにあり、そのままだと家族全員が 1 つの IP に見えて、1 人の打ち間違いで全員が参加できなくなる）。
/// 外から直接来た X-Forwarded-For は偽装できるので見ない。
pub struct ClientIp(pub std::net::IpAddr);

impl<S: Send + Sync> axum::extract::FromRequestParts<S> for ClientIp {
    type Rejection = std::convert::Infallible;

    async fn from_request_parts(
        parts: &mut axum::http::request::Parts,
        _state: &S,
    ) -> Result<Self, Self::Rejection> {
        let ip = parts
            .extensions
            .get::<axum::extract::ConnectInfo<std::net::SocketAddr>>()
            .map(|c| c.0.ip())
            // 接続情報がない（テストなど）ときは全員まとめて 1 つの IP として数える
            .unwrap_or(std::net::IpAddr::from([0, 0, 0, 0]))
            .to_canonical();
        let ip = if ip.is_loopback() { forwarded_ip(&parts.headers).unwrap_or(ip) } else { ip };
        Ok(ClientIp(ip))
    }
}

/// X-Forwarded-For の最後の値（すぐ手前のプロキシが足したもの）。読めなければ None
fn forwarded_ip(headers: &axum::http::HeaderMap) -> Option<std::net::IpAddr> {
    let last = headers.get_all("x-forwarded-for").iter().next_back()?;
    let ip: std::net::IpAddr = last.to_str().ok()?.rsplit(',').next()?.trim().parse().ok()?;
    Some(ip.to_canonical())
}

/// 招待コードで家族に参加する。間違いが続くと一定時間 429
async fn join_household(
    State(state): State<AppState>,
    ClientIp(ip): ClientIp,
    AppJson(input): AppJson<JoinHousehold>,
) -> AppResult<Json<Session>> {
    if let Err(retry) = state.join_limiter.check(ip) {
        tracing::warn!(%ip, "招待コードの試行が多すぎるため拒否");
        return Err(AppError::TooManyAttempts { retry_after_secs: retry.0 });
    }
    match household::join(&state.pool, input).await {
        Ok(session) => {
            state.join_limiter.record_success(ip);
            Ok(Json(session))
        }
        Err(AppError::InvalidInviteCode) => {
            state.join_limiter.record_failure(ip);
            Err(AppError::InvalidInviteCode)
        }
        Err(e) => Err(e),
    }
}

async fn get_household(
    State(state): State<AppState>,
    hh: CurrentHousehold,
) -> AppResult<Json<Household>> {
    Ok(Json(household::get(&state.pool, &hh.id).await?))
}

async fn regenerate_invite_code(
    State(state): State<AppState>,
    hh: CurrentHousehold,
) -> AppResult<Json<Household>> {
    Ok(Json(household::regenerate_code(&state.pool, &hh.id).await?))
}

/// この端末だけ家族から抜ける
async fn leave_household(
    State(state): State<AppState>,
    hh: CurrentHousehold,
) -> AppResult<StatusCode> {
    household::leave(&state.pool, &hh).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// 家族ごと削除する（在庫・全端末の参加も消える）
async fn delete_household(
    State(state): State<AppState>,
    hh: CurrentHousehold,
) -> AppResult<StatusCode> {
    household::delete(&state.pool, &hh.id).await?;
    Ok(StatusCode::NO_CONTENT)
}
