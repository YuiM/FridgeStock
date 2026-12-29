pub mod activity;
pub mod cors;
pub mod db;
pub mod discard;
pub mod error;
pub mod household;
pub mod models;
pub mod quick_add;
pub mod rate_limit;
pub mod routes;

use std::str::FromStr;
use std::sync::Arc;

use axum::Router;
use sqlx::sqlite::{SqliteConnectOptions, SqlitePool, SqlitePoolOptions};
use tower_http::trace::TraceLayer;

pub use cors::CorsPolicy;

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

/// 開発・テスト用: 全オリジン許可
pub fn app(pool: SqlitePool) -> Router {
    app_with_config(pool, rate_limit::Limits::default(), &CorsPolicy::AllowAny)
}

pub fn app_with_limits(pool: SqlitePool, limits: rate_limit::Limits) -> Router {
    app_with_config(pool, limits, &CorsPolicy::AllowAny)
}

pub fn app_with_config(pool: SqlitePool, limits: rate_limit::Limits, cors: &CorsPolicy) -> Router {
    let state = AppState {
        pool,
        join_limiter: Arc::new(rate_limit::JoinLimiter::new(limits)),
    };
    routes::router()
        .with_state(state)
        // Web 管理画面・Flutter Web から叩けるオリジン（本番は CORS_ALLOWED_ORIGINS で限定）
        .layer(cors.layer())
        .layer(TraceLayer::new_for_http())
}

/// API 以外のパスで、ビルド済みの Web アプリ（Flutter Web の `build/web` など）を配る。
/// 知らないパスは index.html を返す。更新がすぐ届くよう、ブラウザには毎回確認させる（no-cache）。
pub fn with_static_files(router: Router, dir: &std::path::Path) -> Router {
    use axum::http::{header, HeaderValue};
    use tower_http::services::{ServeDir, ServeFile};
    use tower_http::set_header::SetResponseHeader;

    let files = ServeDir::new(dir).fallback(ServeFile::new(dir.join("index.html")));
    let files = SetResponseHeader::overriding(files, header::CACHE_CONTROL, HeaderValue::from_static("no-cache"));
    router.fallback_service(files)
}
