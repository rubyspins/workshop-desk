//! Router, handlers, CSRF, sessions and error pages.
use crate::config::Config;
use crate::db;
use crate::mail::shutdown_signal;
use crate::models::{self, MyBooking, Refusal, User, Workshop, WorkshopInput};
use anyhow::Result;
use askama::Template;
use axum::extract::{DefaultBodyLimit, FromRequest, Multipart, Path, Query, Request, State};
use axum::http::{HeaderMap, StatusCode, header};
use axum::response::{Html, IntoResponse, Redirect, Response};
use axum::routing::{get, post};
use axum::{Form, Json, Router};
use serde::Deserialize;
use serde_json::json;
use sqlx::SqlitePool;
use std::sync::Arc;
use tower_http::trace::{DefaultMakeSpan, DefaultOnResponse, TraceLayer};
use tower_sessions::cookie::{SameSite, time::Duration};
use tower_sessions::{Expiry, Session, SessionManagerLayer};
use tower_sessions_sqlx_store::SqliteStore;
use tracing::Level;

const MAX_POSTER: usize = 2 * 1024 * 1024;
const USER_KEY: &str = "user_id";
const CSRF_KEY: &str = "csrf";

pub struct AppState {
    pub pool: SqlitePool,
    pub config: Config,
    pub seats: crate::live::Seats,
}
type AppStateRef = State<Arc<AppState>>;

pub async fn serve(config: Config) -> Result<()> {
    let pool = db::pool(&config).await?;
    let addr = format!("{}:{}", config.bind, config.port);
    let app = app(pool, config).await?;
    let listener = tokio::net::TcpListener::bind(&addr).await?;
    tracing::info!("axum: listening on http://{addr}");
    axum::serve(listener, app).with_graceful_shutdown(shutdown_signal()).await?;
    tracing::info!("axum: stopped");
    Ok(())
}

pub async fn app(pool: SqlitePool, config: Config) -> Result<Router> {
    let store = SqliteStore::new(pool.clone());
    store.migrate().await?;
    let sessions = SessionManagerLayer::new(store)
        .with_name("desk.session")
        .with_same_site(SameSite::Lax)
        .with_http_only(true)
        .with_secure(std::env::var("COOKIE_SECURE").as_deref() == Ok("1"))
        .with_expiry(Expiry::OnInactivity(Duration::days(14)));
    let state = Arc::new(AppState { pool, config, seats: Default::default() });

    let api = Router::new()
        .route("/workshops/{id}", get(api_workshop))
        .route("/workshops/{id}/bookings", post(api_book))
        .route("/bookings/{id}", axum::routing::delete(api_cancel))
        .fallback(|| async { api_error(StatusCode::NOT_FOUND, "not_found") });

    Ok(Router::new()
        .route("/up", get(|| async { Json(json!({"status": "ok"})) }))
        .route("/ready", get(ready))
        .route("/", get(|| async { Redirect::to("/workshops") }))
        .route("/login", get(login_form).post(login))
        .route("/logout", post(logout))
        .route("/workshops", get(index).post(create))
        .route("/workshops/new", get(new_form))
        .route("/workshops/{id}", get(show).post(update))
        .route("/workshops/{id}/edit", get(edit_form))
        .route("/workshops/{id}/poster", get(poster))
        .route("/workshops/{id}/live", get(crate::live::live))
        .route("/workshops/{id}/cancel", post(cancel_workshop))
        .route("/workshops/{id}/bookings", post(book))
        .route("/bookings", get(my_bookings))
        .route("/bookings/{id}/cancel", post(cancel_booking))
        .route("/__test__/boom", get(boom))
        .nest("/api", api)
        .fallback(|| async { AppError::NotFound })
        .layer(DefaultBodyLimit::max(3 * 1024 * 1024))
        .layer(sessions)
        .layer(
            TraceLayer::new_for_http()
                .make_span_with(DefaultMakeSpan::new().level(Level::INFO))
                .on_response(DefaultOnResponse::new().level(Level::INFO)),
        )
        .with_state(state))
}

// ---- errors ----------------------------------------------------------------------------

