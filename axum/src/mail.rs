//! The confirmation worker: reads pending outbox rows and writes one RFC 822 file per booking
//! into the mail sink (renamed into place, so a retry replaces the same file).
use crate::config::Config;
use crate::db;
use crate::models::human;
use anyhow::Result;
use askama::Template;
use lettre::message::header::{HeaderName, HeaderValue};
use lettre::message::{Mailbox, MultiPart};
use sqlx::{FromRow, SqlitePool};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

const MAX_ATTEMPTS: i64 = 5;

#[derive(FromRow)]
struct Pending {
    id: i64,
    attempts: i64,
    booking_id: i64,
    user_name: String,
    user_email: String,
    title: String,
    starts_at: String,
}

#[derive(Template)]
#[template(path = "mail/booked.txt")]
struct BookedText<'a> {
    p: &'a Pending,
    starts: String,
}

#[derive(Template)]
#[template(path = "mail/booked.html")]
struct BookedHtml<'a> {
    p: &'a Pending,
    starts: String,
}

pub async fn run_worker(config: Config) -> Result<()> {
    let pool = db::pool(&config).await?;
    let stop = Arc::new(AtomicBool::new(false));
    {
        let stop = stop.clone();
        tokio::spawn(async move {
            shutdown_signal().await;
            stop.store(true, Ordering::SeqCst);
        });
    }
    println!("axum worker: delivering to {}", config.mail_sink_dir);
    while !stop.load(Ordering::SeqCst) {
        if deliver_pending(&pool, &config).await? == 0 {
            tokio::time::sleep(std::time::Duration::from_millis(500)).await;
        }
    }
    println!("axum worker: stopped");
    Ok(())
}

pub async fn shutdown_signal() {
    let term = async {
        tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
            .expect("SIGTERM handler")
            .recv()
            .await;
    };
    tokio::select! {
        _ = tokio::signal::ctrl_c() => {},
        _ = term => {},
    }
}

pub async fn deliver_pending(pool: &SqlitePool, config: &Config) -> Result<usize> {
    let rows: Vec<Pending> = sqlx::query_as(
        "SELECT c.id, c.attempts, b.id AS booking_id, u.name AS user_name, u.email AS user_email, \
         w.title, w.starts_at FROM confirmations c JOIN bookings b ON b.id = c.booking_id \
         JOIN users u ON u.id = b.user_id JOIN workshops w ON w.id = b.workshop_id \
         WHERE c.status = 'pending' ORDER BY c.id LIMIT 20",
    )
    .fetch_all(pool)
    .await?;
    for row in &rows {
        let attempts = row.attempts + 1;
        match deliver(row, config) {
            Ok(()) => {
                sqlx::query("UPDATE confirmations SET status = 'sent', attempts = ?, sent_at = ?, last_error = NULL WHERE id = ?")
                    .bind(attempts)
                    .bind(db::now())
                    .bind(row.id)
                    .execute(pool)
                    .await?;
                println!("worker: sent confirmation {}", row.id);
            }
            Err(error) => {
                let status = if attempts >= MAX_ATTEMPTS { "failed" } else { "pending" };
                sqlx::query("UPDATE confirmations SET status = ?, attempts = ?, last_error = ? WHERE id = ?")
                    .bind(status)
                    .bind(attempts)
                    .bind(error.to_string())
                    .bind(row.id)
                    .execute(pool)
                    .await?;
                println!("worker: confirmation {} attempt {attempts} failed ({error}); {status}", row.id);
            }
        }
    }
    Ok(rows.len())
}

fn deliver(row: &Pending, config: &Config) -> Result<()> {
    if config.fail_mail_once && row.attempts == 0 {
        anyhow::bail!("simulated transient mail failure");
    }
    let starts = human(&row.starts_at);
    let text = BookedText { p: row, starts: starts.clone() }.render()?;
    let html = BookedHtml { p: row, starts }.render()?;
    let message = lettre::Message::builder()
        .from("Workshop Desk <desk@example.test>".parse::<Mailbox>()?)
        .to(Mailbox::new(Some(row.user_name.clone()), row.user_email.parse()?))
        .subject(format!("Booking confirmed: {}", row.title))
        .raw_header(HeaderValue::new(HeaderName::new_from_ascii_str("X-Booking-Id"), row.booking_id.to_string()))
        .multipart(MultiPart::alternative_plain_html(text, html))?;
    std::fs::create_dir_all(&config.mail_sink_dir)?;
    let path = format!("{}/booking-{}.eml", config.mail_sink_dir, row.booking_id);
    std::fs::write(format!("{path}.tmp"), message.formatted())?;
    std::fs::rename(format!("{path}.tmp"), path)?;
    Ok(())
}
