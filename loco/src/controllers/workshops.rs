//! Workshops: public list and detail, organizer create / edit / cancel.
use crate::{
    common::settings::Settings,
    models::{
        users,
        workshops::{self, WorkshopForm, PER_PAGE},
    },
    views::desk,
};
use axum::{
    extract::{FromRequest, Multipart, Request},
    http::{header, StatusCode},
};
use loco_rs::prelude::*;
use serde::Deserialize;
use serde_json::json;
use std::collections::HashMap;

#[derive(Debug, Deserialize)]
pub struct ListQuery {
    #[serde(default)]
    q: String,
    page: Option<String>,
}

fn list_href(q: &str, page: u64) -> String {
    let mut href = format!("/workshops?page={page}");
    if !q.is_empty() {
        href.push_str("&q=");
        href.push_str(&url_escape(q));
    }
    href
}

fn url_escape(text: &str) -> String {
    text.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => (b as char).to_string(),
            _ => format!("%{b:02X}"),
        })
        .collect()
}

#[debug_handler]
async fn index(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    MaybeCurrentUser(user): MaybeCurrentUser<users::Model>,
    Query(query): Query<ListQuery>,
) -> Result<Response> {
    let q = query.q.trim().to_string();
    let page = query.page.and_then(|p| p.parse::<u64>().ok()).filter(|p| *p >= 1).unwrap_or(1);
    let (rows, more) = workshops::Entity::page(&ctx.db, &q, page).await?;
    desk::page(&v, StatusCode::OK, "workshops/index.html", user.as_ref(), json!({
        "workshops": rows, "q": q, "per_page": PER_PAGE,
        "prev_href": (page > 1).then(|| list_href(&q, page - 1)),
        "next_href": more.then(|| list_href(&q, page + 1)),
    }))
}

#[debug_handler]
async fn show(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    MaybeCurrentUser(user): MaybeCurrentUser<users::Model>,
    Path(id): Path<String>,
) -> Result<Response> {
    let found = match id.parse::<i64>() {
        Ok(id) => workshops::Entity::listing(&ctx.db, id).await?,
        Err(_) => None,
    };
    let Some((_, workshop)) = found else { return desk::not_found(&v, user.as_ref()) };
    desk::page(&v, StatusCode::OK, "workshops/show.html", user.as_ref(), json!({"workshop": workshop}))
}

#[debug_handler]
async fn poster(State(ctx): State<AppContext>, Path(id): Path<String>) -> Result<Response> {
    let Ok(id) = id.parse::<i64>() else { return Ok(StatusCode::NOT_FOUND.into_response()) };
    let Some(name) = workshops::Entity::find_by_id(id).one(&ctx.db).await?.and_then(|w| w.poster) else {
        return Ok(StatusCode::NOT_FOUND.into_response());
    };
    let settings = Settings::from_ctx(&ctx)?;
    let Ok(bytes) = tokio::fs::read(format!("{}/posters/{name}", settings.storage_dir)).await else {
        return Ok(StatusCode::NOT_FOUND.into_response());
    };
    let kind = if name.ends_with(".png") { "image/png" } else { "image/jpeg" };
    Ok(([(header::CONTENT_TYPE, kind), (header::CACHE_CONTROL, "public, max-age=300")], bytes).into_response())
}

/// The organizer behind a request, or the 403 page for anyone else. Signed-out visitors
/// never get here: `CurrentUser` sends them to `/login`.
fn organizer(v: &TeraView, user: &users::Model) -> std::result::Result<(), Result<Response>> {
    if user.is_organizer() { Ok(()) } else { Err(desk::forbidden(v, Some(user))) }
}

fn form_page(v: &TeraView, status: StatusCode, user: &users::Model, id: Option<i64>, form: &WorkshopForm, errors: &[String]) -> Result<Response> {
    desk::page(v, status, "workshops/form.html", Some(user), json!({
        "heading": if id.is_some() { "Edit workshop" } else { "New workshop" },
        "action": id.map_or_else(|| "/workshops".to_string(), |id| format!("/workshops/{id}")),
        "form": form, "errors": errors,
    }))
}

#[debug_handler(state = AppContext)]
async fn new(ViewEngine(v): ViewEngine<TeraView>, CurrentUser(user): CurrentUser<users::Model>) -> Result<Response> {
    if let Err(denied) = organizer(&v, &user) {
        return denied;
    }
    form_page(&v, StatusCode::OK, &user, None, &WorkshopForm { capacity: "10".into(), ..Default::default() }, &[])
}

#[debug_handler]
async fn edit(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    CurrentUser(user): CurrentUser<users::Model>,
    Path(id): Path<String>,
) -> Result<Response> {
    if let Err(denied) = organizer(&v, &user) {
        return denied;
    }
    let found = match id.parse::<i64>() {
        Ok(id) => workshops::Entity::listing(&ctx.db, id).await?,
        Err(_) => None,
    };
    let Some((w, l)) = found else { return desk::not_found(&v, Some(&user)) };
    let form = WorkshopForm { title: w.title, starts_at: l.starts_input, capacity: w.capacity.to_string(), poster: None };
    form_page(&v, StatusCode::OK, &user, Some(w.id), &form, &[])
}