pub enum AppError {
    NotFound,
    Forbidden(&'static str),
    Internal(anyhow::Error),
}

impl<E: Into<anyhow::Error>> From<E> for AppError {
    fn from(error: E) -> Self {
        AppError::Internal(error.into())
    }
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let (status, heading, text) = match self {
            AppError::NotFound => (StatusCode::NOT_FOUND, "Not found", "There is nothing at this address."),
            AppError::Forbidden(text) => (StatusCode::FORBIDDEN, "Forbidden", text),
            AppError::Internal(error) => {
                tracing::error!("unhandled error: {error:#}");
                (StatusCode::INTERNAL_SERVER_ERROR, "Something went wrong", "The error was logged. Please try again.")
            }
        };
        let page = MessagePage { page: Page::anonymous(), heading, text };
        (status, Html(page.render().unwrap_or_default())).into_response()
    }
}

type HtmlResult = Result<Response, AppError>;

fn api_error(status: StatusCode, code: &str) -> Response {
    (status, Json(json!({"error": code}))).into_response()
}

fn see_other(path: &str) -> Response {
    Redirect::to(path).into_response() // 303 See Other
}

// ---- sessions and CSRF ------------------------------------------------------------------

/// What every page needs: the signed-in user and the session's CSRF token.
pub struct Page {
    pub user: Option<User>,
    pub csrf: String,
}

impl Page {
    fn anonymous() -> Self {
        Page { user: None, csrf: String::new() }
    }
    fn is_member(&self) -> bool {
        self.user.as_ref().is_some_and(User::is_member)
    }
    fn is_organizer(&self) -> bool {
        self.user.as_ref().is_some_and(User::is_organizer)
    }
}

async fn page(state: &AppState, session: &Session) -> Result<Page, AppError> {
    let csrf = match session.get::<String>(CSRF_KEY).await? {
        Some(token) => token,
        None => {
            let token: String = (0..32).map(|_| format!("{:02x}", rand::random::<u8>())).collect();
            session.insert(CSRF_KEY, &token).await?;
            token
        }
    };
    let user = match session.get::<i64>(USER_KEY).await? {
        Some(id) => models::find_user(&state.pool, id).await?,
        None => None,
    };
    Ok(Page { user, csrf })
}

/// Compares the submitted token (form field `_csrf` or header `X-CSRF-Token`) with the session's.
async fn csrf_ok(session: &Session, form: Option<&str>, headers: &HeaderMap) -> bool {
    let Ok(Some(expected)) = session.get::<String>(CSRF_KEY).await else { return false };
    let given = form.or_else(|| headers.get("x-csrf-token").and_then(|v| v.to_str().ok())).unwrap_or("");
    given.len() == expected.len()
        && given.bytes().zip(expected.bytes()).fold(0u8, |acc, (a, b)| acc | (a ^ b)) == 0
}

const EXPIRED: &str = "The form expired. Please go back and try again.";

/// Signed-in user for an HTML write: redirect to /login when signed out, 403 on a bad token.
async fn writer(
    state: &AppState,
    session: &Session,
    headers: &HeaderMap,
    token: Option<&str>,
) -> Result<Result<User, Response>, AppError> {
    let Some(user) = page(state, session).await?.user else { return Ok(Err(see_other("/login"))) };
    if !csrf_ok(session, token, headers).await {
        return Err(AppError::Forbidden(EXPIRED));
    }
    Ok(Ok(user))
}

fn parse_id(id: &str) -> Result<i64, AppError> {
    id.parse().map_err(|_| AppError::NotFound)
}

// ---- templates --------------------------------------------------------------------------

#[derive(Template)]
#[template(path = "message.html")]
struct MessagePage<'a> {
    page: Page,
    heading: &'a str,
    text: &'a str,
}

#[derive(Template)]
#[template(path = "login.html")]
struct LoginPage {
    page: Page,
    email: String,
    error: Option<&'static str>,
}

#[derive(Template)]
#[template(path = "index.html")]
struct IndexPage {
    page: Page,
    workshops: Vec<Workshop>,
    q: String,
    prev_href: Option<String>,
    next_href: Option<String>,
}

#[derive(Template)]
#[template(path = "show.html")]
struct ShowPage {
    page: Page,
    workshop: Workshop,
    error: Option<&'static str>,
}

#[derive(Template)]
#[template(path = "form.html")]
struct FormPage {
    page: Page,
    heading: &'static str,
    action: String,
    title: String,
    starts_at: String,
    capacity: String,
    errors: Vec<String>,
}

#[derive(Template)]
#[template(path = "bookings.html")]
struct BookingsPage {
    page: Page,
    bookings: Vec<MyBooking>,
}

fn render(status: StatusCode, template: impl Template) -> HtmlResult {
    Ok((status, Html(template.render()?)).into_response())
}

// ---- health -------------------------------------------------------------------------------

