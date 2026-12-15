pub use super::_entities::workshops::{ActiveModel, Column, Entity, Model};
use super::_entities::bookings;
use chrono::{DateTime, Utc};
use loco_rs::model::ModelResult;
use sea_orm::{entity::prelude::*, sea_query::{Expr, ExprTrait, Func, LikeExpr}, QueryOrder, QuerySelect};
use serde::Serialize;
use std::collections::HashMap;

pub const PER_PAGE: u64 = 10;
pub type Workshops = Entity;

#[async_trait::async_trait]
impl ActiveModelBehavior for ActiveModel {
    async fn before_save<C>(self, _db: &C, insert: bool) -> std::result::Result<Self, DbErr>
    where
        C: ConnectionTrait,
    {
        if !insert && self.updated_at.is_unchanged() {
            let mut this = self;
            this.updated_at = sea_orm::ActiveValue::Set(chrono::Utc::now().into());
            Ok(this)
        } else {
            Ok(self)
        }
    }
}

/// `YYYY-MM-DDTHH:MM:SSZ`, the contract's wire format.
#[must_use]
pub fn iso(t: &DateTimeWithTimeZone) -> String {
    t.with_timezone(&Utc).format("%Y-%m-%dT%H:%M:%SZ").to_string()
}

#[must_use]
pub fn human(t: &DateTimeWithTimeZone) -> String {
    t.with_timezone(&Utc).format("%Y-%m-%d %H:%M UTC").to_string()
}

/// What the views and the API need: the row plus its booked count.
#[derive(Debug, Clone, Serialize)]
pub struct Listing {
    pub id: i64,
    pub title: String,
    pub starts_at: String,
    pub starts_human: String,
    pub starts_input: String,
    pub capacity: i64,
    pub booked: i64,
    pub remaining: i64,
    pub canceled: bool,
    pub poster: bool,
    pub room: Option<String>,
    pub etag: String,
}

impl Model {
    #[must_use]
    pub fn is_bookable(&self) -> bool {
        self.canceled_at.is_none() && self.starts_at.with_timezone(&Utc) > Utc::now()
    }

    #[must_use]
    pub fn listing(&self, booked: i64) -> Listing {
        let remaining = Ord::max(self.capacity - booked, 0);
        Listing {
            id: self.id,
            title: self.title.clone(),
            starts_at: iso(&self.starts_at),
            starts_human: human(&self.starts_at),
            starts_input: self.starts_at.with_timezone(&Utc).format("%Y-%m-%dT%H:%M").to_string(),
            capacity: self.capacity,
            booked,
            remaining,
            canceled: self.canceled_at.is_some(),
            poster: self.poster.is_some(),
            room: self.room.clone(),
            etag: format!("\"workshop-{}-{}-{remaining}-v1\"", self.id, self.updated_at.timestamp_micros()),
        }
    }

    /// # Errors
    ///
    /// On a database error.
    pub async fn booked<C: ConnectionTrait>(&self, db: &C) -> ModelResult<i64> {
        let n = bookings::Entity::find().filter(bookings::Column::WorkshopId.eq(self.id)).count(db).await?;
        Ok(i64::try_from(n).unwrap_or(i64::MAX))
    }
}

impl Entity {
    /// One workshop with its booked count.
    ///
    /// # Errors
    ///
    /// On a database error.
    pub async fn listing(db: &DatabaseConnection, id: i64) -> ModelResult<Option<(Model, Listing)>> {
        let Some(w) = Self::find_by_id(id).one(db).await? else { return Ok(None) };
        let booked = w.booked(db).await?;
        let listing = w.listing(booked);
        Ok(Some((w, listing)))
    }

