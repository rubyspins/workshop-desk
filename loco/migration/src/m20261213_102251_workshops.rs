use loco_rs::schema::*;
use sea_orm_migration::prelude::*;

#[derive(DeriveMigrationName)]
pub struct Migration;

#[async_trait::async_trait]
impl MigrationTrait for Migration {
    async fn up(&self, m: &SchemaManager) -> Result<(), DbErr> {
        create_table(
            m,
            "workshops",
            &[
                ("id", ColType::PkAuto),
                ("title", ColType::String),
                ("starts_at", ColType::TimestampWithTimeZone),
                ("capacity", ColType::BigInteger),
                ("canceled_at", ColType::TimestampWithTimeZoneNull),
                ("poster", ColType::StringNull),
            ],
            &[],
        )
        .await
    }

    async fn down(&self, m: &SchemaManager) -> Result<(), DbErr> {
        drop_table(m, "workshops").await
    }
}
