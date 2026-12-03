//! CORS（ブラウザからの別オリジン呼び出し）の設定。
//!
//! - 開発: `CORS_ALLOWED_ORIGINS` 未設定なら全オリジン許可（Vite・Flutter Web のポートが変わっても動くように）
//! - 本番: `CORS_ALLOWED_ORIGINS=https://app.example.com,https://admin.example.com` のように許可するオリジンだけ列挙
//!
//! 認証は Cookie ではなく `Authorization: Bearer` なので、credentials は許可しない。
//! iOS/Android/macOS アプリはブラウザではないので CORS の影響を受けない。

use axum::http::{header, HeaderValue, Method};
use tower_http::cors::{AllowOrigin, Any, CorsLayer};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CorsPolicy {
    /// 全オリジン許可（開発用）
    AllowAny,
    /// 列挙したオリジンだけ許可
    Origins(Vec<HeaderValue>),
}

impl CorsPolicy {
    /// `CORS_ALLOWED_ORIGINS` の値から作る。`production` では https のオリジンの列挙を必須にする
    pub fn from_config(value: Option<&str>, production: bool) -> Result<Self, String> {
        let value = value.map(str::trim).filter(|v| !v.is_empty());
        let Some(value) = value else {
            return if production {
                Err("本番（APP_ENV=production）では CORS_ALLOWED_ORIGINS に許可するオリジンを指定してください".into())
            } else {
                Ok(CorsPolicy::AllowAny)
            };
        };
        if value == "*" {
            return if production {
                Err("本番では CORS_ALLOWED_ORIGINS=* は使えません。オリジンを列挙してください".into())
            } else {
                Ok(CorsPolicy::AllowAny)
            };
        }
        let mut origins = Vec::new();
        for origin in value.split(',').map(str::trim).filter(|o| !o.is_empty()) {
            let scheme_ok = origin.starts_with("https://") || (!production && origin.starts_with("http://"));
            let host = origin.split_once("://").map(|(_, rest)| rest).unwrap_or("");
            // オリジンは「スキーム://ホスト[:ポート]」だけ。パスや末尾スラッシュ、ワイルドカードは一致しないので弾く
            if !scheme_ok || host.is_empty() || host.contains('/') || host.contains('*') {
                return Err(format!(
                    "CORS_ALLOWED_ORIGINS のオリジン「{origin}」が不正です（{}://ホスト[:ポート] の形で、末尾の / は付けない）",
                    if production { "https" } else { "http(s)" }
                ));
            }
            origins.push(HeaderValue::from_str(origin).map_err(|e| format!("「{origin}」: {e}"))?);
        }
        if origins.is_empty() {
            return Err("CORS_ALLOWED_ORIGINS にオリジンがありません".into());
        }
        Ok(CorsPolicy::Origins(origins))
    }

    pub fn layer(&self) -> CorsLayer {
        let base = CorsLayer::new()
            .allow_methods([Method::GET, Method::POST, Method::PATCH, Method::DELETE])
            .allow_headers([header::AUTHORIZATION, header::CONTENT_TYPE])
            // 招待コードの回数制限（429）の待ち時間を Web から読めるように
            .expose_headers([header::RETRY_AFTER])
            .max_age(std::time::Duration::from_secs(600));
        match self {
            CorsPolicy::AllowAny => base.allow_origin(Any),
            CorsPolicy::Origins(list) => base.allow_origin(AllowOrigin::list(list.clone())),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dev_defaults_to_allow_any() {
        assert_eq!(CorsPolicy::from_config(None, false), Ok(CorsPolicy::AllowAny));
        assert_eq!(CorsPolicy::from_config(Some(" "), false), Ok(CorsPolicy::AllowAny));
        assert_eq!(CorsPolicy::from_config(Some("*"), false), Ok(CorsPolicy::AllowAny));
    }

    #[test]
    fn production_requires_https_origins() {
        assert!(CorsPolicy::from_config(None, true).is_err());
        assert!(CorsPolicy::from_config(Some("*"), true).is_err());
        assert!(CorsPolicy::from_config(Some("http://app.example.com"), true).is_err());
        assert_eq!(
            CorsPolicy::from_config(Some("https://a.example.com, https://b.example.com:8443"), true),
            Ok(CorsPolicy::Origins(vec![
                HeaderValue::from_static("https://a.example.com"),
                HeaderValue::from_static("https://b.example.com:8443"),
            ]))
        );
    }

    #[test]
    fn rejects_malformed_origins() {
        for bad in ["https://app.example.com/", "app.example.com", "https://*.example.com", "https://"] {
            assert!(CorsPolicy::from_config(Some(bad), false).is_err(), "{bad}");
        }
        assert!(CorsPolicy::from_config(Some("http://localhost:5173"), false).is_ok());
    }
}
