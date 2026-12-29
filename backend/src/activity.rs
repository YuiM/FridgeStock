//! この N 日の記録（F-024 段階1）。家族が毎日使えているかを、家族自身が画面で見るための集計。
//! 新しく記録はせず、いまある日時（在庫・よく買う物・捨てた物）だけから数える。人や端末は区別しない。
//!
//! 使い切った物は在庫から消え、日時も上書きされるので、`active_days` は「少なくともこの日は記録があった」という数。

use std::collections::{BTreeSet, HashSet};

use chrono::{DateTime, Duration, Local, NaiveDate, Utc};
use serde::{Deserialize, Serialize};
use sqlx::SqlitePool;

use crate::error::AppResult;
use crate::quick_add::key_of;

pub const DEFAULT_DAYS: i64 = 7;
pub const MAX_DAYS: i64 = 31;

#[derive(Debug, Deserialize)]
pub struct ActivityQuery {
    pub days: Option<i64>,
}

#[derive(Debug, Serialize, PartialEq)]
pub struct Activity {
    /// 今日を含めて何日分か
    pub days: i64,
    /// 数えた最後の日（サーバーの今日）
    pub today: NaiveDate,
    /// 追加・変更・捨てた記録が残っている日（古い順）
    pub active_days: Vec<NaiveDate>,
    /// 追加した物の数（同じ名前は1つに数える）
    pub added: i64,
    /// 捨てた回数
    pub discarded: i64,
    /// その前の同じ日数で捨てた回数
    pub discarded_before: i64,
}

fn local_day(t: DateTime<Utc>) -> NaiveDate {
    t.with_timezone(&Local).date_naive()
}

pub async fn activity(pool: &SqlitePool, hh: &str, days: i64) -> AppResult<Activity> {
    let days = days.clamp(1, MAX_DAYS);
    let today = Local::now().date_naive();
    let first = today - Duration::days(days - 1);
    let before = first - Duration::days(days);
    let in_window = |t: DateTime<Utc>| (first..=today).contains(&local_day(t));
    // 日の境目はサーバーの時刻帯で決めるので、SQL では1日多めに読み、あとで日付で絞る
    let since = Utc::now() - Duration::days(days + 1);

    let items: Vec<(String, DateTime<Utc>, DateTime<Utc>)> =
        sqlx::query_as("SELECT name, created_at, updated_at FROM items WHERE household_id = ? AND updated_at >= ?")
            .bind(hh)
            .bind(since)
            .fetch_all(pool)
            .await?;
    let quick_adds: Vec<(String, DateTime<Utc>)> =
        sqlx::query_as("SELECT name_key, last_used FROM quick_adds WHERE household_id = ?")
            .bind(hh)
            .fetch_all(pool)
            .await?;
    let discards: Vec<(DateTime<Utc>,)> =
        sqlx::query_as("SELECT discarded_at FROM discards WHERE household_id = ? AND discarded_at >= ?")
            .bind(hh)
            .bind(since - Duration::days(days))
            .fetch_all(pool)
            .await?;

    // アプリの追加はすべて「よく買う物」に日時が残る。そこにない物（PC の管理画面で足した物など）だけ在庫の日時で数える。
    // 在庫の created_at は「使った」の取り消しでも新しくなるので、両方にある物は「よく買う物」のほうを信じる
    // （「よく買う物」に前からある名前を PC で足した分は数えられない。F-024 段階2）
    let known: HashSet<&str> = quick_adds.iter().map(|(key, _)| key.as_str()).collect();
    let mut added: HashSet<String> =
        quick_adds.iter().filter(|(_, t)| in_window(*t)).map(|(key, _)| key.clone()).collect();
    added.extend(
        items
            .iter()
            .filter(|(_, created, _)| in_window(*created))
            .map(|(name, _, _)| key_of(name))
            .filter(|key| !known.contains(key.as_str())),
    );

    let active_days: BTreeSet<NaiveDate> = items
        .iter()
        .flat_map(|(_, created, updated)| [*created, *updated])
        .chain(quick_adds.iter().map(|(_, t)| *t))
        .chain(discards.iter().map(|(t,)| *t))
        .filter(|t| in_window(*t))
        .map(local_day)
        .collect();

    Ok(Activity {
        days,
        today,
        active_days: active_days.into_iter().collect(),
        added: added.len() as i64,
        discarded: discards.iter().filter(|(t,)| in_window(*t)).count() as i64,
        discarded_before: discards.iter().filter(|(t,)| (before..first).contains(&local_day(*t))).count() as i64,
    })
}
