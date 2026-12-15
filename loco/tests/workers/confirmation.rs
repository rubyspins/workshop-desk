use desk::{
    app::App,
    models::{_entities::confirmations, bookings},
    tasks::reset::Reset,
    workers::confirmation::{Worker, WorkerArgs},
};
use loco_rs::{bgworker::BackgroundWorker, task::{Task, Vars}, testing::prelude::*};
use sea_orm::EntityTrait;
use serial_test::serial;

#[tokio::test]
#[serial]
async fn writes_one_mail_and_marks_the_confirmation_sent() {
    let boot = boot_test::<App>().await.unwrap();
    let ctx = &boot.app_context;
    Reset.run(ctx, &Vars::default()).await.unwrap();
    let (booking, confirmation) = bookings::Entity::book(&ctx.db, 1, 2).await.unwrap().unwrap();
    let worker = Worker::build(ctx);
    worker.perform(WorkerArgs { confirmation_id: confirmation.id }).await.unwrap();
    worker.perform(WorkerArgs { confirmation_id: confirmation.id }).await.unwrap(); // idempotent
    let row = confirmations::Entity::find_by_id(confirmation.id).one(&ctx.db).await.unwrap().unwrap();
    assert_eq!((row.status.as_str(), row.attempts), ("sent", 1));
    let mail = std::fs::read_to_string(format!("target/test-mail/booking-{}.eml", booking.id)).unwrap();
    assert!(mail.contains("Subject: Booking confirmed:"));
    assert!(mail.contains(&format!("X-Booking-Id: {}", booking.id)));
}
