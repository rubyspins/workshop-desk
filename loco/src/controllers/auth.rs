//! Password sign-in on a server-side session (replaces the starter's JWT API).
use crate::{models::users, views::desk};
use axum::http::StatusCode;
use loco_rs::prelude::*;
use serde::Deserialize;
use serde_json::json;

#[derive(Debug, Deserialize)]
pub struct LoginForm {
    #[serde(default)]
    email: String,
    #[serde(default)]
    password: String,
}

#[debug_handler(state = AppContext)]
async fn new(ViewEngine(v): ViewEngine<TeraView>, MaybeCurrentUser(user): MaybeCurrentUser<users::Model>) -> Result<Response> {
    desk::page(&v, StatusCode::OK, "auth/login.html", user.as_ref(), json!({"email": ""}))
}

/// `renew()` drops the old session and `set_user_id` mints a new id, so a session id planted
/// before sign-in is worthless after it.
#[debug_handler]
async fn create(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    session: Session,
    Form(form): Form<LoginForm>,
) -> Result<Response> {
    match users::Model::authenticate(&ctx.db, &form.email, &form.password).await? {
        Some(user) => Ok((session.renew().set_user_id(user.pid.to_string()), desk::see_other("/workshops")).into_response()),
        None => desk::page(
            &v,
            StatusCode::UNPROCESSABLE_ENTITY,
            "auth/login.html",
            None,
            json!({"email": form.email, "error": "Wrong email or password."}),
        ),
    }
}

#[debug_handler(state = AppContext)]
async fn destroy(session: Session) -> Result<Response> {
    Ok((session.clear(), desk::see_other("/login")).into_response())
}

pub fn routes() -> Routes {
    Routes::new().add("/login", get(new).post(create)).add("/logout", post(destroy))
}
