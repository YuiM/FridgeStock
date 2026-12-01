pub mod db;
pub mod error;
pub mod household;
pub mod models;
pub mod routes;

use std::str::FromStr;

use axum::Router;
use sqlx::sqlite::{SqliteConnectOptions, SqlitePool, SqlitePoolOptions};
use tower_http::{cors::CorsLayer, trace::TraceLayer};

#[derive(Clone)]
pub struct AppState {
    pub pool: SqlitePool,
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
    routes::router()
        .with_state(AppState { pool })
        // 開発用: React / Flutter Web から叩けるように全オリジン許可
        .layer(CorsLayer::permissive())
        .layer(TraceLayer::new_for_http())
}
