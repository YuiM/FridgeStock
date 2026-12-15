//! 家族（世帯）と端末トークン。
//!
//! - 家族を作ると招待コードが発行され、作った端末にトークンが渡る
//! - 家族は招待コードで参加し、その端末にもトークンが渡る
//! - API は `Authorization: Bearer <token>` で家族を特定し、その家族の在庫だけ扱う

use axum::{extract::FromRequestParts, http::request::Parts};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use sqlx::SqlitePool;
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::AppState;

/// 紛らわしい文字（0/O, 1/I/L）を除いた英数字
const CODE_ALPHABET: &[u8] = b"23456789ABCDEFGHJKMNPQRSTUVWXYZ";
const CODE_LEN: usize = 8;

#[derive(Debug, Clone, Serialize)]
pub struct Household {
    pub id: String,
    pub name: String,
    /// 表示用（XXXX-XXXX）
    pub invite_code: String,
    pub device_count: i64,
    pub created_at: DateTime<Utc>,
}

#[derive(sqlx::FromRow)]
struct HouseholdRow {
    id: String,
    name: String,
    invite_code: String,
    device_count: i64,
    created_at: DateTime<Utc>,
}

impl From<HouseholdRow> for Household {
    fn from(r: HouseholdRow) -> Self {
        Household {
            id: r.id,
            name: r.name,
            invite_code: format_code(&r.invite_code),
            device_count: r.device_count,
            created_at: r.created_at,
        }
    }
}

/// 家族の作成・参加の結果。`token` はこの時だけ返す。
#[derive(Debug, Serialize)]
pub struct Session {
    pub household: Household,
    pub token: String,
}

#[derive(Debug, Deserialize)]
pub struct CreateHousehold {
    pub name: String,
}

#[derive(Debug, Deserialize)]
pub struct JoinHousehold {
    pub invite_code: String,
}

/// リクエストの Bearer トークンから特定した家族
#[derive(Debug, Clone)]
pub struct CurrentHousehold {
    pub id: String,
    token_hash: String,
}

impl FromRequestParts<AppState> for CurrentHousehold {
    type Rejection = AppError;

    async fn from_request_parts(parts: &mut Parts, state: &AppState) -> Result<Self, Self::Rejection> {
        let token = parts
            .headers
            .get(axum::http::header::AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.strip_prefix("Bearer "))
            .map(str::trim)
            .filter(|t| !t.is_empty())
            .ok_or(AppError::Unauthorized)?;
        let token_hash = hash_token(token);
        let household_id: Option<String> =
            sqlx::query_scalar("SELECT household_id FROM device_tokens WHERE token_hash = ?")
                .bind(&token_hash)
                .fetch_optional(&state.pool)
                .await?;
        let id = household_id.ok_or(AppError::Unauthorized)?;
        Ok(CurrentHousehold { id, token_hash })
    }
}

pub async fn create(pool: &SqlitePool, input: CreateHousehold) -> AppResult<Session> {
    let name = input.name.trim();
    if name.is_empty() {
        return Err(AppError::BadRequest("家族の名前を入力してください".into()));
    }
    if name.chars().count() > 50 {
        return Err(AppError::BadRequest("家族の名前は50文字以内にしてください".into()));
    }
    let id = Uuid::new_v4().to_string();
    // 招待コードの衝突は事実上起きないが、念のため数回まで作り直す
    for _ in 0..5 {
        let result = sqlx::query(
            "INSERT INTO households (id, name, invite_code, created_at) VALUES (?, ?, ?, ?)",
        )
        .bind(&id)
        .bind(name)
        .bind(generate_code())
        .bind(Utc::now())
        .execute(pool)
        .await;
        match result {
            Ok(_) => return issue_session(pool, &id).await,
            Err(sqlx::Error::Database(e)) if e.is_unique_violation() => continue,
            Err(e) => return Err(e.into()),
        }
    }
    Err(AppError::BadRequest("招待コードの発行に失敗しました。もう一度お試しください".into()))
}

pub async fn join(pool: &SqlitePool, input: JoinHousehold) -> AppResult<Session> {
    let code = normalize_code(&input.invite_code);
    if code.is_empty() {
        return Err(AppError::BadRequest("招待コードを入力してください".into()));
    }
    let id: Option<String> = sqlx::query_scalar("SELECT id FROM households WHERE invite_code = ?")
        .bind(&code)
        .fetch_optional(pool)
        .await?;
    let id = id.ok_or(AppError::InvalidInviteCode)?;
    issue_session(pool, &id).await
}

