use desk::{
    app::App,
    models::{bookings::{self, Refusal}, workshops},
    tasks::reset::Reset,
};
use loco_rs::{task::{Task, Vars}, testing::prelude::*};
use sea_orm::{ActiveModelTrait, ActiveValue::Set};
use serial_test::serial;

#[tokio::test]
#[serial]
async fn books_and_refuses_by_rule() {
    let boot = boot_test::<App>().await.unwrap();
    let ctx = &boot.app_context;
    Reset.run(ctx, &Vars::default()).await.unwrap();
    let (booking, confirmation) = bookings::Entity::book(&ctx.db, 1, 2).await.unwrap().unwrap();
    assert_eq!(confirmation.booking_id, booking.id);
    assert_eq!(confirmation.status, "pending");
    assert_eq!(bookings::Entity::book(&ctx.db, 1, 2).await.unwrap().unwrap_err(), Refusal::AlreadyBooked);
    assert_eq!(bookings::Entity::book(&ctx.db, 1, 3).await.unwrap().unwrap_err(), Refusal::SoldOut);
    assert_eq!(bookings::Entity::book(&ctx.db, 3, 2).await.unwrap().unwrap_err(), Refusal::NotBookable);
    assert_eq!(bookings::Entity::book(&ctx.db, 999, 2).await.unwrap().unwrap_err(), Refusal::NotFound);
}

#[tokio::test]
#[serial]
async fn the_last_seat_has_one_winner() {
    let boot = boot_test::<App>().await.unwrap();
    let ctx = boot.app_context.clone();
    Reset.run(&ctx, &Vars::default()).await.unwrap();
    let workshop = workshops::ActiveModel {
        title: Set("Race".into()),
        starts_at: Set((chrono::Utc::now() + chrono::Duration::days(3)).into()),
        capacity: Set(1),
        ..Default::default()
    }
    .insert(&ctx.db)
    .await
    .unwrap();
    let tasks: Vec<_> = [2, 3]
        .into_iter()
        .map(|user| {
            let db = ctx.db.clone();
            tokio::spawn(async move { bookings::Entity::book(&db, workshop.id, user).await.unwrap() })
        })
        .collect();
    let mut wins = 0;
    for task in tasks {
        if task.await.unwrap().is_ok() {
            wins += 1;
        }
    }
    assert_eq!(wins, 1);
}