async fn ready(State(state): AppStateRef) -> Response {
    match db::is_current(&state.pool).await {
        Ok(true) => Json(json!({"status": "ready"})).into_response(),
        _ => (StatusCode::SERVICE_UNAVAILABLE, Json(json!({"status": "migrations pending"}))).into_response(),
    }
}

async fn boom(State(state): AppStateRef) -> HtmlResult {
    if !state.config.test_routes {
        return Err(AppError::NotFound);
    }
    Err(anyhow::anyhow!("boom: a deliberate unhandled error").into())
}

// ---- sessions -----------------------------------------------------------------------------

#[derive(Deserialize)]
struct LoginForm {
    #[serde(rename = "_csrf")]
    csrf: Option<String>,
    email: String,
    password: String,
}

async fn login_form(State(state): AppStateRef, session: Session) -> HtmlResult {
    let page = page(&state, &session).await?;
    render(StatusCode::OK, LoginPage { page, email: String::new(), error: None })
}

async fn login(State(state): AppStateRef, session: Session, headers: HeaderMap, Form(form): Form<LoginForm>) -> HtmlResult {
    if !csrf_ok(&session, form.csrf.as_deref(), &headers).await {
        return Err(AppError::Forbidden(EXPIRED));
    }
    match models::authenticate(&state.pool, &form.email, &form.password).await? {
        Some(user) => {
            session.cycle_id().await?; // a new session id for the signed-in user
            session.insert(USER_KEY, user.id).await?;
            Ok(see_other("/workshops"))
        }
        None => {
            let page = page(&state, &session).await?;
            render(StatusCode::UNPROCESSABLE_ENTITY, LoginPage { page, email: form.email, error: Some("Wrong email or password.") })
        }
    }
}

#[derive(Deserialize)]
struct TokenForm {
    #[serde(rename = "_csrf")]
    csrf: Option<String>,
}

async fn logout(session: Session, headers: HeaderMap, Form(form): Form<TokenForm>) -> HtmlResult {
    if !csrf_ok(&session, form.csrf.as_deref(), &headers).await {
        return Err(AppError::Forbidden(EXPIRED));
    }
    session.flush().await?;
    Ok(see_other("/workshops"))
}

// ---- workshops ----------------------------------------------------------------------------

#[derive(Deserialize)]
struct ListQuery {
    q: Option<String>,
    page: Option<String>,
}

fn list_href(q: &str, page: i64) -> String {
    let encoded: String = q
        .bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => (b as char).to_string(),
            _ => format!("%{b:02X}"),
        })
        .collect();
    format!("/workshops?q={encoded}&page={page}")
}

async fn index(State(state): AppStateRef, session: Session, Query(query): Query<ListQuery>) -> HtmlResult {
    let q = query.q.unwrap_or_default().trim().to_string();
    let number = query.page.and_then(|p| p.parse::<i64>().ok()).unwrap_or(1).max(1);
    let (workshops, more) = models::workshop_page(&state.pool, &q, number).await?;
    let page = page(&state, &session).await?;
    let prev_href = (number > 1).then(|| list_href(&q, number - 1));
    let next_href = more.then(|| list_href(&q, number + 1));
    render(StatusCode::OK, IndexPage { page, workshops, q, prev_href, next_href })
}

async fn show(State(state): AppStateRef, session: Session, Path(id): Path<String>) -> HtmlResult {
    let workshop = models::find_workshop(&state.pool, parse_id(&id)?).await?.ok_or(AppError::NotFound)?;
    let page = page(&state, &session).await?;
    render(StatusCode::OK, ShowPage { page, workshop, error: None })
}

async fn poster(State(state): AppStateRef, Path(id): Path<String>) -> HtmlResult {
    let workshop = models::find_workshop(&state.pool, parse_id(&id)?).await?.ok_or(AppError::NotFound)?;
    let name = workshop.poster.ok_or(AppError::NotFound)?;
    let bytes = tokio::fs::read(format!("{}/posters/{name}", state.config.storage_dir)).await?;
    let kind = if name.ends_with(".png") { "image/png" } else { "image/jpeg" };
    Ok(([(header::CONTENT_TYPE, kind), (header::CACHE_CONTROL, "public, max-age=3600")], bytes).into_response())
}

async fn organizer_page(state: &AppState, session: &Session) -> Result<Result<Page, Response>, AppError> {
    let page = page(state, session).await?;
    match &page.user {
        None => Ok(Err(see_other("/login"))),
        Some(user) if !user.is_organizer() => Err(AppError::Forbidden("Only organizers can do that.")),
        Some(_) => Ok(Ok(page)),
    }
}

