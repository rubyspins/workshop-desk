use crate::views::desk;
use loco_rs::prelude::*;

#[debug_handler]
async fn index() -> Result<Response> {
    Ok(desk::see_other("/workshops"))
}

pub fn routes() -> Routes {
    Routes::new().add("/", get(index))
}
