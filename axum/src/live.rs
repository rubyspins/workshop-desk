//! Live seat counts (contract: "Live seats") over axum's WebSocket support. Handlers that
//! change a workshop's bookings or capacity call `Seats::changed`, which sends the
//! workshop id on a Tokio broadcast channel; each socket listens on it and sends the new
//! count for its own workshop. The app runs as one process, so the channel reaches every
//! socket; a second process would need a shared broker or polling.
use crate::models;
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::ws::rejection::WebSocketUpgradeRejection;
use axum::extract::{Path, State};
use axum::http::{HeaderMap, StatusCode, header};
use axum::response::{IntoResponse, Response};
use serde_json::json;
use sqlx::SqlitePool;
use std::sync::Arc;
use tokio::sync::broadcast;

#[derive(Clone)]
pub struct Seats {
    tx: broadcast::Sender<i64>,
}

impl Default for Seats {
    fn default() -> Self {
        Self { tx: broadcast::channel(256).0 }
    }
}

impl Seats {
    /// Tells every open socket that workshop `id` changed. No sockets is not an error.
    pub fn changed(&self, id: i64) {
        let _ = self.tx.send(id);
    }
}

/// The host part of an Origin value ("http://example.test:4108" → "example.test").
pub fn origin_host(origin: &str) -> &str {
    let rest = origin.split_once("://").map_or(origin, |(_, rest)| rest);
    rest.split(['/', ':']).next().unwrap_or("")
}

/// A browser always sends Origin; one naming another host is refused (cross-site
/// WebSocket hijacking). A non-browser client may send none.
pub fn same_origin(headers: &HeaderMap) -> bool {
    let Some(origin) = headers.get(header::ORIGIN).and_then(|v| v.to_str().ok()) else { return true };
    let host = headers.get(header::HOST).and_then(|v| v.to_str().ok()).unwrap_or("");
    let host = host.split(':').next().unwrap_or("");
    origin_host(origin).eq_ignore_ascii_case(host)
}

pub async fn live(
    State(state): State<Arc<crate::web::AppState>>,
    headers: HeaderMap,
    Path(id): Path<String>,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Response {
    if !same_origin(&headers) {
        return (StatusCode::FORBIDDEN, "Cross-origin WebSocket refused").into_response();
    }
    let Ok(id) = id.parse::<i64>() else { return StatusCode::NOT_FOUND.into_response() };
    match models::find_workshop(&state.pool, id).await {
        Ok(Some(_)) => {}
        Ok(None) => return StatusCode::NOT_FOUND.into_response(),
        Err(e) => return crate::web::AppError::Internal(e).into_response(),
    }
    let upgrade = match upgrade {
        Ok(upgrade) => upgrade,
        Err(rejection) => return rejection.into_response(),
    };
    let pool = state.pool.clone();
    let rx = state.seats.tx.subscribe();
    upgrade.on_upgrade(move |socket| run(socket, pool, id, rx))
}

async fn message(pool: &SqlitePool, id: i64) -> Option<Message> {
    let remaining = models::find_workshop(pool, id).await.ok()??.remaining();
    Some(Message::Text(json!({"workshop_id": id, "remaining": remaining}).to_string().into()))
}

async fn run(mut socket: WebSocket, pool: SqlitePool, id: i64, mut rx: broadcast::Receiver<i64>) {
    let Some(first) = message(&pool, id).await else { return };
    if socket.send(first).await.is_err() {
        return;
    }
    loop {
        tokio::select! {
            changed = rx.recv() => match changed {
                // A lagged receiver missed some ids; sending the current count covers them.
                Ok(changed) if changed != id => continue,
                Ok(_) | Err(broadcast::error::RecvError::Lagged(_)) => {
                    let Some(msg) = message(&pool, id).await else { break };
                    if socket.send(msg).await.is_err() { break }
                }
                Err(broadcast::error::RecvError::Closed) => break,
            },
            // Pings are answered by axum itself while reading; a close or error ends the socket.
            incoming = socket.recv() => match incoming {
                Some(Ok(Message::Close(_))) | None | Some(Err(_)) => break,
                Some(Ok(_)) => {}
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;

    #[test]
    fn origin_host_drops_scheme_port_and_path() {
        assert_eq!(origin_host("http://Example.test:4108"), "Example.test");
        assert_eq!(origin_host("https://desk.example/path"), "desk.example");
    }

    #[test]
    fn same_origin_rule() {
        let mut headers = HeaderMap::new();
        headers.insert(header::HOST, HeaderValue::from_static("127.0.0.1:4108"));
        assert!(same_origin(&headers), "no Origin is allowed");
        headers.insert(header::ORIGIN, HeaderValue::from_static("http://127.0.0.1:4108"));
        assert!(same_origin(&headers));
        headers.insert(header::ORIGIN, HeaderValue::from_static("http://evil.example"));
        assert!(!same_origin(&headers));
    }
}
