//! 招待コードの総当たり対策。
//!
//! 招待コードで参加する API への「失敗」を数え、多すぎたら一定時間受け付けない。
//! - IP ごと: 窓（既定 15 分）の中で `per_ip` 回失敗したら、その IP は窓が過ぎるまで 429
//! - 全体:   窓の中で全 IP 合計 `global` 回失敗したら、誰であっても 429（IP を変えながらの攻撃対策）
//!
//! 成功したらその IP の失敗記録は消す。記録はメモリ上だけ（再起動で消える。複数台構成なら Redis 等が必要）。

use std::collections::{HashMap, VecDeque};
use std::net::IpAddr;
use std::sync::Mutex;
use std::time::Duration;

use tokio::time::Instant;

#[derive(Debug, Clone, Copy)]
pub struct Limits {
    pub per_ip: usize,
    pub global: usize,
    pub window: Duration,
}

impl Default for Limits {
    fn default() -> Self {
        Limits {
            per_ip: 5,
            global: 200,
            window: Duration::from_secs(15 * 60),
        }
    }
}

/// 拒否したときに、あと何秒待てばよいか
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RetryAfter(pub u64);

#[derive(Debug)]
pub struct JoinLimiter {
    limits: Limits,
    state: Mutex<State>,
}

#[derive(Debug, Default)]
struct State {
    per_ip: HashMap<IpAddr, VecDeque<Instant>>,
    global: VecDeque<Instant>,
}

/// これより多くの IP を覚えていたら、古い記録を掃除する
const PRUNE_THRESHOLD: usize = 10_000;

impl JoinLimiter {
    pub fn new(limits: Limits) -> Self {
        JoinLimiter {
            limits,
            state: Mutex::new(State::default()),
        }
    }

    /// 試してよいか。だめなら待ち時間を返す。
    pub fn check(&self, ip: IpAddr) -> Result<(), RetryAfter> {
        let now = Instant::now();
        let mut state = self.state.lock().unwrap();
        let window = self.limits.window;
        expire(&mut state.global, now, window);
        if state.global.len() >= self.limits.global {
            return Err(retry_after(&state.global, now, window));
        }
        if let Some(failures) = state.per_ip.get_mut(&ip) {
            expire(failures, now, window);
            if failures.len() >= self.limits.per_ip {
                return Err(retry_after(failures, now, window));
            }
        }
        Ok(())
    }

    /// 間違ったコードだった
    pub fn record_failure(&self, ip: IpAddr) {
        let now = Instant::now();
        let mut state = self.state.lock().unwrap();
        state.global.push_back(now);
        state.per_ip.entry(ip).or_default().push_back(now);
        if state.per_ip.len() > PRUNE_THRESHOLD {
            let window = self.limits.window;
            state.per_ip.retain(|_, f| {
                expire(f, now, window);
                !f.is_empty()
            });
        }
    }

    /// 参加できた: その IP の失敗記録を消す（全体の記録は残す）
    pub fn record_success(&self, ip: IpAddr) {
        self.state.lock().unwrap().per_ip.remove(&ip);
    }
}

fn expire(failures: &mut VecDeque<Instant>, now: Instant, window: Duration) {
    while failures.front().is_some_and(|t| now.duration_since(*t) >= window) {
        failures.pop_front();
    }
}

/// 一番古い失敗が窓から外れるまでの秒数（最低 1 秒）
fn retry_after(failures: &VecDeque<Instant>, now: Instant, window: Duration) -> RetryAfter {
    let oldest = failures.front().copied().unwrap_or(now);
    let remaining = window.saturating_sub(now.duration_since(oldest));
    RetryAfter(remaining.as_secs_f64().ceil().max(1.0) as u64)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ip(n: u8) -> IpAddr {
        IpAddr::from([192, 168, 0, n])
    }

    fn limiter() -> JoinLimiter {
        JoinLimiter::new(Limits {
            per_ip: 3,
            global: 5,
            window: Duration::from_secs(60),
        })
    }

    #[tokio::test(start_paused = true)]
    async fn blocks_ip_after_too_many_failures_then_recovers() {
        let l = limiter();
        for _ in 0..3 {
            assert!(l.check(ip(1)).is_ok());
            l.record_failure(ip(1));
        }
        assert_eq!(l.check(ip(1)), Err(RetryAfter(60)));
        // 別の IP は影響なし
        assert!(l.check(ip(2)).is_ok());

        tokio::time::advance(Duration::from_secs(45)).await;
        assert_eq!(l.check(ip(1)), Err(RetryAfter(15)));
        tokio::time::advance(Duration::from_secs(15)).await;
        assert!(l.check(ip(1)).is_ok(), "窓が過ぎたら再び試せる");
    }

    #[tokio::test(start_paused = true)]
    async fn success_clears_ip_failures() {
        let l = limiter();
        l.record_failure(ip(1));
        l.record_failure(ip(1));
        l.record_success(ip(1));
        l.record_failure(ip(1));
        l.record_failure(ip(1));
        assert!(l.check(ip(1)).is_ok());
    }

    #[tokio::test(start_paused = true)]
    async fn global_limit_blocks_everyone() {
        let l = limiter();
        // IP を変えながら 1 回ずつ失敗
        for n in 0..5 {
            l.record_failure(ip(n));
        }
        assert!(l.check(ip(99)).is_err(), "初めての IP でも全体上限で止まる");
        tokio::time::advance(Duration::from_secs(60)).await;
        assert!(l.check(ip(99)).is_ok());
    }
}
