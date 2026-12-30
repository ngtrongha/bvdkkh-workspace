use chrono::{DateTime, NaiveDateTime, TimeZone, Utc};
use sha2::{Digest, Sha256};

const FORBIDDEN_SETTING_SUBSTRINGS: &[&str] = &[
    "turnstile",
    "telegram",
    "smtp",
    "mail_",
    "cloudflared",
    "public_api",
    "public_url",
    "auto_password",
    "admin_master_secret",
    "github_release",
];

/// Computes a deterministic, order-independent SHA-256 hex digest over canonical row strings.
pub fn canonical_sha256(mut rows: Vec<String>) -> String {
    rows.sort();
    let mut hasher = Sha256::new();
    for (idx, row) in rows.iter().enumerate() {
        if idx > 0 {
            hasher.update(b"\n");
        }
        hasher.update(row.as_bytes());
    }
    hex::encode(hasher.finalize())
}

/// Redacts password segment in database URLs (`scheme://user:pass@host/...`) so secrets never leak.
pub fn redact_db_url(raw: &str) -> String {
    let Some((scheme, rest)) = raw.split_once("://") else {
        return raw.to_string();
    };
    let Some((authority, tail)) = rest.split_once('@') else {
        return raw.to_string();
    };
    let Some((user, _pass)) = authority.split_once(':') else {
        return raw.to_string();
    };
    format!("{scheme}://{user}:***@{tail}")
}

/// Blocks legacy Public Internet, Turnstile, Telegram, SMTP, and static-password settings keys.
pub fn is_forbidden_setting_key(key: &str) -> bool {
    let lower = key.trim().to_ascii_lowercase();
    FORBIDDEN_SETTING_SUBSTRINGS
        .iter()
        .any(|needle| lower.contains(needle))
}

/// Rejects path-traversal, directory separators, NUL bytes, and oversized filenames.
pub fn is_safe_filename(name: &str) -> bool {
    let trimmed = name.trim();
    !trimmed.is_empty()
        && trimmed.len() <= 255
        && !trimmed.contains('/')
        && !trimmed.contains('\\')
        && !trimmed.contains("..")
        && !trimmed.contains('\0')
}

/// Validates a 64-character hexadecimal SHA-256 digest.
pub fn is_valid_sha256(s: &str) -> bool {
    let trimmed = s.trim();
    trimmed.len() == 64 && trimmed.bytes().all(|b| b.is_ascii_hexdigit())
}

/// Parses legacy timestamps stored as Unix epoch seconds, RFC3339, or SQLite/Go naive datetimes.
pub fn parse_legacy_timestamp(raw: &str) -> Option<DateTime<Utc>> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Ok(epoch) = trimmed.parse::<i64>() {
        return Utc.timestamp_opt(epoch, 0).single();
    }
    if let Ok(dt) = DateTime::parse_from_rfc3339(trimmed) {
        return Some(dt.with_timezone(&Utc));
    }
    for fmt in [
        "%Y-%m-%d %H:%M:%S%.f",
        "%Y-%m-%d %H:%M:%S",
        "%Y-%m-%dT%H:%M:%S%.f",
        "%Y-%m-%dT%H:%M:%S",
    ] {
        if let Ok(naive) = NaiveDateTime::parse_from_str(trimmed, fmt) {
            return Some(DateTime::<Utc>::from_naive_utc_and_offset(naive, Utc));
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn canonical_sha256_is_order_independent_and_deterministic() {
        let a = canonical_sha256(vec!["b|2".to_string(), "a|1".to_string()]);
        let b = canonical_sha256(vec!["a|1".to_string(), "b|2".to_string()]);
        let c = canonical_sha256(vec!["a|1".to_string(), "b|3".to_string()]);
        assert_eq!(a, b);
        assert_ne!(a, c);
        assert_eq!(a.len(), 64);
    }

    #[test]
    fn redact_db_url_masks_password_only() {
        assert_eq!(
            redact_db_url("postgres://bvdkkh:SuperSecret#1@127.0.0.1:5432/bvdkkh"),
            "postgres://bvdkkh:***@127.0.0.1:5432/bvdkkh"
        );
        assert_eq!(
            redact_db_url("sqlite://C:/data/legacy.db"),
            "sqlite://C:/data/legacy.db"
        );
    }

    #[test]
    fn forbidden_setting_keys_block_public_and_secret_items() {
        assert!(is_forbidden_setting_key("telegram_bot_token"));
        assert!(is_forbidden_setting_key("TURNSTILE_SECRET_KEY"));
        assert!(is_forbidden_setting_key("smtp_host"));
        assert!(is_forbidden_setting_key("mail_template_welcome"));
        assert!(is_forbidden_setting_key("cloudflared_tunnel"));
        assert!(is_forbidden_setting_key("public_api_endpoint"));
        assert!(is_forbidden_setting_key("public_url"));
        assert!(is_forbidden_setting_key("allow_auto_password"));
        assert!(is_forbidden_setting_key("ADMIN_MASTER_SECRET"));
        assert!(is_forbidden_setting_key("github_release_url"));
        assert!(!is_forbidden_setting_key("hospital_name"));
        assert!(!is_forbidden_setting_key("lan_update_channel"));
    }

    #[test]
    fn filename_and_sha256_validators_fail_closed() {
        assert!(is_safe_filename("his-patch-1.0.2.msi"));
        assert!(!is_safe_filename(""));
        assert!(!is_safe_filename("../evil.exe"));
        assert!(!is_safe_filename("dir/file.msi"));
        assert!(!is_safe_filename("dir\\file.msi"));
        assert!(!is_safe_filename("a\0b.msi"));
        assert!(!is_safe_filename(&"a".repeat(256)));

        assert!(is_valid_sha256(&"aB09".repeat(16)));
        assert!(!is_valid_sha256("short"));
        assert!(!is_valid_sha256(&"z".repeat(64)));
    }

    #[test]
    fn parse_legacy_timestamp_supports_epoch_rfc3339_and_naive() {
        let ep = parse_legacy_timestamp("1767000000").unwrap();
        assert_eq!(ep.timestamp(), 1_767_000_000);
        assert!(parse_legacy_timestamp("2026-12-30T08:00:00Z").is_some());
        assert!(parse_legacy_timestamp("2026-12-30 08:00:00.123").is_some());
        assert!(parse_legacy_timestamp("2026-12-30 08:00:00").is_some());
        assert!(parse_legacy_timestamp("").is_none());
        assert!(parse_legacy_timestamp("not-a-time").is_none());
    }
}
