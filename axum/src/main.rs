//! Workshop Desk on Axum + SQLx: one binary with `serve`, `worker`, `migrate` and `reset`.
mod config;
mod db;
mod live;
mod mail;
mod models;
mod web;

use anyhow::Result;

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "info,sqlx=warn,tower_sessions=warn".into()),
        )
        .with_target(false)
        .with_ansi(false)
        .init();

    let config = config::Config::from_env()?;
    let command = std::env::args().nth(1).unwrap_or_else(|| "serve".into());
    match command.as_str() {
        "serve" => web::serve(config).await,
        "worker" => mail::run_worker(config).await,
        "migrate" => db::migrate(&config).await,
        "reset" => db::reset(&config).await,
        other => anyhow::bail!("unknown command {other}; use serve, worker, migrate or reset"),
    }
}
