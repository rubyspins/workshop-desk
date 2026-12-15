//! `cargo loco task reset`: empties the tables, the poster storage and the mail sink, then
//! loads `contract/seed.json` with its fixed ids (`+7d`-style times resolved against now).
use crate::{
    common::settings::Settings,
    models::_entities::{bookings, confirmations, users, workshops},
};
use chrono::{Duration, Utc};
use loco_rs::{hash, prelude::*};
use sea_orm::{ConnectionTrait, TransactionTrait};
use serde::Deserialize;

#[derive(Deserialize)]
struct Seed {
    password: String,
    users: Vec<SeedUser>,
    workshops: Vec<SeedWorkshop>,
    bookings: Vec<SeedBooking>,
}

#[derive(Deserialize)]
struct SeedUser {
    id: i64,
    email: String,
    name: String,
    role: String,
}

#[derive(Deserialize)]
struct SeedWorkshop {
    id: i64,
    title: String,
    starts_at: String,
    capacity: i64,
}

#[derive(Deserialize)]
struct SeedBooking {
    id: i64,
    workshop_id: i64,
    user_id: i64,
}

/// `+7d` / `-7d` → now ± days, at a whole minute.
fn offset(spec: &str) -> Result<chrono::DateTime<Utc>> {
    let days: i64 = spec.trim_end_matches('d').parse().map_err(|_| Error::string(&format!("bad offset {spec}")))?;
    let now = Utc::now() + Duration::days(days);
    Ok(now - Duration::seconds(i64::from(chrono::Timelike::second(&now))) - Duration::nanoseconds(i64::from(chrono::Timelike::nanosecond(&now))))
}

pub struct Reset;
#[async_trait]
impl Task for Reset {
    fn task(&self) -> TaskInfo {
        TaskInfo { name: "reset".to_string(), detail: "Recreate the demo data from contract/seed.json".to_string() }
    }

    async fn run(&self, ctx: &AppContext, _vars: &task::Vars) -> Result<()> {
        if ctx.environment == loco_rs::environment::Environment::Production
            && std::env::var("WORKSHOP_ALLOW_RESET").as_deref() != Ok("1")
        {
            return Err(Error::string("reset refuses production (set WORKSHOP_ALLOW_RESET=1 for a demo)"));
        }
        let settings = Settings::from_ctx(ctx)?;
        let seed: Seed = serde_json::from_str(&std::fs::read_to_string(&settings.seed_path)?)?;
        let digest = hash::hash_password(&seed.password).map_err(|e| Error::string(&e.to_string()))?;

        let txn = ctx.db.begin().await?;
        for table in ["confirmations", "bookings", "workshops", "users", "sqlite_sequence"] {
            txn.execute_unprepared(&format!("DELETE FROM {table}")).await?;
        }
        txn.execute_unprepared("DELETE FROM loco_sessions").await.ok(); // created on first use
        for u in seed.users {
            users::ActiveModel {
                id: Set(u.id),
                email: Set(u.email),
                name: Set(u.name),
                role: Set(u.role),
                password: Set(digest.clone()),
                ..Default::default()
            }
            .insert(&txn)
            .await?;
        }
        for w in seed.workshops {
            workshops::ActiveModel {
                id: Set(w.id),
                title: Set(w.title),
                starts_at: Set(offset(&w.starts_at)?.into()),
                capacity: Set(w.capacity),
                ..Default::default()
            }
            .insert(&txn)
            .await?;
        }
        for b in seed.bookings {
            bookings::ActiveModel { id: Set(b.id), workshop_id: Set(b.workshop_id), user_id: Set(b.user_id), ..Default::default() }
                .insert(&txn)
                .await?;
            // Seeded bookings were confirmed long ago: no mail for them.
            confirmations::ActiveModel {
                booking_id: Set(b.id),
                status: Set("sent".to_string()),
                attempts: Set(1),
                sent_at: Set(Some(Utc::now().into())),
                ..Default::default()
            }
            .insert(&txn)
            .await?;
        }
        txn.commit().await?;

        for dir in [&settings.storage_dir, &settings.mail_sink_dir] {
            let _ = std::fs::remove_dir_all(dir);
            std::fs::create_dir_all(dir)?;
        }
        println!("reset: seeded from {}", settings.seed_path);
        Ok(())
    }
}
