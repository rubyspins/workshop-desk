use loco_rs::schema::*;
use sea_orm_migration::prelude::*;

#[derive(DeriveMigrationName)]
pub struct Migration;

#[async_trait::async_trait]
impl MigrationTrait for Migration {
    async fn up(&self, m: &SchemaManager) -> Result<(), DbErr> {
        create_table(
            m,
            "confirmations",
            &[
                ("id", ColType::PkAuto),
                ("status", ColType::StringWithDefault("pending".to_string())),
                ("attempts", ColType::BigIntegerWithDefault(0)),
                ("last_error", ColType::TextNull),
                ("sent_at", ColType::TimestampWithTimeZoneNull),
            ],
            &[("booking", "")],
        )
        .await?;
        // One confirmation per booking (the outbox row).
        m.create_index(
            Index::create()
                .name("confirmations_booking_id_index")
                .table(Alias::new("confirmations"))
                .col(Alias::new("booking_id"))
                .unique()
                .to_owned(),
        )
        .await
    }

    async fn down(&self, m: &SchemaManager) -> Result<(), DbErr> {
        drop_table(m, "confirmations").await
    }
}
