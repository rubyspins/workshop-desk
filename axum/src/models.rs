//! Rows and queries. SQL is written out; SQLx maps rows with `FromRow`.
use crate::db::now;
use anyhow::Result;
use argon2::{PasswordHash, PasswordVerifier};
use sqlx::{FromRow, SqlitePool};

#[derive(Clone, Debug, FromRow)]
pub struct User {
    pub id: i64,
    #[allow(dead_code)] // loaded with the row; templates show the name
    pub email: String,
    pub name: String,
    pub password_digest: String,
    pub role: String,
}

impl User {
    pub fn is_organizer(&self) -> bool {
        self.role == "organizer"
    }
    pub fn is_member(&self) -> bool {
        self.role == "member"
    }
}

pub async fn find_user(pool: &SqlitePool, id: i64) -> Result<Option<User>> {
    Ok(sqlx::query_as("SELECT * FROM users WHERE id = ?").bind(id).fetch_optional(pool).await?)
}

pub async fn authenticate(pool: &SqlitePool, email: &str, password: &str) -> Result<Option<User>> {
    let user: Option<User> = sqlx::query_as("SELECT * FROM users WHERE email = ?")
        .bind(email.trim().to_lowercase())
        .fetch_optional(pool)
        .await?;
    Ok(user.filter(|u| {
        PasswordHash::new(&u.password_digest)
            .map(|hash| argon2::Argon2::default().verify_password(password.as_bytes(), &hash).is_ok())
            .unwrap_or(false)
    }))
}

#[derive(Clone, Debug, FromRow)]
pub struct Workshop {
    pub id: i64,
    pub title: String,
    pub starts_at: String,
    pub capacity: i64,
    pub canceled_at: Option<String>,
    pub poster: Option<String>,
    pub room: Option<String>,
    pub updated_at: String,
    pub booked: i64,
}

impl Workshop {
    pub fn remaining(&self) -> i64 {
        self.capacity - self.booked
    }
    pub fn canceled(&self) -> bool {
        self.canceled_at.is_some()
    }
    /// Times are stored as `YYYY-MM-DDTHH:MM:SSZ`, so string order is time order.
    pub fn bookable(&self) -> bool {
        !self.canceled() && self.starts_at > now()
    }
    pub fn starts_human(&self) -> String {
        human(&self.starts_at)
    }
    pub fn starts_input(&self) -> String {
        self.starts_at.get(..16).unwrap_or_default().to_string()
    }
}

pub fn human(iso: &str) -> String {
    format!("{} {} UTC", iso.get(..10).unwrap_or(iso), iso.get(11..16).unwrap_or(""))
}

/// The workshop columns plus its booked count. A macro, so queries stay `&'static str`
/// (SQLx 0.9 refuses runtime-built SQL without `AssertSqlSafe`).
macro_rules! select_workshop {
    () => {
        "SELECT w.id, w.title, w.starts_at, w.capacity, w.canceled_at, w.poster, w.room, w.updated_at, \
         (SELECT count(*) FROM bookings b WHERE b.workshop_id = w.id) AS booked FROM workshops w"
    };
}

pub const PER_PAGE: i64 = 10;

pub async fn find_workshop(pool: &SqlitePool, id: i64) -> Result<Option<Workshop>> {
    Ok(sqlx::query_as(concat!(select_workshop!(), " WHERE w.id = ?")).bind(id).fetch_optional(pool).await?)
}

/// One page of the list plus whether another page follows.
pub async fn workshop_page(pool: &SqlitePool, q: &str, page: i64) -> Result<(Vec<Workshop>, bool)> {
    let pattern = format!("%{}%", q.replace('\\', "\\\\").replace('%', "\\%").replace('_', "\\_"));
    let mut rows: Vec<Workshop> = sqlx::query_as(concat!(
        select_workshop!(),
        " WHERE ? = '' OR lower(w.title) LIKE lower(?) ESCAPE '\\' ORDER BY w.starts_at, w.id LIMIT ? OFFSET ?"
    ))
    .bind(q)
    .bind(pattern)
    .bind(PER_PAGE + 1)
    .bind((page - 1) * PER_PAGE)
    .fetch_all(pool)
    .await?;
    let more = rows.len() as i64 > PER_PAGE;
    rows.truncate(PER_PAGE as usize);
    Ok((rows, more))
}

pub struct WorkshopInput {
    pub title: String,
    pub starts_at: String,
    pub capacity: i64,
    pub poster: Option<String>,
}

pub async fn create_workshop(pool: &SqlitePool, input: &WorkshopInput) -> Result<i64> {
    let stamp = now();
    let id = sqlx::query(
        "INSERT INTO workshops (title, starts_at, capacity, poster, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
    )
    .bind(&input.title)
    .bind(&input.starts_at)
    .bind(input.capacity)
    .bind(&input.poster)
    .bind(&stamp)
    .bind(&stamp)
    .execute(pool)
    .await?
    .last_insert_rowid();
    Ok(id)
}

