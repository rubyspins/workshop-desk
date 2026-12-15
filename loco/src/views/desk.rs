//! Rendering helpers shared by the HTML controllers: every page gets the signed-in user.
use crate::models::users;
use axum::{http::StatusCode, response::Redirect};
use loco_rs::prelude::*;
use serde_json::{json, Value};

#[must_use]
pub fn who(user: Option<&users::Model>) -> Value {
    user.map_or(Value::Null, |u| {
        json!({"name": u.name, "organizer": u.is_organizer(), "member": u.is_member()})
    })
}

/// Renders `template` with `data` plus `user`.
///
/// # Errors
///
/// When the template fails to render.
pub fn page(v: &TeraView, status: StatusCode, template: &str, user: Option<&users::Model>, mut data: Value) -> Result<Response> {
    data["user"] = who(user);
    format::render().status(status).view(v, template, data)
}

/// A page with a heading and one line of text (404, 403, notices).
///
/// # Errors
///
/// When the template fails to render.
pub fn message(v: &TeraView, status: StatusCode, user: Option<&users::Model>, heading: &str, text: &str) -> Result<Response> {
    page(v, status, "message.html", user, json!({"heading": heading, "text": text}))
}

/// # Errors
///
/// When the template fails to render.
pub fn not_found(v: &TeraView, user: Option<&users::Model>) -> Result<Response> {
    message(v, StatusCode::NOT_FOUND, user, "Not found", "There is nothing at this address.")
}

/// # Errors
///
/// When the template fails to render.
pub fn forbidden(v: &TeraView, user: Option<&users::Model>) -> Result<Response> {
    message(v, StatusCode::FORBIDDEN, user, "Forbidden", "You are not allowed to do that.")
}

/// 303 See Other: the answer to a successful form post.
#[must_use]
pub fn see_other(path: &str) -> Response {
    Redirect::to(path).into_response()
}
