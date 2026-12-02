pub mod db;
pub mod error;
pub mod household;
pub mod models;
pub mod rate_limit;
pub mod routes;

use std::str::FromStr;
use std::sync::Arc;

use axum::Router;
use sqlx::sqlite::{SqliteConnectOptions, SqlitePool, SqlitePoolOptions};
use tower_http::{cors::CorsLayer, trace::TraceLayer};

#[derive(Clone)]
pub struct AppState {
    pub pool: SqlitePool,
    /// 招待コードの総当たり対策
    pub join_limiter: Arc<rate_limit::JoinLimiter>,
}

/// DB に接続してマイグレーションを流す。
pub async fn connect(database_url: &str, max_connections: u32) -> Result<SqlitePool, sqlx::Error> {
    let options = SqliteConnectOptions::from_str(database_url)?
        .create_if_missing(true)
        .foreign_keys(true);
    let pool = SqlitePoolOptions::new()
        .max_connections(max_connections)
        .connect_with(options)
        .await?;
    sqlx::migrate!("./migrations").run(&pool).await?;
    Ok(pool)
}

pub fn app(pool: SqlitePool) -> Router {
    app_with_limits(pool, rate_limit::Limits::default())
}

pub fn app_with_limits(pool: SqlitePool, limits: rate_limit::Limits) -> Router {
    let state = AppState {
        pool,
        join_limiter: Arc::new(rate_limit::JoinLimiter::new(limits)),
    };
    routes::router()
        .with_state(state)
        // 開発用: React / Flutter Web から叩けるように全オリジン許可
        .layer(CorsLayer::permissive())
        .layer(TraceLayer::new_for_http())
}
