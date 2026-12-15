use loco_rs::schema::*;
use sea_orm_migration::prelude::*;

#[derive(DeriveMigrationName)]
pub struct Migration;

#[async_trait::async_trait]
impl MigrationTrait for Migration {
    async fn up(&self, m: &SchemaManager) -> Result<(), DbErr> {
        create_table(
            m,
            "bookings",
            &[("id", ColType::PkAuto)],
            &[("workshop", ""), ("user", "")],
        )
        .await?;
        // One booking per member per workshop; the booking code relies on this index.
        m.create_index(
            Index::create()
                .name("bookings_workshop_id_user_id_index")
                .table(Alias::new("bookings"))
                .col(Alias::new("workshop_id"))
                .col(Alias::new("user_id"))
                .unique()
                .to_owned(),
        )
        .await
    }

    async fn down(&self, m: &SchemaManager) -> Result<(), DbErr> {
        drop_table(m, "bookings").await
    }
}
