//! Settings from the environment variables the Workshop Desk contract names.
use anyhow::{Context, Result};
use std::env;

#[derive(Clone, Debug)]
pub struct Config {
    pub bind: String,
    pub port: u16,
    pub database_path: String,
    pub storage_dir: String,
    pub mail_sink_dir: String,
    pub seed_path: String,
    pub production: bool,
    pub fail_mail_once: bool,
    pub test_routes: bool,
}

fn var(name: &str, default: &str) -> String {
    env::var(name).unwrap_or_else(|_| default.to_string())
}

impl Config {
    pub fn from_env() -> Result<Self> {
        let production = var("APP_ENV", "development") == "production";
        if production {
            env::var("SECRET_KEY_BASE").context("SECRET_KEY_BASE is required in production")?;
        }
        Ok(Self {
            bind: var("BIND", "127.0.0.1"),
            port: var("PORT", "3000").parse().context("PORT must be a number")?,
            database_path: var("DATABASE_PATH", "desk.sqlite3"),
            storage_dir: var("STORAGE_DIR", "storage"),
            mail_sink_dir: var("MAIL_SINK_DIR", "mail"),
            seed_path: var("SEED_PATH", "../contract/seed.json"),
            production,
            fail_mail_once: var("WORKSHOP_FAIL_MAIL_ONCE", "0") == "1",
            test_routes: !production || var("WORKSHOP_TEST_ROUTES", "0") == "1",
        })
    }
}