async fn new_form(State(state): AppStateRef, session: Session) -> HtmlResult {
    let page = match organizer_page(&state, &session).await? {
        Ok(page) => page,
        Err(redirect) => return Ok(redirect),
    };
    render(StatusCode::OK, FormPage {
        page,
        heading: "New workshop",
        action: "/workshops".into(),
        title: String::new(),
        starts_at: String::new(),
        capacity: "10".into(),
        errors: vec![],
    })
}

async fn edit_form(State(state): AppStateRef, session: Session, Path(id): Path<String>) -> HtmlResult {
    let page = match organizer_page(&state, &session).await? {
        Ok(page) => page,
        Err(redirect) => return Ok(redirect),
    };
    let w = models::find_workshop(&state.pool, parse_id(&id)?).await?.ok_or(AppError::NotFound)?;
    render(StatusCode::OK, FormPage {
        page,
        heading: "Edit workshop",
        action: format!("/workshops/{}", w.id),
        starts_at: w.starts_input(),
        capacity: w.capacity.to_string(),
        title: w.title,
        errors: vec![],
    })
}

/// The organizer form, read from multipart: text fields plus an optional poster upload.
#[derive(Default)]
struct WorkshopForm {
    csrf: Option<String>,
    title: String,
    starts_at: String,
    capacity: String,
    poster: Option<Vec<u8>>,
}

/// Browsers send this form as multipart (it has a file input); a form without a poster may
/// also arrive url-encoded. Axum's extractors each accept one content type, so pick here.
async fn read_form(request: Request) -> Result<WorkshopForm, AppError> {
    let multipart = request
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("multipart/form-data"));
    if !multipart {
        let Form(fields) = Form::<std::collections::HashMap<String, String>>::from_request(request, &())
            .await
            .map_err(|e| AppError::Internal(anyhow::anyhow!("form: {e}")))?;
        let get = |k: &str| fields.get(k).cloned().unwrap_or_default();
        return Ok(WorkshopForm {
            csrf: fields.get("_csrf").cloned(),
            title: get("title"),
            starts_at: get("starts_at"),
            capacity: get("capacity"),
            poster: None,
        });
    }
    let mut multipart = Multipart::from_request(request, &()).await.map_err(|e| AppError::Internal(e.into()))?;
    let mut form = WorkshopForm::default();
    while let Some(field) = multipart.next_field().await? {
        let name = field.name().unwrap_or_default().to_string();
        let has_file = field.file_name().is_some_and(|f| !f.is_empty());
        let bytes = field.bytes().await?;
        let text = || String::from_utf8_lossy(&bytes).to_string();
        match name.as_str() {
            "_csrf" => form.csrf = Some(text()),
            "title" => form.title = text(),
            "starts_at" => form.starts_at = text(),
            "capacity" => form.capacity = text(),
            "poster" if has_file && !bytes.is_empty() => form.poster = Some(bytes.to_vec()),
            _ => {}
        }
    }
    Ok(form)
}

fn parse_starts_at(text: &str) -> Option<String> {
    let text = text.trim().trim_end_matches('Z').replace(' ', "T");
    let fmt = if text.len() == 16 { "%Y-%m-%dT%H:%M" } else { "%Y-%m-%dT%H:%M:%S" };
    chrono::NaiveDateTime::parse_from_str(&text, fmt).ok().map(|t| t.format("%Y-%m-%dT%H:%M:%SZ").to_string())
}

fn poster_extension(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("png")
    } else if bytes.starts_with(b"\xff\xd8\xff") {
        Some("jpg")
    } else {
        None
    }
}

