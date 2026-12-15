//! Liveness, readiness and the non-production test routes.
use crate::common::settings::Settings;
use axum::http::StatusCode;
use loco_rs::{environment::Environment, prelude::*};
use migration::{Migrator, MigratorTrait};
use sea_orm::ConnectionTrait;
use serde_json::json;

#[debug_handler]
async fn up() -> Result<Response> {
    format::json(json!({"status": "ok"}))
}

/// 200 when the database answers and no migration is pending, 503 otherwise.
#[debug_handler]
async fn ready(State(ctx): State<AppContext>) -> Result<Response> {
    let answers = ctx.db.execute_unprepared("SELECT 1").await.is_ok();
    let current = Migrator::get_pending_migrations(&ctx.db).await.is_ok_and(|p| p.is_empty());
    if answers && current {
        format::json(json!({"status": "ready"}))
    } else {
        Ok((StatusCode::SERVICE_UNAVAILABLE, Json(json!({"status": "unavailable"}))).into_response())
    }
}

#[debug_handler]
async fn boom(State(ctx): State<AppContext>) -> Result<Response> {
    let enabled = ctx.environment != Environment::Production || Settings::from_ctx(&ctx)?.test_routes();
    if !enabled {
        return Ok(StatusCode::NOT_FOUND.into_response());
    }
    Err(Error::string("boom: deliberate unhandled error"))
}

pub fn routes() -> Routes {
    Routes::new().add("/up", get(up)).add("/ready", get(ready)).add("/__test__/boom", get(boom))
}
