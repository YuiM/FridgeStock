use axum::{
    body::Body,
    http::{Method, Request, StatusCode},
    Router,
};
use chrono::{Duration, Local};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use tower::ServiceExt;

thread_local! {
    static TOKEN: std::cell::RefCell<Option<String>> = const { std::cell::RefCell::new(None) };
}

/// 家族を1つ作り、以降の `send` はその家族として送る
async fn test_app() -> Router {
    let app = bare_app().await;
    let token = new_household(&app, "テスト家").await;
    TOKEN.with(|t| *t.borrow_mut() = Some(token));
    app
}

async fn bare_app() -> Router {
    // インメモリ DB は接続ごとに別物になるので接続数は 1
    let pool = fridgestock_backend::connect("sqlite::memory:", 1)
        .await
        .expect("db");
    fridgestock_backend::app(pool)
}

/// 家族を作ってトークンを返す
async fn new_household(app: &Router, name: &str) -> String {
    let (status, body) = send_as(app, None, Method::POST, "/api/households", Some(json!({ "name": name }))).await;
    assert_eq!(status, StatusCode::CREATED);
    body["token"].as_str().unwrap().to_string()
}

/// 1つ目の家族のトークンで送る（既存テスト用）
async fn send(app: &Router, method: Method, uri: &str, body: Option<Value>) -> (StatusCode, Value) {
    let token = TOKEN.with(|t| t.borrow().clone());
    send_as(app, token.as_deref(), method, uri, body).await
}

async fn send_as(
    app: &Router,
    token: Option<&str>,
    method: Method,
    uri: &str,
    body: Option<Value>,
) -> (StatusCode, Value) {
    let mut req = Request::builder().method(method).uri(uri);
    if let Some(t) = token {
        req = req.header("authorization", format!("Bearer {t}"));
    }
    let body = match body {
        Some(v) => {
            req = req.header("content-type", "application/json");
            Body::from(v.to_string())
        }
        None => Body::empty(),
    };
    let res = app.clone().oneshot(req.body(body).unwrap()).await.unwrap();
    let status = res.status();
    let bytes = res.into_body().collect().await.unwrap().to_bytes();
    let value = if bytes.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap()
    };
    (status, value)
}

fn days_from_today(d: i64) -> String {
    (Local::now().date_naive() + Duration::days(d)).to_string()
}

#[tokio::test]
async fn health_ok() {
    let app = test_app().await;
    let (status, body) = send(&app, Method::GET, "/health", None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["status"], "ok");
}