/// Validates the form; on success stores the poster and returns the row values.
async fn validate(state: &AppState, form: &WorkshopForm, id: Option<i64>) -> Result<Result<WorkshopInput, Vec<String>>, AppError> {
    let mut errors = vec![];
    let title = form.title.trim().to_string();
    if title.is_empty() {
        errors.push("Title is required".to_string());
    }
    if title.chars().count() > 120 {
        errors.push("Title is at most 120 characters".to_string());
    }
    let starts_at = parse_starts_at(&form.starts_at);
    if starts_at.is_none() {
        errors.push("Starts at must look like 2026-12-20T10:00 (UTC)".to_string());
    }
    let capacity = form.capacity.trim().parse::<i64>().ok().filter(|c| (1..=500).contains(c));
    match (capacity, id) {
        (None, _) => errors.push("Capacity must be a whole number from 1 to 500".to_string()),
        (Some(c), Some(id)) => {
            let booked = models::count_bookings(&state.pool, id).await?;
            if c < booked {
                errors.push(format!("Capacity cannot be below the {booked} seats already booked"));
            }
        }
        _ => {}
    }
    let mut extension = None;
    if let Some(bytes) = &form.poster {
        if bytes.len() > MAX_POSTER {
            errors.push("Poster must be 2 MiB or smaller".to_string());
        } else if let Some(ext) = poster_extension(bytes) {
            extension = Some(ext);
        } else {
            errors.push("Poster must be a PNG or JPEG image".to_string());
        }
    }
    if !errors.is_empty() {
        return Ok(Err(errors));
    }
    let poster = match (extension, &form.poster) {
        (Some(ext), Some(bytes)) => {
            let dir = format!("{}/posters", state.config.storage_dir);
            tokio::fs::create_dir_all(&dir).await?;
            let name = format!("{}.{ext}", (0..12).map(|_| format!("{:02x}", rand::random::<u8>())).collect::<String>());
            tokio::fs::write(format!("{dir}/{name}"), bytes).await?;
            Some(name)
        }
        _ => None,
    };
    Ok(Ok(WorkshopInput { title, starts_at: starts_at.unwrap_or_default(), capacity: capacity.unwrap_or_default(), poster }))
}

async fn save(state: &AppState, session: &Session, request: Request, id: Option<i64>) -> HtmlResult {
    let headers = &request.headers().clone();
    let page = match organizer_page(state, session).await? {
        Ok(page) => page,
        Err(redirect) => return Ok(redirect),
    };
    let form = read_form(request).await?;
    if !csrf_ok(session, form.csrf.as_deref(), headers).await {
        return Err(AppError::Forbidden(EXPIRED));
    }
    if let Some(id) = id {
        models::find_workshop(&state.pool, id).await?.ok_or(AppError::NotFound)?;
    }
    match validate(state, &form, id).await? {
        Ok(input) => {
            let id = match id {
                Some(id) => {
                    models::update_workshop(&state.pool, id, &input).await?;
                    state.seats.changed(id);
                    id
                }
                None => models::create_workshop(&state.pool, &input).await?,
            };
            Ok(see_other(&format!("/workshops/{id}")))
        }
        Err(errors) => render(StatusCode::UNPROCESSABLE_ENTITY, FormPage {
            page,
            heading: if id.is_some() { "Edit workshop" } else { "New workshop" },
            action: id.map_or("/workshops".into(), |id| format!("/workshops/{id}")),
            title: form.title,
            starts_at: form.starts_at,
            capacity: form.capacity,
            errors,
        }),
    }
}

async fn create(State(state): AppStateRef, session: Session, request: Request) -> HtmlResult {
    save(&state, &session, request, None).await
}

async fn update(State(state): AppStateRef, session: Session, Path(id): Path<String>, request: Request) -> HtmlResult {
    save(&state, &session, request, Some(parse_id(&id)?)).await
}

async fn cancel_workshop(
    State(state): AppStateRef,
    session: Session,
    headers: HeaderMap,
    Path(id): Path<String>,
    Form(form): Form<TokenForm>,
) -> HtmlResult {
    let user = match writer(&state, &session, &headers, form.csrf.as_deref()).await? {
        Ok(user) => user,
        Err(redirect) => return Ok(redirect),
    };
    if !user.is_organizer() {
        return Err(AppError::Forbidden("Only organizers can do that."));
    }
    let id = parse_id(&id)?;
    models::find_workshop(&state.pool, id).await?.ok_or(AppError::NotFound)?;
    models::cancel_workshop(&state.pool, id).await?;
    Ok(see_other(&format!("/workshops/{id}")))
}

// ---- bookings -----------------------------------------------------------------------------

fn refusal_message(refusal: &Refusal) -> (StatusCode, &'static str) {
    match refusal {
        Refusal::SoldOut => (StatusCode::CONFLICT, "Sorry, this workshop is full: no seats left."),
        Refusal::AlreadyBooked => (StatusCode::CONFLICT, "You have already booked this workshop."),
        Refusal::NotBookable | Refusal::NotFound => (StatusCode::UNPROCESSABLE_ENTITY, "This workshop can no longer be booked."),
    }
}

