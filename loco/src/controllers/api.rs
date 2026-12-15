//! The JSON API. `forgery_protection` exempts `/api/`, so a signed-out client gets 401
//! before any token check; the handlers verify `X-CSRF-Token` themselves.
use crate::{
    controllers::bookings::book_and_enqueue,
    dtos::workshops::WorkshopDto,
    models::{bookings, users, workshops},
};
use axum::{
    body::Bytes,
    routing::any,
    http::{header, HeaderMap, StatusCode},
};
use loco_rs::{controller::middleware::forgery_protection::CsrfToken, prelude::*};
use serde_json::json;

fn error(status: StatusCode, code: &str) -> Response {
    (status, Json(json!({"error": code}))).into_response()
}

/// The signed-in writer: 401 when signed out, 403 on a missing or wrong token.
fn writer(user: Option<users::Model>, token: &CsrfToken, headers: &HeaderMap) -> std::result::Result<users::Model, Response> {
    let Some(user) = user else { return Err(error(StatusCode::UNAUTHORIZED, "unauthorized")) };
    let sent = headers.get(token.header()).and_then(|v| v.to_str().ok()).unwrap_or_default();
    if !token.verify(sent) {
        return Err(error(StatusCode::FORBIDDEN, "forbidden"));
    }
    Ok(user)
}

#[debug_handler]
async fn workshop(State(ctx): State<AppContext>, headers: HeaderMap, Path(id): Path<String>) -> Result<Response> {
    let Ok(id) = id.parse::<i64>() else { return Ok(error(StatusCode::NOT_FOUND, "not_found")) };
    let Some((_, listing)) = workshops::Entity::listing(&ctx.db, id).await? else {
        return Ok(error(StatusCode::NOT_FOUND, "not_found"));
    };
    let cache = [(header::ETAG, listing.etag.clone()), (header::CACHE_CONTROL, "private, max-age=0".to_string())];
    if headers.get(header::IF_NONE_MATCH).and_then(|v| v.to_str().ok()) == Some(listing.etag.as_str()) {
        return Ok((StatusCode::NOT_MODIFIED, cache).into_response());
    }
    Ok((cache, Json(WorkshopDto::from(listing))).into_response())
}

#[debug_handler]
async fn book(
    State(ctx): State<AppContext>,
    MaybeCurrentUser(user): MaybeCurrentUser<users::Model>,
    token: CsrfToken,
    headers: HeaderMap,
    Path(id): Path<String>,
    body: Bytes,
) -> Result<Response> {
    let user = match writer(user, &token, &headers) {
        Ok(user) => user,
        Err(response) => return Ok(response),
    };
    if !user.is_member() {
        return Ok(error(StatusCode::FORBIDDEN, "forbidden"));
    }
    // The body is optional; when it claims to be JSON it must parse.
    let is_json = headers
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("application/json"));
    if is_json && !body.iter().all(u8::is_ascii_whitespace) && serde_json::from_slice::<serde_json::Value>(&body).is_err() {
        return Ok(error(StatusCode::BAD_REQUEST, "bad_request"));
    }
    let Ok(id) = id.parse::<i64>() else { return Ok(error(StatusCode::BAD_REQUEST, "bad_request")) };
    Ok(match book_and_enqueue(&ctx, id, user.id).await? {
        Ok(booking) => (StatusCode::CREATED, Json(json!({"id": booking.id}))).into_response(),
        Err(refusal) => error(StatusCode::from_u16(refusal.status()).unwrap_or(StatusCode::CONFLICT), refusal.code()),
    })
}

#[debug_handler]
async fn cancel(
    State(ctx): State<AppContext>,
    MaybeCurrentUser(user): MaybeCurrentUser<users::Model>,
    token: CsrfToken,
    headers: HeaderMap,
    Path(id): Path<String>,
) -> Result<Response> {
    let user = match writer(user, &token, &headers) {
        Ok(user) => user,
        Err(response) => return Ok(response),
    };
    let Ok(id) = id.parse::<i64>() else { return Ok(error(StatusCode::BAD_REQUEST, "bad_request")) };
    let Some(booking) = bookings::Entity::find_by_id(id).one(&ctx.db).await? else {
        return Ok(error(StatusCode::NOT_FOUND, "not_found"));
    };
    if booking.user_id != user.id {
        return Ok(error(StatusCode::FORBIDDEN, "forbidden"));
    }
    let workshop_id = booking.workshop_id;
    booking.delete(&ctx.db).await?;
    crate::controllers::live::changed(&ctx, workshop_id);
    Ok(StatusCode::NO_CONTENT.into_response())
}

async fn missing() -> Response {
    error(StatusCode::NOT_FOUND, "not_found")
}

pub fn routes() -> Routes {
    Routes::new()
        .prefix("/api")
        .add("/workshops/{id}", get(workshop))
        .add("/workshops/{id}/bookings", post(book))
        .add("/bookings/{id}", delete(cancel))
        .add("/{*rest}", any(missing))
}
