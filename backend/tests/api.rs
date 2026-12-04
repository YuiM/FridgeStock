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
    use axum::extract::ConnectInfo;
    let req = Request::builder()
        .method(Method::POST)
        .uri("/api/households/join")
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