async fn book(
    State(state): AppStateRef,
    session: Session,
    headers: HeaderMap,
    Path(id): Path<String>,
    Form(form): Form<TokenForm>,
) -> HtmlResult {
    let user = match writer(&state, &session, &headers, form.csrf.as_deref()).await? {
        Ok(user) => user,
        Err(redirect) => return Ok(redirect),
    };
    if !user.is_member() {
        return Err(AppError::Forbidden("Only members can book seats."));
    }
    let id = parse_id(&id)?;
    match models::book(&state.pool, id, user.id).await? {
        Ok(_) => {
            state.seats.changed(id);
            Ok(see_other("/bookings"))
        }
        Err(Refusal::NotFound) => Err(AppError::NotFound),
        Err(refusal) => {
            let (status, message) = refusal_message(&refusal);
            let workshop = models::find_workshop(&state.pool, id).await?.ok_or(AppError::NotFound)?;
            let page = page(&state, &session).await?;
            render(status, ShowPage { page, workshop, error: Some(message) })
        }
    }
}

async fn my_bookings(State(state): AppStateRef, session: Session) -> HtmlResult {
    let page = page(&state, &session).await?;
    let Some(user) = &page.user else { return Ok(see_other("/login")) };
    let bookings = models::bookings_for(&state.pool, user.id).await?;
    render(StatusCode::OK, BookingsPage { page, bookings })
}

async fn cancel_booking(
    State(state): AppStateRef,
    session: Session,
    headers: HeaderMap,
    Path(id): Path<String>,
    Form(form): Form<TokenForm>,
) -> HtmlResult {
    let user = match writer(&state, &session, &headers, form.csrf.as_deref()).await? {
        Ok(user) => user,
        Err(redirect) => return Ok(redirect),
    };
    let booking = models::find_booking(&state.pool, parse_id(&id)?).await?.ok_or(AppError::NotFound)?;
    if booking.user_id != user.id {
        return Err(AppError::Forbidden("That booking is not yours."));
    }
    models::delete_booking(&state.pool, booking.id).await?;
    state.seats.changed(booking.workshop_id);
    Ok(see_other("/bookings"))
}

// ---- JSON API -------------------------------------------------------------------------------

async fn api_workshop(State(state): AppStateRef, headers: HeaderMap, Path(id): Path<String>) -> Response {
    let Ok(id) = id.parse::<i64>() else { return api_error(StatusCode::NOT_FOUND, "not_found") };
    let workshop = match models::find_workshop(&state.pool, id).await {
        Ok(Some(w)) => w,
        Ok(None) => return api_error(StatusCode::NOT_FOUND, "not_found"),
        Err(e) => return AppError::Internal(e).into_response(),
    };
    let etag = format!("\"workshop-{}-{}-{}-v1\"", workshop.id, workshop.updated_at, workshop.remaining());
    let cache = [(header::ETAG, etag.clone()), (header::CACHE_CONTROL, "private, max-age=0".to_string())];
    if headers.get(header::IF_NONE_MATCH).and_then(|v| v.to_str().ok()) == Some(etag.as_str()) {
        return (StatusCode::NOT_MODIFIED, cache).into_response();
    }
    let body = json!({
        "id": workshop.id, "title": workshop.title, "starts_at": workshop.starts_at,
        "capacity": workshop.capacity, "remaining": workshop.remaining(), "room": workshop.room,
    });
    (cache, Json(body)).into_response()
}

/// Signed-in user for an API write: 401 when signed out (before CSRF), 403 on a bad token.
async fn api_writer(state: &AppState, session: &Session, headers: &HeaderMap) -> Result<User, Response> {
    let user = match session.get::<i64>(USER_KEY).await {
        Ok(Some(id)) => models::find_user(&state.pool, id).await.ok().flatten(),
        _ => None,
    };
    let Some(user) = user else { return Err(api_error(StatusCode::UNAUTHORIZED, "unauthorized")) };
    if !csrf_ok(session, None, headers).await {
        return Err(api_error(StatusCode::FORBIDDEN, "forbidden"));
    }
    Ok(user)
}

