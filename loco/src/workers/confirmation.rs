//! Delivers a booking confirmation. Enqueued by the booking request after its transaction
//! commits; Loco's queue retries a failed attempt (`max_retries`, `retry_backoff`).
//!
//! Workaround: Loco's mailer sends over SMTP (or a stub), its `Args.headers` cannot carry
//! `X-Booking-Id`, and its template renderer is crate-private. So this worker renders
//! `assets/views/mail/booked.{txt,html}` with Tera and writes the RFC 822 message into the
//! mail sink itself (lettre, as Loco's mailer uses).
use crate::{
    common::settings::Settings,
    models::_entities::{bookings, confirmations, users, workshops},
    models::workshops::human,
};
use lettre::message::{
    header::{HeaderName, HeaderValue},
    Mailbox, MultiPart,
};
use loco_rs::prelude::*;
use serde::{Deserialize, Serialize};

pub struct Worker {
    pub ctx: AppContext,
}

#[derive(Deserialize, Debug, Serialize)]
pub struct WorkerArgs {
    pub confirmation_id: i64,
}

const MAX_RETRIES: u32 = 4;

#[async_trait]
impl BackgroundWorker<WorkerArgs> for Worker {
    fn build(ctx: &AppContext) -> Self {
        Self { ctx: ctx.clone() }
    }

    fn class_name() -> String {
        "Confirmation".to_string()
    }

    fn max_retries() -> u32 {
        MAX_RETRIES
    }

    /// The contract's harness waits 30 s for the retried mail; the default is 5 s doubling.
    fn retry_backoff() -> std::time::Duration {
        std::time::Duration::from_secs(1)
    }

    async fn perform(&self, args: WorkerArgs) -> Result<()> {
        let db = &self.ctx.db;
        let Some(confirmation) = confirmations::Entity::find_by_id(args.confirmation_id).one(db).await? else {
            return Ok(()); // the booking was canceled before delivery
        };
        if confirmation.status == "sent" {
            return Ok(());
        }
        let attempts = confirmation.attempts + 1;
        let mut row: confirmations::ActiveModel = confirmation.clone().into();
        row.attempts = Set(attempts);
        match self.deliver(&confirmation, attempts).await {
            Ok(()) => {
                row.status = Set("sent".to_string());
                row.sent_at = Set(Some(chrono::Utc::now().into()));
                row.last_error = Set(None);
                row.update(db).await?;
                tracing::info!(confirmation = confirmation.id, attempts, "confirmation sent");
                Ok(())
            }
            Err(error) => {
                let last = attempts > i64::from(MAX_RETRIES);
                row.status = Set(if last { "failed" } else { "pending" }.to_string());
                row.last_error = Set(Some(error.to_string()));
                row.update(db).await?;
                tracing::warn!(confirmation = confirmation.id, attempts, %error, "confirmation attempt failed");
                Err(error)
            }
        }
    }
}

impl Worker {
    async fn deliver(&self, confirmation: &confirmations::Model, attempts: i64) -> Result<()> {
        let settings = Settings::from_ctx(&self.ctx)?;
        if settings.fail_mail_once() && attempts == 1 {
            return Err(Error::string("simulated transient mail failure"));
        }
        let db = &self.ctx.db;
        let booking = bookings::Entity::find_by_id(confirmation.booking_id).one(db).await?.ok_or(Error::NotFound)?;
        let user = users::Entity::find_by_id(booking.user_id).one(db).await?.ok_or(Error::NotFound)?;
        let workshop = workshops::Entity::find_by_id(booking.workshop_id).one(db).await?.ok_or(Error::NotFound)?;

        let bad = |e: &dyn std::fmt::Display| Error::string(&e.to_string());
        let locals = tera::Context::from_serialize(&serde_json::json!({
            "user_name": user.name, "title": workshop.title,
            "starts": human(&workshop.starts_at), "booking_id": booking.id,
        }))
        .map_err(|e| bad(&e))?;
        let render = |name: &str| -> Result<String> {
            let path = format!("assets/views/mail/{name}");
            let mut tera = tera::Tera::default(); // escapes by suffix: .html yes, .txt no
            tera.add_raw_template(name, &std::fs::read_to_string(&path)?).map_err(|e| bad(&e))?;
            tera.render(name, &locals).map_err(|e| bad(&e))
        };
        let text = render("booked.txt")?;
        let html = render("booked.html")?;

        let to = Mailbox::new(Some(user.name.clone()), user.email.parse().map_err(|e| bad(&e))?);
        let mut message = lettre::Message::builder()
            .from("Workshop Desk <desk@example.test>".parse().map_err(|e| bad(&e))?)
            .to(to)
            .subject(format!("Booking confirmed: {}", workshop.title))
            .multipart(MultiPart::alternative_plain_html(text, html))
            .map_err(|e| bad(&e))?;
        message.headers_mut().insert_raw(HeaderValue::new(
            HeaderName::new_from_ascii_str("X-Booking-Id"),
            booking.id.to_string(),
        ));

        // Write next to the target and rename, so a reader never sees half a file and a
        // retry replaces the same file.
        let dir = std::path::Path::new(&settings.mail_sink_dir);
        tokio::fs::create_dir_all(dir).await?;
        let path = dir.join(format!("booking-{}.eml", booking.id));
        let tmp = dir.join(format!(".booking-{}.eml.tmp", booking.id));
        tokio::fs::write(&tmp, message.formatted()).await?;
        tokio::fs::rename(&tmp, &path).await?;
        Ok(())
    }
}
