use loco_rs::schema::*;
use sea_orm_migration::prelude::*;

#[derive(DeriveMigrationName)]
pub struct Migration;

#[async_trait::async_trait]
impl MigrationTrait for Migration {
    async fn up(&self, m: &SchemaManager) -> Result<(), DbErr> {
        // NOT NULL needs a default when the table may already have rows (SQLite refuses otherwise).
        add_column(m, "users", "role", ColType::StringWithDefault("member".to_string())).await?;
        Ok(())
    }

    async fn down(&self, m: &SchemaManager) -> Result<(), DbErr> {
        remove_column(m, "users", "role").await?;
        Ok(())
    }
}