async fn api_book(State(state): AppStateRef, session: Session, Path(id): Path<String>, request: Request) -> Response {
    let headers = request.headers().clone();
    let user = match api_writer(&state, &session, &headers).await {
        Ok(user) => user,
        Err(response) => return response,
    };
    if !user.is_member() {
        return api_error(StatusCode::FORBIDDEN, "forbidden");
    }
    // The body is optional; when it is JSON it must parse.
    let is_json = headers
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("application/json"));
    let Ok(body) = axum::body::to_bytes(request.into_body(), 64 * 1024).await else {
        return api_error(StatusCode::BAD_REQUEST, "bad_request");
    };
    if is_json && !body.iter().all(u8::is_ascii_whitespace) && serde_json::from_slice::<serde_json::Value>(&body).is_err() {
        return api_error(StatusCode::BAD_REQUEST, "bad_request");
    }
    let Ok(id) = id.parse::<i64>() else { return api_error(StatusCode::BAD_REQUEST, "bad_request") };
    match models::book(&state.pool, id, user.id).await {
        Ok(Ok(booking)) => {
            state.seats.changed(id);
            (StatusCode::CREATED, Json(json!({"id": booking}))).into_response()
        }
        Ok(Err(refusal)) => {
            let status = match refusal {
                Refusal::NotFound => StatusCode::NOT_FOUND,
                Refusal::NotBookable => StatusCode::UNPROCESSABLE_ENTITY,
                _ => StatusCode::CONFLICT,
            };
            api_error(status, refusal.code())
        }
        Err(e) => AppError::Internal(e).into_response(),
    }
}

async fn api_cancel(State(state): AppStateRef, session: Session, headers: HeaderMap, Path(id): Path<String>) -> Response {
    let user = match api_writer(&state, &session, &headers).await {
        Ok(user) => user,
        Err(response) => return response,
    };
    let Ok(id) = id.parse::<i64>() else { return api_error(StatusCode::BAD_REQUEST, "bad_request") };
    match models::find_booking(&state.pool, id).await {
        Ok(None) => api_error(StatusCode::NOT_FOUND, "not_found"),
        Ok(Some(b)) if b.user_id != user.id => api_error(StatusCode::FORBIDDEN, "forbidden"),
        Ok(Some(b)) => match models::delete_booking(&state.pool, b.id).await {
            Ok(()) => {
                state.seats.changed(b.workshop_id);
                StatusCode::NO_CONTENT.into_response()
            }
            Err(e) => AppError::Internal(e).into_response(),
        },
        Err(e) => AppError::Internal(e).into_response(),
    }
}


#[cfg(test)]
mod tests {
    use super::*;
    use axum::body::Body;
    use http_body_util::BodyExt;
    use tower::ServiceExt;

    async fn test_app() -> (Router, SqlitePool) {
        let dir = std::env::temp_dir().join(format!("desk-axum-{}", rand::random::<u64>()));
        std::fs::create_dir_all(&dir).unwrap();
        let config = Config {
            bind: "127.0.0.1".into(),
            port: 0,
            database_path: dir.join("test.sqlite3").display().to_string(),
            storage_dir: dir.join("storage").display().to_string(),
            mail_sink_dir: dir.join("mail").display().to_string(),
            seed_path: "../contract/seed.json".into(),
            production: false,
            fail_mail_once: false,
            test_routes: true,
        };
        db::reset(&config).await.unwrap();
        let pool = db::pool(&config).await.unwrap();
        (app(pool.clone(), config).await.unwrap(), pool)
    }

    async fn send(app: &Router, request: axum::http::Request<Body>) -> (StatusCode, HeaderMap, String) {
        let response = app.clone().oneshot(request).await.unwrap();
        let (parts, body) = response.into_parts();
        let bytes = body.collect().await.unwrap().to_bytes();
        (parts.status, parts.headers, String::from_utf8_lossy(&bytes).into())
    }

    fn get(uri: &str, cookie: &str) -> axum::http::Request<Body> {
        axum::http::Request::get(uri).header("cookie", cookie).body(Body::empty()).unwrap()
    }

    fn post_form(uri: &str, cookie: &str, body: String) -> axum::http::Request<Body> {
        axum::http::Request::post(uri)
            .header("cookie", cookie)
            .header("content-type", "application/x-www-form-urlencoded")
            .body(Body::from(body))
            .unwrap()
    }

    fn cookie_of(headers: &HeaderMap) -> String {
        headers[header::SET_COOKIE].to_str().unwrap().split(';').next().unwrap().to_string()
    }

    fn token_of(html: &str) -> String {
        html.split("name=\"csrf-token\" content=\"").nth(1).unwrap().split('"').next().unwrap().to_string()
    }

    /// Signs in through the login form; returns the rotated cookie and the CSRF token.
    async fn sign_in(app: &Router, email: &str) -> (String, String) {
        let (_, headers, html) = send(app, get("/login", "")).await;
        let (cookie, token) = (cookie_of(&headers), token_of(&html));
        let body = format!("_csrf={token}&email={email}&password=password");
        let (status, headers, _) = send(app, post_form("/login", &cookie, body)).await;
        assert_eq!(status, StatusCode::SEE_OTHER);
        let rotated = cookie_of(&headers);
        assert_ne!(rotated, cookie, "login must rotate the session id");
        (rotated, token)
    }

