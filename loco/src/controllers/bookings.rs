//! Booking a seat (members), My Bookings, canceling a booking (its owner).
use crate::{
    models::{
        bookings::{self, Refusal},
        users, workshops,
    },
    views::desk,
    workers::confirmation::{Worker as ConfirmationWorker, WorkerArgs},
};
use axum::http::StatusCode;
use loco_rs::prelude::*;
use serde_json::json;

/// Books and enqueues the confirmation. The outbox row is committed with the booking; the
/// job is enqueued after the commit (Loco's SQLite queue lives in its own database file).
pub async fn book_and_enqueue(ctx: &AppContext, workshop_id: i64, user_id: i64) -> Result<std::result::Result<bookings::Model, Refusal>> {
    match bookings::Entity::book(&ctx.db, workshop_id, user_id).await? {
        Ok((booking, confirmation)) => {
            crate::controllers::live::changed(ctx, workshop_id);
            if let Err(error) = ConfirmationWorker::perform_later(ctx, WorkerArgs { confirmation_id: confirmation.id }).await {
                tracing::error!(%error, confirmation = confirmation.id, "could not enqueue the confirmation");
            }
            Ok(Ok(booking))
        }
        Err(refusal) => Ok(Err(refusal)),
    }
}

#[debug_handler]
async fn create(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    CurrentUser(user): CurrentUser<users::Model>,
    Path(id): Path<String>,
) -> Result<Response> {
    if !user.is_member() {
        return desk::forbidden(&v, Some(&user));
    }
    let Ok(id) = id.parse::<i64>() else { return desk::not_found(&v, Some(&user)) };
    match book_and_enqueue(&ctx, id, user.id).await? {
        Ok(_) => Ok(desk::see_other("/bookings")),
        Err(Refusal::NotFound) => desk::not_found(&v, Some(&user)),
        Err(refusal) => {
            let Some((_, workshop)) = workshops::Entity::listing(&ctx.db, id).await? else {
                return desk::not_found(&v, Some(&user));
            };
            let status = StatusCode::from_u16(refusal.status()).unwrap_or(StatusCode::CONFLICT);
            desk::page(&v, status, "workshops/show.html", Some(&user), json!({"workshop": workshop, "error": refusal.message()}))
        }
    }
}

#[debug_handler]
async fn index(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    CurrentUser(user): CurrentUser<users::Model>,
) -> Result<Response> {
    let rows = bookings::Entity::mine(&ctx.db, user.id).await?;
    desk::page(&v, StatusCode::OK, "bookings/index.html", Some(&user), json!({"bookings": rows}))
}

#[debug_handler]
async fn cancel(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    CurrentUser(user): CurrentUser<users::Model>,
    Path(id): Path<String>,
) -> Result<Response> {
    let found = match id.parse::<i64>() {
        Ok(id) => bookings::Entity::find_by_id(id).one(&ctx.db).await?,
        Err(_) => None,
    };
    let Some(booking) = found else { return desk::not_found(&v, Some(&user)) };
    if booking.user_id != user.id {
        return desk::forbidden(&v, Some(&user));
    }
    let workshop_id = booking.workshop_id;
    booking.delete(&ctx.db).await?;
    crate::controllers::live::changed(&ctx, workshop_id);
    Ok(desk::see_other("/bookings"))
}

pub fn routes() -> Routes {
    Routes::new()
        .add("/workshops/{id}/bookings", post(create))
        .add("/bookings", get(index))
        .add("/bookings/{id}/cancel", post(cancel))
}
