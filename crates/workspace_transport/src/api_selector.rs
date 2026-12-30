use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::{Mutex, Notify};

pub const HOSPITAL_INTERNAL_API: &str = "https://172.16.3.28";
pub const PROBE_TIMEOUT: Duration = Duration::from_millis(1000);
pub const REFRESH_INTERVAL: Duration = Duration::from_secs(60);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ApiRouteKind {
    Internal,
    Custom,
}

#[derive(Debug, Clone)]
pub struct SelectedOrigin {
    pub origin: String,
    pub kind: ApiRouteKind,
    pub reachable: bool,
}

struct CachedOrigin {
    origin: String,
    kind: ApiRouteKind,
    reachable: bool,
    checked_at: Instant,
}

/// Strictly LAN-only API endpoint selector for BVDKKH Workspace (air-gapped).
/// Probes the configured internal origin and never falls back to public Internet hosts.
pub struct ApiEndpointSelector {
    internal_origin: String,
    probe_timeout: Duration,
    cache_ttl: Duration,
    client: reqwest::Client,
    state: Mutex<Option<CachedOrigin>>,
    probing: Mutex<Option<Arc<Notify>>>,
}

impl Default for ApiEndpointSelector {
    fn default() -> Self {
        Self::new(HOSPITAL_INTERNAL_API)
    }
}

impl ApiEndpointSelector {
    pub fn new(internal_origin: impl Into<String>) -> Self {
        let client = reqwest::Client::builder()
            .no_proxy()
            .redirect(reqwest::redirect::Policy::none())
            .timeout(PROBE_TIMEOUT)
            .build()
            .unwrap_or_else(|_| reqwest::Client::new());

        Self {
            internal_origin: internal_origin.into().trim_end_matches('/').to_string(),
            probe_timeout: PROBE_TIMEOUT,
            cache_ttl: REFRESH_INTERVAL,
            client,
            state: Mutex::new(None),
            probing: Mutex::new(None),
        }
    }

    pub fn with_probe_timeout(mut self, timeout: Duration) -> Self {
        self.probe_timeout = timeout;
        self
    }

    pub fn is_managed_hospital_origin(&self, origin: &str) -> bool {
        let norm = origin.trim().trim_end_matches('/');
        norm.is_empty() || norm.eq_ignore_ascii_case(&self.internal_origin)
    }

    pub async fn resolve(&self, configured_origin: Option<&str>) -> SelectedOrigin {
        if let Some(custom) = configured_origin {
            let trimmed = custom.trim().trim_end_matches('/');
            if !trimmed.is_empty() && !self.is_managed_hospital_origin(trimmed) {
                return SelectedOrigin {
                    origin: redact_origin(trimmed),
                    kind: ApiRouteKind::Custom,
                    reachable: true,
                };
            }
        }

        {
            let guard = self.state.lock().await;
            if let Some(ref cached) = *guard
                && cached.checked_at.elapsed() < self.cache_ttl
            {
                return SelectedOrigin {
                    origin: cached.origin.clone(),
                    kind: cached.kind,
                    reachable: cached.reachable,
                };
            }
        }

        // Deduplicate concurrent probes
        let notify = {
            let mut probing = self.probing.lock().await;
            if let Some(existing) = probing.as_ref() {
                let n = existing.clone();
                drop(probing);
                n.notified().await;
                let guard = self.state.lock().await;
                if let Some(ref cached) = *guard {
                    return SelectedOrigin {
                        origin: cached.origin.clone(),
                        kind: cached.kind,
                        reachable: cached.reachable,
                    };
                }
                return SelectedOrigin {
                    origin: self.internal_origin.clone(),
                    kind: ApiRouteKind::Internal,
                    reachable: false,
                };
            }
            let n = Arc::new(Notify::new());
            *probing = Some(n.clone());
            n
        };

        let internal_ok = self.probe_internal().await;
        let selected = SelectedOrigin {
            origin: self.internal_origin.clone(),
            kind: ApiRouteKind::Internal,
            reachable: internal_ok,
        };

        {
            let mut guard = self.state.lock().await;
            *guard = Some(CachedOrigin {
                origin: selected.origin.clone(),
                kind: selected.kind,
                reachable: selected.reachable,
                checked_at: Instant::now(),
            });
        }
        {
            let mut probing = self.probing.lock().await;
            *probing = None;
        }
        notify.notify_waiters();

        selected
    }

    pub async fn invalidate_on_transport_error(&self) {
        let mut guard = self.state.lock().await;
        *guard = None;
    }

    async fn probe_internal(&self) -> bool {
        let url = format!("{}/healthz", self.internal_origin);
        let req = self.client.get(&url).timeout(self.probe_timeout).send();
        match req.await {
            Ok(resp) if resp.status().as_u16() == 200 => match resp.text().await {
                Ok(body) => body.trim() == "ok",
                Err(_) => false,
            },
            _ => false,
        }
    }
}

/// Strips credentials, path, query, and fragments so UI tooltips only show `scheme://host[:port]`.
pub fn redact_origin(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Ok(parsed) = reqwest::Url::parse(trimmed) {
        let scheme = parsed.scheme();
        if let Some(host) = parsed.host_str() {
            return match parsed.port() {
                Some(p) => format!("{scheme}://{host}:{p}"),
                None => format!("{scheme}://{host}"),
            };
        }
    }
    trimmed.to_string()
}