    #[tokio::test]
    async fn lists_and_shows_seeded_workshops() {
        let (app, _) = test_app().await;
        let (status, _, html) = send(&app, get("/workshops?q=tsume", "")).await;
        assert_eq!(status, StatusCode::OK);
        assert!(html.contains("Tsume Shogi Clinic") && !html.contains("Opening Theory"));
        let (status, _, html) = send(&app, get("/workshops/1", "")).await;
        assert_eq!(status, StatusCode::OK);
        assert!(html.contains("Remaining seats: 1"));
        assert_eq!(send(&app, get("/workshops/999", "")).await.0, StatusCode::NOT_FOUND);
    }

    #[tokio::test]
    async fn refuses_writes_without_a_csrf_token() {
        let (app, _) = test_app().await;
        let (cookie, _) = sign_in(&app, "mei@example.test").await;
        let (status, _, _) = send(&app, post_form("/workshops/1/bookings", &cookie, String::new())).await;
        assert_eq!(status, StatusCode::FORBIDDEN);
    }

    #[tokio::test]
    async fn books_through_the_form_and_answers_409_twice() {
        let (app, _) = test_app().await;
        let (cookie, token) = sign_in(&app, "mei@example.test").await;
        let (status, headers, _) = send(&app, post_form("/workshops/1/bookings", &cookie, format!("_csrf={token}"))).await;
        assert_eq!((status, headers[header::LOCATION].to_str().unwrap()), (StatusCode::SEE_OTHER, "/bookings"));
        let (status, _, html) = send(&app, post_form("/workshops/1/bookings", &cookie, format!("_csrf={token}"))).await;
        assert_eq!(status, StatusCode::CONFLICT);
        assert!(html.contains("already booked"));
    }

    #[tokio::test]
    async fn api_answers_401_before_csrf_and_400_for_bad_json() {
        let (app, _) = test_app().await;
        let request = |cookie: &str, token: &str, body: &str| {
            axum::http::Request::post("/api/workshops/1/bookings")
                .header("cookie", cookie)
                .header("x-csrf-token", token)
                .header("content-type", "application/json")
                .body(Body::from(body.to_string()))
                .unwrap()
        };
        let (status, _, body) = send(&app, request("", "", "")).await;
        assert_eq!((status, body.as_str()), (StatusCode::UNAUTHORIZED, r#"{"error":"unauthorized"}"#));
        let (cookie, token) = sign_in(&app, "mei@example.test").await;
        assert_eq!(send(&app, request(&cookie, &token, "{oops")).await.0, StatusCode::BAD_REQUEST);
        let (status, _, body) = send(&app, request(&cookie, &token, "")).await;
        assert_eq!(status, StatusCode::CREATED, "{body}");
    }

    #[tokio::test]
    async fn conditional_get_answers_304() {
        let (app, _) = test_app().await;
        let (_, headers, _) = send(&app, get("/api/workshops/1", "")).await;
        let etag = headers[header::ETAG].to_str().unwrap().to_string();
        let request = axum::http::Request::get("/api/workshops/1").header("if-none-match", &etag).body(Body::empty()).unwrap();
        assert_eq!(send(&app, request).await.0, StatusCode::NOT_MODIFIED);
    }

    #[tokio::test]
    async fn last_seat_race_has_one_winner() {
        let (_, pool) = test_app().await;
        // Workshop 1 has one seat; users 2 and 3 race for it.
        let (a, b) = tokio::join!(models::book(&pool, 1, 2), models::book(&pool, 1, 3));
        let mut outcomes = [a.unwrap().is_ok(), b.unwrap().is_ok()];
        outcomes.sort();
        assert_eq!(outcomes, [false, true]);
    }

    #[test]
    fn parses_form_times_and_poster_signatures() {
        assert_eq!(parse_starts_at("2031-01-02T10:30").as_deref(), Some("2031-01-02T10:30:00Z"));
        assert_eq!(parse_starts_at("soon"), None);
        assert_eq!(poster_extension(b"\x89PNG\r\n\x1a\n...."), Some("png"));
        assert_eq!(poster_extension(b"\xff\xd8\xff\xe0"), Some("jpg"));
        assert_eq!(poster_extension(b"GIF89a"), None);
    }
}
