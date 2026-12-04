use std::net::{IpAddr, SocketAddr};

use fridgestock_backend::CorsPolicy;

use tracing_subscriber::EnvFilter;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "fridgestock_backend=debug,tower_http=info".into()),
        )
        .init();

    let database_url =
        std::env::var("DATABASE_URL").unwrap_or_else(|_| "sqlite://fridgestock.db".into());
    let port: u16 = std::env::var("PORT")
        .ok()
        .and_then(|p| p.parse().ok())
        .unwrap_or(8080);

    // 本番では設定漏れで全オリジン許可のまま動かないよう、起動時に止める
    let production = std::env::var("APP_ENV").is_ok_and(|v| v == "production");
    let cors = CorsPolicy::from_config(std::env::var("CORS_ALLOWED_ORIGINS").ok().as_deref(), production)?;
    match &cors {
        CorsPolicy::AllowAny => tracing::warn!("CORS: 全オリジンを許可しています（開発用）。本番では CORS_ALLOWED_ORIGINS を設定してください"),
        CorsPolicy::Origins(list) => tracing::info!(?list, "CORS: 許可するオリジン"),
    }
    // 既定は 0.0.0.0（同じ LAN の実機から使う開発用）。本番で https 終端のリバースプロキシの後ろに置くなら 127.0.0.1 に
    let bind: IpAddr = match std::env::var("BIND_ADDR") {
        Ok(v) => v.parse().map_err(|e| format!("BIND_ADDR「{v}」が不正です: {e}"))?,
        Err(_) => IpAddr::from([0, 0, 0, 0]),
    };

    let pool = fridgestock_backend::connect(&database_url, 5).await?;
    fridgestock_backend::household::log_legacy_household(&pool).await;
    let mut app = fridgestock_backend::app_with_config(pool, Default::default(), &cors);
    // STATIC_DIR を指定すると、同じアドレスで Web アプリ（Flutter Web のビルド）も配る
    if let Ok(dir) = std::env::var("STATIC_DIR") {
        let dir = std::path::PathBuf::from(dir);
        if !dir.join("index.html").is_file() {
            return Err(format!("STATIC_DIR「{}」に index.html がありません", dir.display()).into());
        }
        tracing::info!(dir = %dir.display(), "Web アプリも配信します");
        app = fridgestock_backend::with_static_files(app, &dir);
    }

    let addr = SocketAddr::new(bind, port);
    let listener = tokio::net::TcpListener::bind(addr).await?;
    tracing::info!("listening on http://{addr}");
    // 招待コードの回数制限で接続元 IP を使う
    axum::serve(listener, app.into_make_service_with_connect_info::<SocketAddr>())
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await?;
    Ok(())
}