    /// A page of the list (by start time), with a title search, and whether another page follows.
    ///
    /// # Errors
    ///
    /// On a database error.
    pub async fn page(db: &DatabaseConnection, q: &str, page: u64) -> ModelResult<(Vec<Listing>, bool)> {
        let mut query = Self::find().order_by_asc(Column::StartsAt).order_by_asc(Column::Id);
        if !q.is_empty() {
            let pattern = format!("%{}%", q.to_lowercase().replace('\\', "\\\\").replace('%', "\\%").replace('_', "\\_"));
            query = query.filter(
                Expr::expr(Func::lower(Expr::col(Column::Title))).like(LikeExpr::new(pattern).escape('\\')),
            );
        }
        let mut rows = query.offset((page - 1) * PER_PAGE).limit(PER_PAGE + 1).all(db).await?;
        let more = rows.len() as u64 > PER_PAGE;
        rows.truncate(PER_PAGE as usize);
        let ids: Vec<i64> = rows.iter().map(|w| w.id).collect();
        let counts: HashMap<i64, i64> = bookings::Entity::find()
            .select_only()
            .column(bookings::Column::WorkshopId)
            .column_as(bookings::Column::Id.count(), "n")
            .filter(bookings::Column::WorkshopId.is_in(ids))
            .group_by(bookings::Column::WorkshopId)
            .into_tuple::<(i64, i64)>()
            .all(db)
            .await?
            .into_iter()
            .collect();
        let listings = rows.iter().map(|w| w.listing(counts.get(&w.id).copied().unwrap_or(0))).collect();
        Ok((listings, more))
    }
}

/// Form input for create and update, before validation.
#[derive(Debug, Default, Clone, Serialize)]
pub struct WorkshopForm {
    pub title: String,
    pub starts_at: String,
    pub capacity: String,
    #[serde(skip)]
    pub poster: Option<Vec<u8>>,
}

/// Validated values.
#[derive(Debug)]
pub struct WorkshopInput {
    pub title: String,
    pub starts_at: DateTime<Utc>,
    pub capacity: i64,
    pub poster_ext: Option<&'static str>,
}

pub const MAX_POSTER: usize = 2 * 1024 * 1024;

#[must_use]
pub fn parse_starts_at(text: &str) -> Option<DateTime<Utc>> {
    let text = text.trim().trim_end_matches('Z').replace(' ', "T");
    let fmt = if text.len() == 16 { "%Y-%m-%dT%H:%M" } else { "%Y-%m-%dT%H:%M:%S" };
    chrono::NaiveDateTime::parse_from_str(&text, fmt).ok().map(|t| t.and_utc())
}

#[must_use]
pub fn poster_extension(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("png")
    } else if bytes.starts_with(b"\xff\xd8\xff") {
        Some("jpg")
    } else {
        None
    }
}

impl WorkshopForm {
    /// The contract's rules; `booked` is the current booking count when editing.
    ///
    /// # Errors
    ///
    /// The messages to show, in form order.
    pub fn validate(&self, booked: i64) -> std::result::Result<WorkshopInput, Vec<String>> {
        let mut errors = vec![];
        let title = self.title.trim().to_string();
        if title.is_empty() {
            errors.push("Title is required".to_string());
        }
        if title.chars().count() > 120 {
            errors.push("Title is at most 120 characters".to_string());
        }
        let starts_at = parse_starts_at(&self.starts_at);
        if starts_at.is_none() {
            errors.push("Starts at must look like 2026-12-20T10:00 (UTC)".to_string());
        }
        let capacity = self.capacity.trim().parse::<i64>().ok().filter(|c| (1..=500).contains(c));
        match capacity {
            None => errors.push("Capacity must be a whole number from 1 to 500".to_string()),
            Some(c) if c < booked => errors.push(format!("Capacity cannot be below the {booked} seats already booked")),
            Some(_) => {}
        }
        let mut poster_ext = None;
        if let Some(bytes) = &self.poster {
            if bytes.len() > MAX_POSTER {
                errors.push("Poster must be 2 MiB or smaller".to_string());
            } else if let Some(ext) = poster_extension(bytes) {
                poster_ext = Some(ext);
            } else {
                errors.push("Poster must be a PNG or JPEG image".to_string());
            }
        }
        match (errors.is_empty(), starts_at, capacity) {
            (true, Some(starts_at), Some(capacity)) => Ok(WorkshopInput { title, starts_at, capacity, poster_ext }),
            _ => Err(errors),
        }
    }
}
