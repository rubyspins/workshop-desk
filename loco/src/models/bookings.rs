pub use super::_entities::bookings::{ActiveModel, Column, Entity, Model};
use super::_entities::{confirmations, workshops};
use loco_rs::model::ModelResult;
use sea_orm::{
    entity::prelude::*, ActiveValue::Set, QueryOrder, SqlErr, SqliteTransactionMode, TransactionOptions,
    TransactionTrait,
};
use serde::Serialize;

/// Why a booking was refused; `code` is the JSON error code.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Refusal {
    NotFound,
    AlreadyBooked,
    SoldOut,
    NotBookable,
}

impl Refusal {
    #[must_use]
    pub fn code(self) -> &'static str {
        match self {
            Self::NotFound => "not_found",
            Self::AlreadyBooked => "already_booked",
            Self::SoldOut => "sold_out",
            Self::NotBookable => "not_bookable",
        }
    }

    #[must_use]
    pub fn status(self) -> u16 {
        match self {
            Self::NotFound => 404,
            Self::AlreadyBooked | Self::SoldOut => 409,
            Self::NotBookable => 422,
        }
    }

    #[must_use]
    pub fn message(self) -> &'static str {
        match self {
            Self::NotFound => "That workshop does not exist.",
            Self::AlreadyBooked => "You already have a seat at this workshop.",
            Self::SoldOut => "Sorry, this workshop is sold out.",
            Self::NotBookable => "This workshop can no longer be booked.",
        }
    }
}

/// A row of "My Bookings".
#[derive(Debug, Serialize)]
pub struct MyBooking {
    pub id: i64,
    pub workshop_id: i64,
    pub title: String,
    pub starts_human: String,
}
pub type Bookings = Entity;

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

impl Entity {
    /// Books a seat. One `BEGIN IMMEDIATE` transaction takes SQLite's write lock before it
    /// reads the count, so two requests for the last seat cannot both see it free. The
    /// confirmation (outbox) row is written in the same transaction.
    ///
    /// # Errors
    ///
    /// On a database error other than the unique index refusing a second booking.
    pub async fn book(
        db: &DatabaseConnection,
        workshop_id: i64,
        user_id: i64,
    ) -> ModelResult<std::result::Result<(Model, confirmations::Model), Refusal>> {
        let txn = db
            .begin_with_options(TransactionOptions {
                sqlite_transaction_mode: Some(SqliteTransactionMode::Immediate),
                ..Default::default()
            })
            .await?;
        let Some(workshop) = workshops::Entity::find_by_id(workshop_id).one(&txn).await? else {
            return Ok(Err(Refusal::NotFound));
        };
        if !workshop.is_bookable() {
            return Ok(Err(Refusal::NotBookable));
        }
        let mine = Self::find()
            .filter(Column::WorkshopId.eq(workshop_id))
            .filter(Column::UserId.eq(user_id))
            .one(&txn)
            .await?;
        if mine.is_some() {
            return Ok(Err(Refusal::AlreadyBooked));
        }
        if workshop.booked(&txn).await? >= workshop.capacity {
            return Ok(Err(Refusal::SoldOut));
        }
        let inserted = ActiveModel { workshop_id: Set(workshop_id), user_id: Set(user_id), ..Default::default() }
            .insert(&txn)
            .await;
        let booking = match inserted {
            Ok(booking) => booking,
            Err(e) if matches!(e.sql_err(), Some(SqlErr::UniqueConstraintViolation(_))) => {
                return Ok(Err(Refusal::AlreadyBooked));
            }
            Err(e) => return Err(e.into()),
        };
        let confirmation = confirmations::ActiveModel { booking_id: Set(booking.id), ..Default::default() }
            .insert(&txn)
            .await?;
        txn.commit().await?;
        Ok(Ok((booking, confirmation)))
    }

    /// # Errors
    ///
    /// On a database error.
    pub async fn mine(db: &DatabaseConnection, user_id: i64) -> ModelResult<Vec<MyBooking>> {
        let rows = Self::find()
            .filter(Column::UserId.eq(user_id))
            .find_also_related(workshops::Entity)
            .order_by_asc(Column::Id)
            .all(db)
            .await?;
        Ok(rows
            .into_iter()
            .filter_map(|(b, w)| {
                w.map(|w| MyBooking {
                    id: b.id,
                    workshop_id: w.id,
                    title: w.title,
                    starts_human: super::workshops::human(&w.starts_at),
                })
            })
            .collect())
    }
}
