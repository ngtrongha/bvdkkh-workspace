/// Prevents infinite clipboard echo loops between Viewer and Host.
#[derive(Default)]
pub struct ClipboardGuard {
    last_synced: Option<String>,
}

impl ClipboardGuard {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn should_send_local(&mut self, text: &str) -> bool {
        if self.last_synced.as_deref() == Some(text) {
            return false;
        }
        self.last_synced = Some(text.to_string());
        true
    }

    pub fn on_remote_received(&mut self, text: &str) -> bool {
        if self.last_synced.as_deref() == Some(text) {
            return false;
        }
        self.last_synced = Some(text.to_string());
        true
    }
}