/// Browsers send this form as multipart (it has a file input); without a poster it may also
/// arrive url-encoded. Axum's `Form` and `Multipart` each take one content type.
async fn read_form(request: Request) -> Result<WorkshopForm> {
    let multipart = request
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("multipart/form-data"));
    if !multipart {
        let Form(fields) = Form::<HashMap<String, String>>::from_request(request, &())
            .await
            .map_err(|e| Error::BadRequest(e.to_string()))?;
        let get = |k: &str| fields.get(k).cloned().unwrap_or_default();
        return Ok(WorkshopForm { title: get("title"), starts_at: get("starts_at"), capacity: get("capacity"), poster: None });
    }
    let mut multipart = Multipart::from_request(request, &()).await.map_err(|e| Error::BadRequest(e.to_string()))?;
    let mut form = WorkshopForm::default();
    while let Some(field) = multipart.next_field().await.map_err(|e| Error::BadRequest(e.to_string()))? {
        let name = field.name().unwrap_or_default().to_string();
        let has_file = field.file_name().is_some_and(|f| !f.is_empty());
        let bytes = field.bytes().await.map_err(|e| Error::BadRequest(e.to_string()))?;
        let text = || String::from_utf8_lossy(&bytes).to_string();
        match name.as_str() {
            "title" => form.title = text(),
            "starts_at" => form.starts_at = text(),
            "capacity" => form.capacity = text(),
            "poster" if has_file && !bytes.is_empty() => form.poster = Some(bytes.to_vec()),
            _ => {}
        }
    }
    Ok(form)
}

async fn save(ctx: &AppContext, v: &TeraView, user: &users::Model, id: Option<i64>, request: Request) -> Result<Response> {
    if let Err(denied) = organizer(v, user) {
        return denied;
    }
    let existing = match id {
        Some(id) => match workshops::Entity::find_by_id(id).one(&ctx.db).await? {
            Some(w) => Some(w),
            None => return desk::not_found(v, Some(user)),
        },
        None => None,
    };
    let form = read_form(request).await?;
    let booked = match &existing {
        Some(w) => w.booked(&ctx.db).await?,
        None => 0,
    };
    let input = match form.validate(booked) {
        Ok(input) => input,
        Err(errors) => return form_page(v, StatusCode::UNPROCESSABLE_ENTITY, user, id, &form, &errors),
    };
    let poster = match (input.poster_ext, &form.poster) {
        (Some(ext), Some(bytes)) => {
            let dir = format!("{}/posters", Settings::from_ctx(ctx)?.storage_dir);
            tokio::fs::create_dir_all(&dir).await?;
            let name = format!("{}.{ext}", uuid::Uuid::new_v4().simple());
            tokio::fs::write(format!("{dir}/{name}"), bytes).await?;
            Some(name)
        }
        _ => None,
    };
    let mut row = existing.map_or_else(workshops::ActiveModel::new, Into::into);
    row.title = Set(input.title);
    row.starts_at = Set(input.starts_at.into());
    row.capacity = Set(input.capacity);
    if poster.is_some() {
        row.poster = Set(poster);
    }
    let saved = if id.is_some() { row.update(&ctx.db).await? } else { row.insert(&ctx.db).await? };
    if id.is_some() {
        crate::controllers::live::changed(ctx, saved.id);
    }
    Ok(desk::see_other(&format!("/workshops/{}", saved.id)))
}

#[debug_handler]
async fn create(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    CurrentUser(user): CurrentUser<users::Model>,
    request: Request,
) -> Result<Response> {
    save(&ctx, &v, &user, None, request).await
}

#[debug_handler]
async fn update(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    CurrentUser(user): CurrentUser<users::Model>,
    Path(id): Path<String>,
    request: Request,
) -> Result<Response> {
    let Ok(id) = id.parse::<i64>() else { return desk::not_found(&v, Some(&user)) };
    save(&ctx, &v, &user, Some(id), request).await
}

#[debug_handler]
async fn cancel(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    CurrentUser(user): CurrentUser<users::Model>,
    Path(id): Path<String>,
) -> Result<Response> {
    if let Err(denied) = organizer(&v, &user) {
        return denied;
    }
    let found = match id.parse::<i64>() {
        Ok(id) => workshops::Entity::find_by_id(id).one(&ctx.db).await?,
        Err(_) => None,
    };
    let Some(w) = found else { return desk::not_found(&v, Some(&user)) };
    let id = w.id;
    let mut row: workshops::ActiveModel = w.into();
    row.canceled_at = Set(Some(chrono::Utc::now().into()));
    row.update(&ctx.db).await?;
    Ok(desk::see_other(&format!("/workshops/{id}")))
}

pub fn routes() -> Routes {
    Routes::new()
        .add("/workshops", get(index).post(create))
        .add("/workshops/new", get(new))
        .add("/workshops/{id}", get(show).post(update))
        .add("/workshops/{id}/edit", get(edit))
        .add("/workshops/{id}/poster", get(poster))
        .add("/workshops/{id}/cancel", post(cancel))
}

