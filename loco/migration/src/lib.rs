#![allow(elided_lifetimes_in_paths)]
#![allow(clippy::wildcard_imports)]
pub use sea_orm_migration::prelude::*;
mod m20220101_000001_users;

mod m20261213_102248_add_role_to_users;
mod m20261213_102251_workshops;
mod m20261213_102340_bookings;
mod m20261213_102429_confirmations;
mod m20261213_102520_add_room_to_workshops;
pub struct Migrator;

#[async_trait::async_trait]
impl MigratorTrait for Migrator {
    fn migrations() -> Vec<Box<dyn MigrationTrait>> {
        vec![
            Box::new(m20220101_000001_users::Migration),
            Box::new(m20261213_102248_add_role_to_users::Migration),
            Box::new(m20261213_102251_workshops::Migration),
            Box::new(m20261213_102340_bookings::Migration),
            Box::new(m20261213_102429_confirmations::Migration),
            Box::new(m20261213_102520_add_room_to_workshops::Migration),
            // inject-above (do not remove this comment)
        ]
    }
}