pub async fn get(pool: &SqlitePool, id: &str) -> AppResult<Household> {
    sqlx::query_as::<_, HouseholdRow>(
        "SELECT h.id, h.name, h.invite_code, h.created_at,
                (SELECT COUNT(*) FROM device_tokens t WHERE t.household_id = h.id) AS device_count
         FROM households h WHERE h.id = ?",
    )
    .bind(id)
    .fetch_optional(pool)
    .await?
    .map(Household::from)
    .ok_or(AppError::Unauthorized)
}

/// 招待コードを作り直す（古いコードでは参加できなくなる。参加済みの端末はそのまま）
pub async fn regenerate_code(pool: &SqlitePool, id: &str) -> AppResult<Household> {
    for _ in 0..5 {
        let result = sqlx::query("UPDATE households SET invite_code = ? WHERE id = ?")
            .bind(generate_code())
            .bind(id)
            .execute(pool)
            .await;
        match result {
            Ok(_) => return get(pool, id).await,
            Err(sqlx::Error::Database(e)) if e.is_unique_violation() => continue,
            Err(e) => return Err(e.into()),
        }
    }
    Err(AppError::BadRequest("招待コードの発行に失敗しました。もう一度お試しください".into()))
}

/// この端末だけ家族から抜ける（トークンを無効化）
pub async fn leave(pool: &SqlitePool, current: &CurrentHousehold) -> AppResult<()> {
    sqlx::query("DELETE FROM device_tokens WHERE token_hash = ?")
        .bind(&current.token_hash)
        .execute(pool)
        .await?;
    Ok(())
}

/// 家族ごと削除する。在庫と、参加しているすべての端末のトークンも消える（元に戻せない）
pub async fn delete(pool: &SqlitePool, id: &str) -> AppResult<()> {
    let mut tx = pool.begin().await?;
    // 外部キーの ON DELETE CASCADE に頼らず明示的に消す（古い DB の items は household_id が後付け）
    sqlx::query("DELETE FROM items WHERE household_id = ?")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    sqlx::query("DELETE FROM device_tokens WHERE household_id = ?")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    sqlx::query("DELETE FROM discards WHERE household_id = ?")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    sqlx::query("DELETE FROM households WHERE id = ?")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    tracing::info!(household_id = id, "家族を削除しました");
    Ok(())
}

async fn issue_session(pool: &SqlitePool, household_id: &str) -> AppResult<Session> {
    let token = hex::encode(rand::random::<[u8; 32]>());
    sqlx::query("INSERT INTO device_tokens (token_hash, household_id, created_at) VALUES (?, ?, ?)")
        .bind(hash_token(&token))
        .bind(household_id)
        .bind(Utc::now())
        .execute(pool)
        .await?;
    Ok(Session {
        household: get(pool, household_id).await?,
        token,
    })
}

fn hash_token(token: &str) -> String {
    hex::encode(Sha256::digest(token.as_bytes()))
}

fn generate_code() -> String {
    (0..CODE_LEN)
        .map(|_| CODE_ALPHABET[rand::random_range(0..CODE_ALPHABET.len())] as char)
        .collect()
}

/// 入力ゆれを吸収: 小文字→大文字、ハイフン・空白を除去
pub fn normalize_code(input: &str) -> String {
    input
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .map(|c| c.to_ascii_uppercase())
        .collect()
}

/// ABCDEFGH → ABCD-EFGH
pub fn format_code(code: &str) -> String {
    if code.len() == CODE_LEN {
        format!("{}-{}", &code[..4], &code[4..])
    } else {
        code.to_string()
    }
}

/// 起動時に、移行で作られた「既存の在庫」家族の招待コードをログに出す
pub async fn log_legacy_household(pool: &SqlitePool) {
    if let Ok(Some(code)) =
        sqlx::query_scalar::<_, String>("SELECT invite_code FROM households WHERE id = 'legacy'")
            .fetch_optional(pool)
            .await
    {
        tracing::info!(
            "既存の在庫は家族「既存の在庫」にまとめてあります。招待コード {} で参加できます",
            format_code(&code)
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn code_format_and_normalize() {
        let code = generate_code();
        assert_eq!(code.len(), 8);
        assert!(code.bytes().all(|b| CODE_ALPHABET.contains(&b)));
        assert_eq!(format_code("ABCD2345"), "ABCD-2345");
        assert_eq!(normalize_code(" abcd-2345 "), "ABCD2345");
    }

    #[test]
    fn token_hash_is_stable_and_not_plain() {
        assert_eq!(hash_token("x"), hash_token("x"));
        assert_ne!(hash_token("x"), "x");
        assert_eq!(hash_token("x").len(), 64);
    }
}
