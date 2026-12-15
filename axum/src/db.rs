//! Connection pool, embedded migrations, and the demo reset/seed.
use crate::config::Config;
use anyhow::{Context, Result};
use argon2::password_hash::{PasswordHasher, SaltString};
use chrono::{Duration, TimeZone, Utc};
use sqlx::sqlite::{SqliteConnectOptions, SqliteJournalMode, SqlitePoolOptions};
use sqlx::{SqlitePool, migrate::Migrator};
use std::str::FromStr;

pub static MIGRATOR: Migrator = sqlx::migrate!();

pub async fn pool(config: &Config) -> Result<SqlitePool> {
    let options = SqliteConnectOptions::from_str(&format!("sqlite://{}", config.database_path))?
        .create_if_missing(true)
        .journal_mode(SqliteJournalMode::Wal)
        .busy_timeout(std::time::Duration::from_secs(5))
        .foreign_keys(true);
    Ok(SqlitePoolOptions::new().max_connections(8).connect_with(options).await?)
}

/// Copies the database aside (`VACUUM INTO`) when migrations are pending, then applies them.
pub async fn migrate(config: &Config) -> Result<()> {
    let pool = pool(config).await?;
    let applied: i64 = sqlx::query_scalar("SELECT count(*) FROM sqlite_master WHERE name = '_sqlx_migrations'")
        .fetch_one(&pool)
        .await?;
    if applied > 0 && !is_current(&pool).await? {
        let backup = format!("{}.pre-migrate-{}", config.database_path, Utc::now().timestamp());
        sqlx::query("VACUUM INTO ?").bind(&backup).execute(&pool).await?;
        println!("axum: backup written to {backup}");
    }
    MIGRATOR.run(&pool).await?;
    println!("axum: {} migrations applied", MIGRATOR.migrations.len());
    Ok(())
}

pub async fn is_current(pool: &SqlitePool) -> Result<bool> {
    let applied: Vec<i64> = sqlx::query_scalar("SELECT version FROM _sqlx_migrations WHERE success = 1")
        .fetch_all(pool)
        .await
        .unwrap_or_default();
    Ok(MIGRATOR.migrations.iter().all(|m| applied.contains(&m.version)))
}

pub fn hash_password(plain: &str) -> Result<String> {
    let salt = SaltString::encode_b64(&rand::random::<[u8; 16]>()).map_err(|e| anyhow::anyhow!("salt: {e}"))?;
    argon2::Argon2::default()
        .hash_password(plain.as_bytes(), &salt)
        .map(|h| h.to_string())
        .map_err(|e| anyhow::anyhow!("hash: {e}"))
}

pub fn now() -> String {
    Utc::now().format("%Y-%m-%dT%H:%M:%SZ").to_string()
}

/// Recreates the database from `seed.json` (demo data only; refused in production).
pub async fn reset(config: &Config) -> Result<()> {
    if config.production && std::env::var("WORKSHOP_ALLOW_RESET").as_deref() != Ok("1") {
        anyhow::bail!("reset refuses APP_ENV=production");
    }
    for suffix in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{}", config.database_path, suffix));
    }
    let pool = pool(config).await?;
    MIGRATOR.run(&pool).await?;

    let seed: serde_json::Value = serde_json::from_str(
        &std::fs::read_to_string(&config.seed_path).with_context(|| format!("reading {}", config.seed_path))?,
    )?;
    let digest = hash_password(seed["password"].as_str().unwrap_or("password"))?;
    let today = Utc::now().date_naive();
    let base = Utc.from_utc_datetime(&today.and_hms_opt(10, 0, 0).unwrap());
    let stamp = now();

    let mut tx = pool.begin().await?;
    for u in seed["users"].as_array().into_iter().flatten() {
        sqlx::query("INSERT INTO users (id, email, name, role, password_digest) VALUES (?, ?, ?, ?, ?)")
            .bind(u["id"].as_i64())
            .bind(u["email"].as_str())
            .bind(u["name"].as_str())
            .bind(u["role"].as_str())
            .bind(&digest)
            .execute(&mut *tx)
            .await?;
    }
    for w in seed["workshops"].as_array().into_iter().flatten() {
        let offset = w["starts_at"].as_str().unwrap_or("+0d");
        let days: i64 = offset.trim_start_matches(['+', '-']).trim_end_matches('d').parse()?;
        let days = if offset.starts_with('-') { -days } else { days };
        let starts_at = (base + Duration::days(days)).format("%Y-%m-%dT%H:%M:%SZ").to_string();
        sqlx::query(
            "INSERT INTO workshops (id, title, capacity, starts_at, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
        )
        .bind(w["id"].as_i64())
        .bind(w["title"].as_str())
        .bind(w["capacity"].as_i64())
        .bind(&starts_at)
        .bind(&stamp)
        .bind(&stamp)
        .execute(&mut *tx)
        .await?;
    }
    for b in seed["bookings"].as_array().into_iter().flatten() {
        sqlx::query("INSERT INTO bookings (id, workshop_id, user_id, created_at) VALUES (?, ?, ?, ?)")
            .bind(b["id"].as_i64())
            .bind(b["workshop_id"].as_i64())
            .bind(b["user_id"].as_i64())
            .bind(&stamp)
            .execute(&mut *tx)
            .await?;
        sqlx::query(
            "INSERT INTO confirmations (booking_id, status, attempts, sent_at, created_at) VALUES (?, 'sent', 1, ?, ?)",
        )
        .bind(b["id"].as_i64())
        .bind(&stamp)
        .bind(&stamp)
        .execute(&mut *tx)
        .await?;
    }
    tx.commit().await?;
    println!("axum: {} reset from the seed", config.database_path);
    Ok(())
}
