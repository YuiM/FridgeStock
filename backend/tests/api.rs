use axum::{
    body::Body,
    http::{Method, Request, StatusCode},
    Router,
};
use chrono::{Duration, Local};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use tower::ServiceExt;

async fn test_app() -> Router {
    // インメモリ DB は接続ごとに別物になるので接続数は 1
    let pool = fridgestock_backend::connect("sqlite::memory:", 1)
        .await
        .expect("db");
    fridgestock_backend::app(pool)
}

async fn send(app: &Router, method: Method, uri: &str, body: Option<Value>) -> (StatusCode, Value) {
    let mut req = Request::builder().method(method).uri(uri);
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