pub async fn update_workshop(pool: &SqlitePool, id: i64, input: &WorkshopInput) -> Result<()> {
    sqlx::query(
        "UPDATE workshops SET title = ?, starts_at = ?, capacity = ?, poster = coalesce(?, poster), updated_at = ? \
         WHERE id = ?",
    )
    .bind(&input.title)
    .bind(&input.starts_at)
    .bind(input.capacity)
    .bind(&input.poster)
    .bind(now())
    .bind(id)
    .execute(pool)
    .await?;
    Ok(())
}

pub async fn cancel_workshop(pool: &SqlitePool, id: i64) -> Result<()> {
    let stamp = now();
    sqlx::query("UPDATE workshops SET canceled_at = ?, updated_at = ? WHERE id = ?")
        .bind(&stamp)
        .bind(&stamp)
        .bind(id)
        .execute(pool)
        .await?;
    Ok(())
}

#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    NotFound,
    NotBookable,
    AlreadyBooked,
    SoldOut,
}

impl Refusal {
    pub fn code(&self) -> &'static str {
        match self {
            Refusal::NotFound => "not_found",
            Refusal::NotBookable => "not_bookable",
            Refusal::AlreadyBooked => "already_booked",
            Refusal::SoldOut => "sold_out",
        }
    }
}

/// BEGIN IMMEDIATE: the capacity check and the insert hold SQLite's write lock together.
/// The pending confirmation (outbox row) commits with the booking.
pub async fn book(pool: &SqlitePool, workshop_id: i64, user_id: i64) -> Result<Result<i64, Refusal>> {
    let mut tx = pool.begin_with("BEGIN IMMEDIATE").await?;
    let Some(workshop) = sqlx::query_as::<_, Workshop>(concat!(select_workshop!(), " WHERE w.id = ?"))
        .bind(workshop_id)
        .fetch_optional(&mut *tx)
        .await?
    else {
        return Ok(Err(Refusal::NotFound));
    };
    if !workshop.bookable() {
        return Ok(Err(Refusal::NotBookable));
    }
    let mine: i64 = sqlx::query_scalar("SELECT count(*) FROM bookings WHERE workshop_id = ? AND user_id = ?")
        .bind(workshop_id)
        .bind(user_id)
        .fetch_one(&mut *tx)
        .await?;
    if mine > 0 {
        return Ok(Err(Refusal::AlreadyBooked));
    }
    if workshop.remaining() <= 0 {
        return Ok(Err(Refusal::SoldOut));
    }
    let stamp = now();
    let id = sqlx::query("INSERT INTO bookings (workshop_id, user_id, created_at) VALUES (?, ?, ?)")
        .bind(workshop_id)
        .bind(user_id)
        .bind(&stamp)
        .execute(&mut *tx)
        .await?
        .last_insert_rowid();
    sqlx::query("INSERT INTO confirmations (booking_id, created_at) VALUES (?, ?)")
        .bind(id)
        .bind(&stamp)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(Ok(id))
}

#[derive(Debug, FromRow)]
pub struct Booking {
    pub id: i64,
    pub user_id: i64,
    pub workshop_id: i64,
}

#[derive(Debug, FromRow)]
pub struct MyBooking {
    pub id: i64,
    pub workshop_id: i64,
    pub title: String,
    pub starts_at: String,
}

impl MyBooking {
    pub fn starts_human(&self) -> String {
        human(&self.starts_at)
    }
}

pub async fn find_booking(pool: &SqlitePool, id: i64) -> Result<Option<Booking>> {
    Ok(sqlx::query_as("SELECT id, user_id, workshop_id FROM bookings WHERE id = ?")
        .bind(id)
        .fetch_optional(pool)
        .await?)
}

pub async fn bookings_for(pool: &SqlitePool, user_id: i64) -> Result<Vec<MyBooking>> {
    Ok(sqlx::query_as(
        "SELECT b.id, b.workshop_id, w.title, w.starts_at FROM bookings b JOIN workshops w ON w.id = b.workshop_id \
         WHERE b.user_id = ? ORDER BY w.starts_at, b.id",
    )
    .bind(user_id)
    .fetch_all(pool)
    .await?)
}

pub async fn delete_booking(pool: &SqlitePool, id: i64) -> Result<()> {
    sqlx::query("DELETE FROM bookings WHERE id = ?").bind(id).execute(pool).await?;
    Ok(())
}

pub async fn count_bookings(pool: &SqlitePool, workshop_id: i64) -> Result<i64> {
    Ok(sqlx::query_scalar("SELECT count(*) FROM bookings WHERE workshop_id = ?")
        .bind(workshop_id)
        .fetch_one(pool)
        .await?)
}