#[tokio::test]
async fn create_get_update_delete() {
    let app = test_app().await;

    let (status, created) = send(
        &app,
        Method::POST,
        "/api/items",
        Some(json!({
            "name": "  牛乳 ",
            "category": "dairy",
            "quantity": 1,
            "unit": "本",
            "expiry_date": days_from_today(5)
        })),
    )
    .await;
    assert_eq!(status, StatusCode::CREATED);
    assert_eq!(created["name"], "牛乳");
    assert_eq!(created["location"], "fridge");
    let id = created["id"].as_str().unwrap().to_string();

    let (status, got) = send(&app, Method::GET, &format!("/api/items/{id}"), None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(got["unit"], "本");

    // 場所を変え、期限を null でクリア
    let (status, updated) = send(
        &app,
        Method::PATCH,
        &format!("/api/items/{id}"),
        Some(json!({ "location": "freezer", "expiry_date": null })),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(updated["location"], "freezer");
    assert!(updated["expiry_date"].is_null());
    assert_eq!(updated["name"], "牛乳", "省略したフィールドは変わらない");

    let (status, _) = send(&app, Method::DELETE, &format!("/api/items/{id}"), None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);

    let (status, err) = send(&app, Method::GET, &format!("/api/items/{id}"), None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert!(err["error"].is_string());
}

#[tokio::test]
async fn validation_errors() {
    let app = test_app().await;
    let (status, _) = send(&app, Method::POST, "/api/items", Some(json!({ "name": "  " }))).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    let (status, _) = send(
        &app,
        Method::POST,
        "/api/items",
        Some(json!({ "name": "卵", "quantity": -1 })),
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    let (status, _) = send(
        &app,
        Method::POST,
        "/api/items",
        Some(json!({ "name": "卵", "location": "roof" })),
    )
    .await;
    assert_eq!(status, StatusCode::UNPROCESSABLE_ENTITY);
}

#[tokio::test]
async fn list_filters_and_sorting() {
    let app = test_app().await;
    for (name, loc, days) in [
        ("ヨーグルト", "fridge", Some(2)),
        ("アイス", "freezer", None),
        ("キャベツ", "vegetable", Some(7)),
        ("豆腐", "fridge", Some(-1)),
    ] {
        let mut body = json!({ "name": name, "location": loc });
        if let Some(d) = days {
            body["expiry_date"] = json!(days_from_today(d));
        }
        let (status, _) = send(&app, Method::POST, "/api/items", Some(body)).await;
        assert_eq!(status, StatusCode::CREATED);
    }

    // 期限が近い順、期限なしは最後
    let (_, all) = send(&app, Method::GET, "/api/items", None).await;
    let names: Vec<_> = all.as_array().unwrap().iter().map(|i| i["name"].as_str().unwrap()).collect();
    assert_eq!(names, ["豆腐", "ヨーグルト", "キャベツ", "アイス"]);

    let (_, fridge) = send(&app, Method::GET, "/api/items?location=fridge", None).await;
    assert_eq!(fridge.as_array().unwrap().len(), 2);

    let (_, soon) = send(&app, Method::GET, "/api/items?expiring_within_days=3", None).await;
    assert_eq!(soon.as_array().unwrap().len(), 2, "期限切れ + 3日以内");

    let (_, search) = send(&app, Method::GET, "/api/items?q=%E3%82%A2%E3%82%A4", None).await; // "アイ"
    assert_eq!(search[0]["name"], "アイス");

    let (_, summary) = send(&app, Method::GET, "/api/summary", None).await;
    assert_eq!(summary["total"], 4);
    assert_eq!(summary["expired"], 1);
    assert_eq!(summary["expiring_soon"], 1);
}

#[tokio::test]
async fn consume_decrements_then_deletes() {
    let app = test_app().await;
    let (_, item) = send(
        &app,
        Method::POST,
        "/api/items",
        Some(json!({ "name": "卵", "quantity": 3, "unit": "個" })),
    )
    .await;
    let id = item["id"].as_str().unwrap();

    let (status, after) = send(
        &app,
        Method::POST,
        &format!("/api/items/{id}/consume"),
        Some(json!({ "amount": 2 })),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(after["quantity"], 1.0);

    let (status, _) = send(
        &app,
        Method::POST,
        &format!("/api/items/{id}/consume"),
        Some(json!({ "amount": 1 })),
    )
    .await;
    assert_eq!(status, StatusCode::NO_CONTENT);

    let (status, _) = send(&app, Method::GET, &format!("/api/items/{id}"), None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn items_require_household_token() {
    let app = bare_app().await;
    let (status, body) = send_as(&app, None, Method::GET, "/api/items", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    assert!(body["error"].is_string());
    let (status, _) = send_as(&app, Some("bogus"), Method::GET, "/api/summary", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    // health は誰でも
    let (status, _) = send_as(&app, None, Method::GET, "/health", None).await;
    assert_eq!(status, StatusCode::OK);
}

#[tokio::test]
async fn households_are_isolated() {
    let app = bare_app().await;
    let mori = new_household(&app, "森家").await;
    let sato = new_household(&app, "佐藤家").await;

    let (_, milk) = send_as(&app, Some(&mori), Method::POST, "/api/items", Some(json!({ "name": "牛乳" }))).await;
    let milk_id = milk["id"].as_str().unwrap();

    // 佐藤家からは見えないし、触れない
    let (_, list) = send_as(&app, Some(&sato), Method::GET, "/api/items", None).await;
    assert_eq!(list.as_array().unwrap().len(), 0);
    let (_, summary) = send_as(&app, Some(&sato), Method::GET, "/api/summary", None).await;
    assert_eq!(summary["total"], 0);
    for (method, uri, body) in [
        (Method::GET, format!("/api/items/{milk_id}"), None),
        (Method::PATCH, format!("/api/items/{milk_id}"), Some(json!({ "name": "乗っ取り" }))),
        (Method::POST, format!("/api/items/{milk_id}/consume"), Some(json!({ "amount": 1 }))),
        (Method::DELETE, format!("/api/items/{milk_id}"), None),
    ] {
        let (status, _) = send_as(&app, Some(&sato), method, &uri, body).await;
        assert_eq!(status, StatusCode::NOT_FOUND, "{uri}");
    }

    // 森家には残っている
    let (status, got) = send_as(&app, Some(&mori), Method::GET, &format!("/api/items/{milk_id}"), None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(got["name"], "牛乳");
}

#[tokio::test]
async fn join_with_invite_code_shares_inventory() {
    let app = bare_app().await;
    let (status, created) =
        send_as(&app, None, Method::POST, "/api/households", Some(json!({ "name": "  森家 " }))).await;
    assert_eq!(status, StatusCode::CREATED);
    assert_eq!(created["household"]["name"], "森家");
    assert_eq!(created["household"]["device_count"], 1);
    let owner = created["token"].as_str().unwrap().to_string();
    let code = created["household"]["invite_code"].as_str().unwrap().to_string();
    assert_eq!(code.len(), 9, "XXXX-XXXX 形式: {code}");

    send_as(&app, Some(&owner), Method::POST, "/api/items", Some(json!({ "name": "卵" }))).await;

    // 小文字・ハイフンなしでも参加できる
    let loose = code.replace('-', "").to_lowercase();
    let (status, joined) =
        send_as(&app, None, Method::POST, "/api/households/join", Some(json!({ "invite_code": loose }))).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(joined["household"]["id"], created["household"]["id"]);
    assert_eq!(joined["household"]["device_count"], 2);
    let member = joined["token"].as_str().unwrap().to_string();
    assert_ne!(member, owner, "端末ごとに別のトークン");

    let (_, list) = send_as(&app, Some(&member), Method::GET, "/api/items", None).await;
    assert_eq!(list[0]["name"], "卵");

    let (status, err) =
        send_as(&app, None, Method::POST, "/api/households/join", Some(json!({ "invite_code": "ZZZZ-ZZZZ" }))).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(err["error"], "招待コードが正しくありません");

    let (status, _) = send_as(&app, None, Method::POST, "/api/households", Some(json!({ "name": " " }))).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn regenerate_code_and_leave() {
    let app = bare_app().await;
    let (_, created) = send_as(&app, None, Method::POST, "/api/households", Some(json!({ "name": "森家" }))).await;
    let owner = created["token"].as_str().unwrap().to_string();
    let old_code = created["household"]["invite_code"].as_str().unwrap().to_string();

    let (_, joined) =
        send_as(&app, None, Method::POST, "/api/households/join", Some(json!({ "invite_code": old_code }))).await;
    let member = joined["token"].as_str().unwrap().to_string();

    // コードを作り直すと古いコードでは参加できない。参加済みの端末はそのまま
    let (status, hh) = send_as(&app, Some(&owner), Method::POST, "/api/household/invite-code", None).await;
    assert_eq!(status, StatusCode::OK);
    assert_ne!(hh["invite_code"], old_code);
    let (status, _) =
        send_as(&app, None, Method::POST, "/api/households/join", Some(json!({ "invite_code": old_code }))).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    let (status, _) = send_as(&app, Some(&member), Method::GET, "/api/household", None).await;
    assert_eq!(status, StatusCode::OK);

    // 抜けた端末のトークンは使えなくなる。他の端末は影響なし
    let (status, _) = send_as(&app, Some(&member), Method::DELETE, "/api/session", None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);
    let (status, _) = send_as(&app, Some(&member), Method::GET, "/api/items", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    let (status, me) = send_as(&app, Some(&owner), Method::GET, "/api/household", None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(me["device_count"], 1);
}

#[tokio::test]
async fn delete_household_removes_items_and_all_devices() {
    let app = bare_app().await;
    let (_, created) = send_as(&app, None, Method::POST, "/api/households", Some(json!({ "name": "消す家" }))).await;
    let owner = created["token"].as_str().unwrap().to_string();
    let code = created["household"]["invite_code"].as_str().unwrap().to_string();
    let (_, joined) =
        send_as(&app, None, Method::POST, "/api/households/join", Some(json!({ "invite_code": code }))).await;
    let member = joined["token"].as_str().unwrap().to_string();
    let (status, _) =
        send_as(&app, Some(&owner), Method::POST, "/api/items", Some(json!({ "name": "牛乳" }))).await;
    assert_eq!(status, StatusCode::CREATED);

    // 別の家族は巻き込まれない
    let other = new_household(&app, "残る家").await;
    send_as(&app, Some(&other), Method::POST, "/api/items", Some(json!({ "name": "卵" }))).await;

    // トークンなしでは消せない
    let (status, _) = send_as(&app, None, Method::DELETE, "/api/household", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    // 参加している端末なら誰でも消せる
    let (status, _) = send_as(&app, Some(&member), Method::DELETE, "/api/household", None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);

    // 全端末のトークンが無効になり、招待コードでも参加できない
    for t in [&owner, &member] {
        let (status, _) = send_as(&app, Some(t), Method::GET, "/api/items", None).await;
        assert_eq!(status, StatusCode::UNAUTHORIZED);
    }
    let (status, _) =
        send_as(&app, None, Method::POST, "/api/households/join", Some(json!({ "invite_code": code }))).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    let (status, _) = send_as(&app, Some(&owner), Method::DELETE, "/api/household", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    let (status, items) = send_as(&app, Some(&other), Method::GET, "/api/items", None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(items.as_array().unwrap().len(), 1);
}

/// 接続元 IP を指定して招待コードで参加を試す
async fn join_from(app: &Router, ip: [u8; 4], code: &str) -> (StatusCode, Option<String>, Value) {
    join_via(app, ip, None, code).await
}

/// 接続元 IP と、プロキシが付ける X-Forwarded-For を指定して参加を試す
async fn join_via(
    app: &Router,
    ip: [u8; 4],
    forwarded_for: Option<&str>,
    code: &str,
) -> (StatusCode, Option<String>, Value) {
    use axum::extract::ConnectInfo;
    let mut req = Request::builder().method(Method::POST).uri("/api/households/join");
    // 「|」で区切ると、ヘッダーを複数に分けて送る
    for v in forwarded_for.into_iter().flat_map(|v| v.split('|')) {
        req = req.header("x-forwarded-for", v);
    }
    let req = req
        .header("content-type", "application/json")
        .extension(ConnectInfo(std::net::SocketAddr::from((ip, 50000))))
        .body(Body::from(json!({ "invite_code": code }).to_string()))
        .unwrap();
    let res = app.clone().oneshot(req).await.unwrap();
    let status = res.status();
    let retry = res
        .headers()
        .get("retry-after")
        .map(|v| v.to_str().unwrap().to_string());
    let bytes = res.into_body().collect().await.unwrap().to_bytes();
    (status, retry, serde_json::from_slice(&bytes).unwrap())
}

#[tokio::test]
async fn invite_code_brute_force_is_rate_limited_per_ip() {
    let app = bare_app().await;
    let (_, created) = send_as(&app, None, Method::POST, "/api/households", Some(json!({ "name": "森家" }))).await;
    let code = created["household"]["invite_code"].as_str().unwrap().to_string();
    let attacker = [203, 0, 113, 7];

    // 既定は 15 分で 5 回まで間違えられる
    for i in 0..5 {
        let (status, _, body) = join_from(&app, attacker, &format!("ZZZZ-ZZZ{i}")).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{i} 回目");
        assert_eq!(body["error"], "招待コードが正しくありません");
    }

    // 6 回目以降は、正しいコードでも 429
    let (status, retry, body) = join_from(&app, attacker, &code).await;
    assert_eq!(status, StatusCode::TOO_MANY_REQUESTS);
    let retry: u64 = retry.expect("Retry-After ヘッダー").parse().unwrap();
    assert!(retry > 0 && retry <= 15 * 60, "{retry}");
    assert!(body["error"].as_str().unwrap().contains("分ほど待って"), "{body}");

    // 別の IP の家族は普通に参加できる
    let (status, _, joined) = join_from(&app, [198, 51, 100, 1], &code).await;
    assert_eq!(status, StatusCode::OK);
    assert!(joined["token"].is_string());
}

/// F-002：同じ機械のプロキシ（tailscale serve）越しでも、端末ごとに数える
#[tokio::test]
async fn rate_limit_counts_each_device_behind_local_proxy() {
    let app = bare_app().await;
    let (_, created) = send_as(&app, None, Method::POST, "/api/households", Some(json!({ "name": "森家" }))).await;
    let code = created["household"]["invite_code"].as_str().unwrap().to_string();
    let proxy = [127, 0, 0, 1];

    for _ in 0..5 {
        assert_eq!(join_via(&app, proxy, Some("100.64.0.1"), "ZZZZ-ZZZZ").await.0, StatusCode::BAD_REQUEST);
    }
    assert_eq!(join_via(&app, proxy, Some("100.64.0.1"), &code).await.0, StatusCode::TOO_MANY_REQUESTS);
    // 前に偽の値を足しても、プロキシが書いた最後の値で数える
    assert_eq!(
        join_via(&app, proxy, Some("1.2.3.4, 100.64.0.1"), &code).await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
    // ヘッダーが複数あれば、最後のヘッダーで数える
    assert_eq!(
        join_via(&app, proxy, Some("1.2.3.4|100.64.0.1"), &code).await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
    assert_eq!(join_via(&app, proxy, Some("100.64.0.1|100.64.0.2"), &code).await.0, StatusCode::OK);
    // 家族のほかの端末は参加できる
    assert_eq!(join_via(&app, proxy, Some("100.64.0.2"), &code).await.0, StatusCode::OK);
    assert_eq!(join_via(&app, proxy, Some("fd7a:115c:a1e0::2"), &code).await.0, StatusCode::OK);
    // 読めない値（ポート付きなど）は、プロキシの IP として数える
    assert_eq!(join_via(&app, proxy, Some("100.64.0.1:50000"), &code).await.0, StatusCode::OK);
    assert_eq!(join_via(&app, proxy, Some("unknown"), &code).await.0, StatusCode::OK);
}

/// 外から直接つないできた相手の X-Forwarded-For は信用しない（変えながら試しても数える）
#[tokio::test]
async fn rate_limit_ignores_forwarded_for_from_remote_peers() {
    let app = bare_app().await;
    let attacker = [203, 0, 113, 7];
    for i in 0..5 {
        let fake = format!("10.0.0.{i}");
        assert_eq!(join_via(&app, attacker, Some(&fake), "ZZZZ-ZZZZ").await.0, StatusCode::BAD_REQUEST);
    }
    assert_eq!(
        join_via(&app, attacker, Some("10.0.0.99"), "ZZZZ-ZZZZ").await.0,
        StatusCode::TOO_MANY_REQUESTS
    );
}

#[tokio::test]
async fn successful_join_resets_ip_failures() {
    let app = bare_app().await;
    let (_, created) = send_as(&app, None, Method::POST, "/api/households", Some(json!({ "name": "森家" }))).await;
    let code = created["household"]["invite_code"].as_str().unwrap().to_string();
    let home = [192, 168, 1, 10];

    // 打ち間違い 4 回 → 正しく参加 → また 4 回間違えてもまだ大丈夫
    for _ in 0..4 {
        assert_eq!(join_from(&app, home, "ZZZZ-ZZZZ").await.0, StatusCode::BAD_REQUEST);
    }
    assert_eq!(join_from(&app, home, &code).await.0, StatusCode::OK);
    for _ in 0..4 {
        assert_eq!(join_from(&app, home, "ZZZZ-ZZZZ").await.0, StatusCode::BAD_REQUEST);
    }
    assert_eq!(join_from(&app, home, &code).await.0, StatusCode::OK);
}

/// CORS のプリフライトを送り、返ってきた Access-Control-Allow-Origin を返す
async fn preflight(app: &Router, origin: &str) -> Option<String> {
    let req = Request::builder()
        .method(Method::OPTIONS)
        .uri("/api/items")
        .header("origin", origin)
        .header("access-control-request-method", "DELETE")
        .header("access-control-request-headers", "authorization")
        .body(Body::empty())
        .unwrap();
    let res = app.clone().oneshot(req).await.unwrap();
    res.headers()
        .get("access-control-allow-origin")
        .map(|v| v.to_str().unwrap().to_string())
}

#[tokio::test]
async fn cors_allows_only_listed_origins_in_production_config() {
    let pool = fridgestock_backend::connect("sqlite::memory:", 1).await.unwrap();
    let cors = fridgestock_backend::CorsPolicy::from_config(Some("https://app.example.com"), true).unwrap();
    let app = fridgestock_backend::app_with_config(pool, Default::default(), &cors);

    assert_eq!(preflight(&app, "https://app.example.com").await.as_deref(), Some("https://app.example.com"));
    assert_eq!(preflight(&app, "https://evil.example.com").await, None);
    assert_eq!(preflight(&app, "http://localhost:5173").await, None);
}

#[tokio::test]
async fn cors_allows_any_origin_in_dev() {
    let app = bare_app().await;
    assert_eq!(preflight(&app, "http://localhost:5173").await.as_deref(), Some("*"));
}

#[tokio::test]
async fn serves_web_app_files_next_to_the_api() {
    let dir = std::env::temp_dir().join(format!("fs-static-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("index.html"), "<!doctype html><title>FridgeStock</title>").unwrap();
    std::fs::write(dir.join("main.js"), "console.log(1)").unwrap();
    let app = fridgestock_backend::with_static_files(bare_app().await, &dir);

    let get = |uri: &'static str| {
        let app = app.clone();
        async move {
            let res = app.oneshot(Request::get(uri).body(Body::empty()).unwrap()).await.unwrap();
            let status = res.status();
            let cache = res.headers().get("cache-control").map(|v| v.to_str().unwrap().to_string());
            let body = res.into_body().collect().await.unwrap().to_bytes();
            (status, cache, String::from_utf8_lossy(&body).to_string())
        }
    };
    let (status, cache, body) = get("/").await;
    assert_eq!(status, StatusCode::OK);
    assert!(body.contains("FridgeStock"));
    assert_eq!(cache.as_deref(), Some("no-cache"));
    let (_, _, body) = get("/main.js").await;
    assert_eq!(body, "console.log(1)");
    // 知らないパスは index.html（アプリ側の画面遷移用）
    let (status, _, body) = get("/some/page").await;
    assert_eq!(status, StatusCode::OK);
    assert!(body.contains("FridgeStock"));
    // API はそのまま
    let (status, _, body) = get("/health").await;
    assert_eq!(status, StatusCode::OK);
    assert!(body.contains("ok"));
    let (status, _, _) = get("/api/items").await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    std::fs::remove_dir_all(&dir).unwrap();
}

/// 家族を作り、2台目の端末として参加して (1台目, 2台目) のトークンを返す
async fn household_with_two_devices(app: &Router) -> (String, String) {
    let (_, created) = send_as(app, None, Method::POST, "/api/households", Some(json!({ "name": "森家" }))).await;
    let owner = created["token"].as_str().unwrap().to_string();
    let code = created["household"]["invite_code"].as_str().unwrap().to_string();
    let (_, joined) =
        send_as(app, None, Method::POST, "/api/households/join", Some(json!({ "invite_code": code }))).await;
    (owner, joined["token"].as_str().unwrap().to_string())
}

#[tokio::test]
async fn quick_adds_are_shared_within_household() {
    let app = bare_app().await;
    let (shopper, cook) = household_with_two_devices(&app).await;
    let milk = json!({ "name": "牛乳", "category": "dairy", "quantity": 1, "unit": "本", "location": "fridge", "expiry_days": 7 });

    // 買い出し担当が2回、料理担当が1回追加する
    let (status, first) = send_as(&app, Some(&shopper), Method::POST, "/api/quick-adds", Some(milk.clone())).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(first["count"], 1);
    send_as(&app, Some(&shopper), Method::POST, "/api/quick-adds", Some(milk.clone())).await;
    let (_, eggs) = send_as(
        &app,
        Some(&cook),
        Method::POST,
        "/api/quick-adds",
        Some(json!({ "name": " 卵 ", "quantity": 10, "unit": "個" })),
    )
    .await;
    assert_eq!(eggs["name"], "卵");
    assert_eq!(eggs["location"], "fridge");
    assert_eq!(eggs["expiry_days"], Value::Null);

    // 料理担当の端末にも、買い出し担当の物が回数の多い順に出る
    let (status, list) = send_as(&app, Some(&cook), Method::GET, "/api/quick-adds", None).await;
    assert_eq!(status, StatusCode::OK);
    let names: Vec<_> = list.as_array().unwrap().iter().map(|t| t["name"].as_str().unwrap()).collect();
    assert_eq!(names, ["牛乳", "卵"]);
    assert_eq!(list[0]["count"], 2);
    assert_eq!(list[0]["expiry_days"], 7);

    // 大文字小文字・前後の空白は同じ物として数える
    send_as(&app, Some(&cook), Method::POST, "/api/quick-adds", Some(json!({ "name": "Coke" }))).await;
    let (_, coke) = send_as(&app, Some(&cook), Method::POST, "/api/quick-adds", Some(json!({ "name": " coke" }))).await;
    assert_eq!(coke["count"], 2);
    assert_eq!(coke["name"], "coke", "名前の表記は最後に追加したもの");

    // ほかの家族からは見えない・消せない
    let other = new_household(&app, "別の家").await;
    let (_, list) = send_as(&app, Some(&other), Method::GET, "/api/quick-adds", None).await;
    assert_eq!(list, json!([]));
    let (status, _) =
        send_as(&app, Some(&other), Method::DELETE, "/api/quick-adds?name=%E7%89%9B%E4%B9%B3", None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);
    let (_, list) = send_as(&app, Some(&shopper), Method::GET, "/api/quick-adds", None).await;
    assert_eq!(list.as_array().unwrap().len(), 3);

    // トークンなしは 401
    let (status, _) = send_as(&app, None, Method::GET, "/api/quick-adds", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn quick_add_undo_forget_and_validation() {
    let app = test_app().await;
    let (_, first) = send(&app, Method::POST, "/api/quick-adds", Some(json!({ "name": "豆腐", "unit": "丁" }))).await;
    send(&app, Method::POST, "/api/quick-adds", Some(json!({ "name": "豆腐", "quantity": 3, "unit": "丁" }))).await;

    // 「取り消す」：前の状態をそのまま置く
    let (status, restored) = send(&app, Method::POST, "/api/quick-adds/restore", Some(first.clone())).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(restored, first);
    let (_, list) = send(&app, Method::GET, "/api/quick-adds", None).await;
    assert_eq!(list[0]["count"], 1);
    assert_eq!(list[0]["quantity"], 1.0);

    // 候補から外す（名前の大文字小文字・空白は問わない。ない物でも成功）
    let (status, _) = send(&app, Method::DELETE, "/api/quick-adds?name=%20%E8%B1%86%E8%85%90", None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);
    let (_, list) = send(&app, Method::GET, "/api/quick-adds", None).await;
    assert_eq!(list, json!([]));
    let (status, _) = send(&app, Method::DELETE, "/api/quick-adds?name=x", None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);

    // おかしな値は 400、期限切れの日数は覚えない
    for bad in [
        json!({ "name": " " }),
        json!({ "name": "a".repeat(101) }),
        json!({ "name": "牛乳", "quantity": 0 }),
        json!({ "name": "牛乳", "quantity": -1 }),
        json!({ "name": "牛乳", "unit": "u".repeat(21) }),
        json!({ "name": "牛乳", "location": "garage" }),
    ] {
        let (status, body) = send(&app, Method::POST, "/api/quick-adds", Some(bad.clone())).await;
        assert!(status.is_client_error(), "{bad} → {status}");
        assert!(body["error"].is_string());
    }
    let (_, t) = send(&app, Method::POST, "/api/quick-adds", Some(json!({ "name": "牛乳", "expiry_days": -3 }))).await;
    assert_eq!(t["expiry_days"], Value::Null);
}

#[tokio::test]
async fn quick_add_import_merges_device_history() {
    let app = bare_app().await;
    let (shopper, cook) = household_with_two_devices(&app).await;
    send_as(&app, Some(&shopper), Method::POST, "/api/quick-adds", Some(json!({ "name": "牛乳", "unit": "本" }))).await;

    // 料理担当の端末に残っていた履歴を合流させる
    let history = json!({ "items": [
        { "name": "牛乳", "category": "dairy", "quantity": 2, "unit": "本", "location": "fridge",
          "expiry_days": 5, "count": 3, "last_used": "2026-12-01T10:00:00Z" },
        { "name": "納豆", "category": "other", "quantity": 3, "unit": "パック", "location": "fridge",
          "expiry_days": null, "count": 2, "last_used": "2026-12-02T10:00:00Z" },
        { "name": "未来", "category": "other", "quantity": 1, "unit": "個", "location": "pantry",
          "expiry_days": null, "count": 1, "last_used": "2999-01-01T00:00:00Z" },
        { "name": " ", "category": "other", "quantity": 1, "unit": "個", "location": "fridge",
          "expiry_days": null, "count": 1, "last_used": "2026-12-02T10:00:00Z" }
    ]});
    let (status, list) = send_as(&app, Some(&cook), Method::POST, "/api/quick-adds/import", Some(history)).await;
    assert_eq!(status, StatusCode::OK);
    let names: Vec<_> = list.as_array().unwrap().iter().map(|t| t["name"].as_str().unwrap()).collect();
    assert_eq!(names, ["牛乳", "納豆", "未来"]);
    // 回数は足し、内容は最後に使ったほう（サーバーにあった今日の分）
    assert_eq!(list[0]["count"], 4);
    assert_eq!(list[0]["quantity"], 1.0);
    // 未来の日時はいまに直す
    let future = list[2]["last_used"].as_str().unwrap();
    assert!(future < "2999", "{future}");

    // 買い出し担当の端末にも出る
    let (_, shared) = send_as(&app, Some(&shopper), Method::GET, "/api/quick-adds", None).await;
    assert_eq!(shared, list);

    // 送りすぎは 400
    let many: Vec<_> = (0..201)
        .map(|i| json!({ "name": format!("物{i}"), "category": "other", "quantity": 1, "unit": "個",
                         "location": "fridge", "expiry_days": null, "count": 1, "last_used": "2026-12-01T00:00:00Z" }))
        .collect();
    let (status, _) =
        send_as(&app, Some(&cook), Method::POST, "/api/quick-adds/import", Some(json!({ "items": many }))).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn quick_adds_keep_at_most_100_and_vanish_with_household() {
    let app = test_app().await;
    let items: Vec<_> = (0..150)
        .map(|i| json!({ "name": format!("物{i:03}"), "category": "other", "quantity": 1, "unit": "個",
                         "location": "fridge", "expiry_days": null, "count": 1,
                         "last_used": format!("2026-11-{:02}T{:02}:{:02}:00Z", 1 + i / 60, (i / 60) % 24, i % 60) }))
        .collect();
    send(&app, Method::POST, "/api/quick-adds/import", Some(json!({ "items": items[..100].to_vec() }))).await;
    let (_, list) = send(&app, Method::POST, "/api/quick-adds/import", Some(json!({ "items": items[100..].to_vec() }))).await;
    let names: Vec<_> = list.as_array().unwrap().iter().map(|t| t["name"].as_str().unwrap().to_string()).collect();
    assert_eq!(names.len(), 100);
    // 古く使っていない物（物000〜物049）から忘れる
    assert!(!names.contains(&"物049".to_string()));
    assert!(names.contains(&"物050".to_string()));

    let (status, _) = send(&app, Method::DELETE, "/api/household", None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);
}

#[tokio::test]
async fn discard_is_counted_separately_from_consume() {
    let app = bare_app().await;
    let (a, b) = household_with_two_devices(&app).await;
    let (_, milk) = send_as(
        &app,
        Some(&a),
        Method::POST,
        "/api/items",
        Some(json!({ "name": "牛乳", "quantity": 2, "unit": "本", "category": "dairy", "expiry_date": days_from_today(-1) })),
    )
    .await;
    let milk_id = milk["id"].as_str().unwrap().to_string();
    let (_, tofu) = send_as(&app, Some(&a), Method::POST, "/api/items", Some(json!({ "name": "豆腐", "quantity": 1 }))).await;
    let tofu_id = tofu["id"].as_str().unwrap().to_string();
    let (_, egg) = send_as(&app, Some(&a), Method::POST, "/api/items", Some(json!({ "name": "卵", "quantity": 1 }))).await;
    let egg_id = egg["id"].as_str().unwrap().to_string();

    // 量を指定すると減らすだけ
    let (status, out) =
        send_as(&app, Some(&b), Method::POST, &format!("/api/items/{milk_id}/discard"), Some(json!({ "amount": 1 }))).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(out["item"]["quantity"], 1.0);
    assert_eq!(out["discard"]["name"], "牛乳");
    assert_eq!(out["discard"]["quantity"], 1.0);
    assert_eq!(out["discard"]["unit"], "本");
    assert_eq!(out["discard"]["expiry_date"], days_from_today(-1));

    // 省略すると残り全部を捨て、在庫から消える
    let (status, out) =
        send_as(&app, Some(&a), Method::POST, &format!("/api/items/{milk_id}/discard"), Some(json!({}))).await;
    assert_eq!(status, StatusCode::OK);
    assert!(out["item"].is_null());
    assert_eq!(out["discard"]["quantity"], 1.0);
    let (status, _) = send_as(&app, Some(&a), Method::GET, &format!("/api/items/{milk_id}"), None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);

    // 豆腐は捨てて、取り消す（記録だけ消す。在庫の戻しはアプリ）
    let (_, out) = send_as(&app, Some(&a), Method::POST, &format!("/api/items/{tofu_id}/discard"), Some(json!({}))).await;
    let tofu_discard = out["discard"]["id"].as_str().unwrap().to_string();
    let (status, _) = send_as(&app, Some(&b), Method::DELETE, &format!("/api/discards/{tofu_discard}"), None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);
    let (status, _) = send_as(&app, Some(&b), Method::DELETE, &format!("/api/discards/{tofu_discard}"), None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);

    // 使い切ったのは数えない
    let (status, _) =
        send_as(&app, Some(&a), Method::POST, &format!("/api/items/{egg_id}/consume"), Some(json!({ "amount": 1 }))).await;
    assert_eq!(status, StatusCode::NO_CONTENT);

    let (status, sum) = send_as(&app, Some(&b), Method::GET, "/api/discards/summary", None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(sum["days"], 30);
    assert_eq!(sum["count"], 2);
    let top = sum["top"].as_array().unwrap();
    assert_eq!(top.len(), 1);
    assert_eq!(top[0]["name"], "牛乳");
    assert_eq!(top[0]["times"], 2);
    assert_eq!(top[0]["quantity"], 2.0);
    assert_eq!(top[0]["unit"], "本");
    assert!(top[0]["last_discarded_at"].as_str().is_some());

    // おかしな量は 400、ない在庫は 404
    let (status, _) =
        send_as(&app, Some(&a), Method::POST, "/api/items/nope/discard", Some(json!({}))).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    let (_, n) = send_as(&app, Some(&a), Method::POST, "/api/items", Some(json!({ "name": "納豆" }))).await;
    let natto = n["id"].as_str().unwrap().to_string();
    let (status, _) =
        send_as(&app, Some(&a), Method::POST, &format!("/api/items/{natto}/discard"), Some(json!({ "amount": -1 }))).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn discards_are_isolated_and_vanish_with_household() {
    let app = bare_app().await;
    let mine = new_household(&app, "うち").await;
    let other = new_household(&app, "よそ").await;
    let (_, item) = send_as(&app, Some(&mine), Method::POST, "/api/items", Some(json!({ "name": "キャベツ" }))).await;
    let id = item["id"].as_str().unwrap().to_string();

    // よその家族の在庫は捨てられない
    let (status, _) = send_as(&app, Some(&other), Method::POST, &format!("/api/items/{id}/discard"), Some(json!({}))).await;
    assert_eq!(status, StatusCode::NOT_FOUND);

    let (_, out) = send_as(&app, Some(&mine), Method::POST, &format!("/api/items/{id}/discard"), Some(json!({}))).await;
    let discard_id = out["discard"]["id"].as_str().unwrap().to_string();

    // よその家族からは見えず、消せない
    let (_, sum) = send_as(&app, Some(&other), Method::GET, "/api/discards/summary", None).await;
    assert_eq!(sum["count"], 0);
    let (status, _) = send_as(&app, Some(&other), Method::DELETE, &format!("/api/discards/{discard_id}"), None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    // トークンなしは 401
    let (status, _) = send_as(&app, None, Method::GET, "/api/discards/summary", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    let (_, sum) = send_as(&app, Some(&mine), Method::GET, "/api/discards/summary?days=7", None).await;
    assert_eq!(sum["days"], 7);
    assert_eq!(sum["count"], 1);

    // 家族を消すと記録も消える（作り直した家族に残らない）
    let (status, _) = send_as(&app, Some(&mine), Method::DELETE, "/api/household", None).await;
    assert_eq!(status, StatusCode::NO_CONTENT);
    let (status, _) = send_as(&app, Some(&other), Method::DELETE, &format!("/api/discards/{discard_id}"), None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn discard_summary_returns_amounts_and_honors_limit() {
    let app = bare_app().await;
    let hh = new_household(&app, "うち").await;
    // 卵を 2 回（4個・2個）、パンは単位違いで 2 回、ほか 6 品を 1 回ずつ捨てる
    async fn discard(app: &Router, hh: &str, name: &str, quantity: f64, unit: &str) {
        let (_, item) = send_as(
            app,
            Some(hh),
            Method::POST,
            "/api/items",
            Some(json!({ "name": name, "quantity": quantity, "unit": unit })),
        )
        .await;
        let id = item["id"].as_str().unwrap().to_string();
        let (status, _) = send_as(app, Some(hh), Method::POST, &format!("/api/items/{id}/discard"), Some(json!({}))).await;
        assert_eq!(status, StatusCode::OK);
    }
    discard(&app, &hh, "卵", 4.0, "個").await;
    discard(&app, &hh, "卵", 2.0, "個").await;
    discard(&app, &hh, "パン", 1.0, "袋").await;
    discard(&app, &hh, "パン", 2.0, "枚").await;
    for name in ["A", "B", "C", "D", "E", "F"] {
        discard(&app, &hh, name, 1.0, "個").await;
    }

    // 既定は 5 件
    let (_, sum) = send_as(&app, Some(&hh), Method::GET, "/api/discards/summary", None).await;
    assert_eq!(sum["count"], 10);
    assert_eq!(sum["top"].as_array().unwrap().len(), 5);

    let (status, sum) = send_as(&app, Some(&hh), Method::GET, "/api/discards/summary?limit=100", None).await;
    assert_eq!(status, StatusCode::OK);
    let top = sum["top"].as_array().unwrap();
    assert_eq!(top.len(), 8);
    let egg = top.iter().find(|t| t["name"] == "卵").unwrap();
    assert_eq!(egg["times"], 2);
    assert_eq!(egg["quantity"], 6.0);
    assert_eq!(egg["unit"], "個");
    // 単位がそろわないと量は足せない
    let bread = top.iter().find(|t| t["name"] == "パン").unwrap();
    assert_eq!(bread["times"], 2);
    assert!(bread["quantity"].is_null());

    // 上限を超える件数は 100 件に丸める（エラーにしない）
    let (status, _) = send_as(&app, Some(&hh), Method::GET, "/api/discards/summary?limit=100000", None).await;
    assert_eq!(status, StatusCode::OK);
}

/// この 7 日の記録（F-024）。日時を過去にずらして確かめるため、DB を直接書き換える
#[tokio::test]
async fn activity_counts_days_and_additions_from_existing_records() {
    let pool = fridgestock_backend::connect("sqlite::memory:", 1).await.expect("db");
    let app = fridgestock_backend::app(pool.clone());
    let mine = new_household(&app, "うち").await;
    let other = new_household(&app, "よそ").await;

    let get = async |token: &str, query: &str| {
        let (status, body) = send_as(&app, Some(token), Method::GET, &format!("/api/activity{query}"), None).await;
        assert_eq!(status, StatusCode::OK);
        body
    };
    // d 日前のサーバー時刻の正午
    let noon = |d: i64| {
        (Local::now().date_naive() - Duration::days(d))
            .and_hms_opt(12, 0, 0)
            .unwrap()
            .and_local_timezone(Local)
            .earliest()
            .unwrap()
            .to_utc()
    };

    // 何もないうちは、日も数も空
    let a = get(&mine, "").await;
    assert_eq!(a["days"], 7);
    assert_eq!(a["today"], days_from_today(0));
    assert_eq!(a["active_days"], json!([]));
    assert_eq!((a["added"].as_i64(), a["discarded"].as_i64()), (Some(0), Some(0)));

    // よく買う物：牛乳は 6 日前（期間の最初の日）、卵は 7 日前（期間の外）
    for (name, d) in [("牛乳", 6), ("卵", 7)] {
        send_as(&app, Some(&mine), Method::POST, "/api/quick-adds", Some(json!({ "name": name }))).await;
        sqlx::query("UPDATE quick_adds SET last_used = ? WHERE name = ?").bind(noon(d)).bind(name).execute(&pool).await.unwrap();
    }
    // 在庫：卵は「使った」の取り消しで今日作り直された物（追加に数えない）。Butter は PC で 3 日前に足した物（数える）
    for (name, d) in [("卵", 0), ("Butter", 3), ("米", 30)] {
        send_as(&app, Some(&mine), Method::POST, "/api/items", Some(json!({ "name": name }))).await;
        sqlx::query("UPDATE items SET created_at = ?, updated_at = ? WHERE name = ?")
            .bind(noon(d)).bind(noon(d)).bind(name).execute(&pool).await.unwrap();
    }
    // 捨てた物：1 日前（この 7 日）・7 日前と 13 日前（その前の 7 日）・14 日前（どちらでもない）
    for d in [1, 7, 13, 14] {
        let (_, item) = send_as(&app, Some(&mine), Method::POST, "/api/items", Some(json!({ "name": "豆腐" }))).await;
        let id = item["id"].as_str().unwrap();
        let (_, out) = send_as(&app, Some(&mine), Method::POST, &format!("/api/items/{id}/discard"), Some(json!({}))).await;
        sqlx::query("UPDATE discards SET discarded_at = ? WHERE id = ?")
            .bind(noon(d)).bind(out["discard"]["id"].as_str().unwrap()).execute(&pool).await.unwrap();
    }

    let a = get(&mine, "").await;
    assert_eq!(a["added"], 2, "牛乳と Butter");
    assert_eq!(a["discarded"], 1);
    assert_eq!(a["discarded_before"], 2);
    let days: Vec<String> = [-6, -3, -1, 0].map(days_from_today).to_vec();
    assert_eq!(a["active_days"], json!(days));

    // 日数の上限・下限は丸める
    assert_eq!(get(&mine, "?days=9999").await["days"], 31);
    assert_eq!(get(&mine, "?days=0").await["days"], 1);

    // よその家族には見えない。トークンなしは 401
    assert_eq!(get(&other, "").await["active_days"], json!([]));
    let (status, _) = send_as(&app, None, Method::GET, "/api/activity", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
}
