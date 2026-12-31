//! Shared TLS-verified HTTP client builder for `workspace-agent` and `workspace-host`.
//! Loads the hospital Internal Root CA (`ca.crt`) when present while keeping full
//! certificate verification enabled (never disables TLS validation).

use std::path::{Path, PathBuf};
use std::time::Duration;

fn candidate_ca_paths(data_dir: Option<&Path>) -> Vec<PathBuf> {
    let mut paths = Vec::new();
    if let Some(dir) = data_dir {
        paths.push(dir.join("ca.crt"));
    }
    #[cfg(windows)]
    {
        let canonical = PathBuf::from(r"C:\ProgramData\BVDKKH-Workspace\ca.crt");
        if !paths.iter().any(|p| p == &canonical) {
            paths.push(canonical);
        }
    }
    paths
}

/// Builds a `reqwest::Client` that trusts native OS root certificates plus the
/// verified hospital Internal Root CA (`<data_dir>/ca.crt`) when available.
pub fn build_http_client(
    data_dir: Option<&Path>,
    timeout: Duration,
    follow_redirects: bool,
) -> reqwest::Client {
    let mut builder = reqwest::Client::builder().timeout(timeout);
    if !follow_redirects {
        builder = builder.redirect(reqwest::redirect::Policy::none());
    }
    for path in candidate_ca_paths(data_dir) {
        if let Ok(pem) = std::fs::read(&path)
            && !pem.is_empty()
            && let Ok(cert) = reqwest::Certificate::from_pem(&pem)
        {
            builder = builder.add_root_certificate(cert);
            tracing::debug!(ca_path = %path.display(), "Loaded hospital Internal Root CA into HTTP client");
            break;
        }
    }
    builder.build().unwrap_or_else(|_| reqwest::Client::new())
}
