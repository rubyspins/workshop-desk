//! Live seat counts (contract: "Live seats") over axum's WebSocket support, which Loco
//! re-exports through its router. Handlers that change a workshop's bookings or capacity
//! call `changed`, which sends the workshop id on a Tokio broadcast channel kept in Loco's
//! shared store; each socket listens on it and sends the new count for its own workshop.
//! The web process is one process, so the channel reaches every socket.
use axum::extract::ws::rejection::WebSocketUpgradeRejection;
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::http::{header, HeaderMap, StatusCode};
use loco_rs::prelude::*;
use serde_json::json;
use tokio::sync::broadcast;

use crate::models::_entities::workshops;

#[derive(Clone)]
pub struct Seats {
    tx: broadcast::Sender<i64>,
}

impl Default for Seats {
    fn default() -> Self {
        Self { tx: broadcast::channel(256).0 }
    }
}

/// Tells every open socket that workshop `id` changed. No sockets is not an error.
pub fn changed(ctx: &AppContext, id: i64) {
    if let Some(seats) = ctx.shared_store.get::<Seats>() {
        let _ = seats.tx.send(id);
    }
}

/// The host part of an Origin value ("http://example.test:4107" → "example.test").
#[must_use]
pub fn origin_host(origin: &str) -> &str {
    let rest = origin.split_once("://").map_or(origin, |(_, rest)| rest);
    rest.split(['/', ':']).next().unwrap_or("")
}

/// A browser always sends Origin; one naming another host is refused (cross-site
/// WebSocket hijacking). A non-browser client may send none.
#[must_use]
pub fn same_origin(headers: &HeaderMap) -> bool {
    let Some(origin) = headers.get(header::ORIGIN).and_then(|v| v.to_str().ok()) else { return true };
    let host = headers.get(header::HOST).and_then(|v| v.to_str().ok()).unwrap_or("");
    let host = host.split(':').next().unwrap_or("");
    origin_host(origin).eq_ignore_ascii_case(host)
}

#[debug_handler]
async fn live(
    State(ctx): State<AppContext>,
    headers: HeaderMap,
    Path(id): Path<String>,
    upgrade: std::result::Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Result<Response> {
    if !same_origin(&headers) {
        return Ok((StatusCode::FORBIDDEN, "Cross-origin WebSocket refused").into_response());
    }
    let Ok(id) = id.parse::<i64>() else { return Ok(StatusCode::NOT_FOUND.into_response()) };
    if workshops::Entity::find_by_id(id).one(&ctx.db).await?.is_none() {
        return Ok(StatusCode::NOT_FOUND.into_response());
    }
    let upgrade = match upgrade {
        Ok(upgrade) => upgrade,
        Err(rejection) => return Ok(rejection.into_response()),
    };
    let Some(seats) = ctx.shared_store.get::<Seats>() else {
        return Ok(StatusCode::SERVICE_UNAVAILABLE.into_response());
    };
    let rx = seats.tx.subscribe();
    Ok(upgrade.on_upgrade(move |socket| run(socket, ctx, id, rx)))
}

async fn message(ctx: &AppContext, id: i64) -> Option<Message> {
    let (_, listing) = workshops::Entity::listing(&ctx.db, id).await.ok()??;
    Some(Message::Text(json!({"workshop_id": id, "remaining": listing.remaining}).to_string().into()))
}

async fn run(mut socket: WebSocket, ctx: AppContext, id: i64, mut rx: broadcast::Receiver<i64>) {
    let Some(first) = message(&ctx, id).await else { return };
    if socket.send(first).await.is_err() {
        return;
    }
    loop {
        tokio::select! {
            changed = rx.recv() => match changed {
                // A lagged receiver missed some ids; sending the current count covers them.
                Ok(changed) if changed != id => {}
                Ok(_) | Err(broadcast::error::RecvError::Lagged(_)) => {
                    let Some(msg) = message(&ctx, id).await else { break };
                    if socket.send(msg).await.is_err() { break }
                }
                Err(broadcast::error::RecvError::Closed) => break,
            },
            // Pings are answered by axum itself while reading; a close or error ends the socket.
            incoming = socket.recv() => match incoming {
                Some(Ok(Message::Close(_)) | Err(_)) | None => break,
                Some(Ok(_)) => {}
            },
        }
    }
}

pub fn routes() -> Routes {
    Routes::new().add("/workshops/{id}/live", get(live))
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;

    #[test]
    fn origin_host_drops_scheme_port_and_path() {
        assert_eq!(origin_host("http://Example.test:4107"), "Example.test");
        assert_eq!(origin_host("https://desk.example/path"), "desk.example");
    }

    #[test]
    fn same_origin_rule() {
        let mut headers = HeaderMap::new();
        headers.insert(header::HOST, HeaderValue::from_static("127.0.0.1:4107"));
        assert!(same_origin(&headers), "no Origin is allowed");
        headers.insert(header::ORIGIN, HeaderValue::from_static("http://127.0.0.1:4107"));
        assert!(same_origin(&headers));
        headers.insert(header::ORIGIN, HeaderValue::from_static("http://evil.example"));
        assert!(!same_origin(&headers));
    }
}
