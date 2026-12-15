//! The app's own `settings:` block from `config/<env>.yaml` (Loco hands it over as JSON).
use loco_rs::prelude::*;
use serde::Deserialize;

#[derive(Debug, Clone, Deserialize)]
pub struct Settings {
    pub storage_dir: String,
    pub mail_sink_dir: String,
    pub seed_path: String,
    fail_mail_once: String,
    test_routes: String,
}

impl Settings {
    /// # Errors
    ///
    /// When the `settings:` block is missing or malformed.
    pub fn from_ctx(ctx: &AppContext) -> Result<Self> {
        let value = ctx.config.settings.clone().ok_or_else(|| Error::string("settings: missing"))?;
        serde_json::from_value(value).map_err(|e| Error::string(&format!("settings: {e}")))
    }

    #[must_use]
    pub fn fail_mail_once(&self) -> bool {
        self.fail_mail_once == "1"
    }

    #[must_use]
    pub fn test_routes(&self) -> bool {
        self.test_routes == "1"
    }
}
