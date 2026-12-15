use crate::models::workshops::Listing;
use ts_rs::TS;

/// `GET /api/workshops/:id`.
#[derive(serde::Serialize, serde::Deserialize, TS)]
pub struct WorkshopDto {
    #[ts(type = "number")]
    pub id: i64,
    pub title: String,
    pub starts_at: String,
    #[ts(type = "number")]
    pub capacity: i64,
    #[ts(type = "number")]
    pub remaining: i64,
    pub room: Option<String>,
}

impl From<Listing> for WorkshopDto {
    fn from(l: Listing) -> Self {
        Self { id: l.id, title: l.title, starts_at: l.starts_at, capacity: l.capacity, remaining: l.remaining, room: l.room }
    }
}
