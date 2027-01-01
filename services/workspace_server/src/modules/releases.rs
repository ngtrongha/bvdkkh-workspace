use crate::error::AppError;
use crate::state::AppState;
use axum::{
    Json,
    body::Body,
    extract::{Path, State},
    http::{HeaderValue, StatusCode, header},
    response::Response,
};
use futures_util::stream;
use serde_json::Value;
use std::io;
use tokio::io::AsyncReadExt;

const CHUNK_SIZE: usize = 64 * 1024;
const AUTO_INSTALLER_FILENAME: &str = "BVDKKH-Workspace-AutoInstall.exe";
const ALLOWED_EXTENSIONS: &[&str] = &[".exe", ".msi", ".zip", ".apk", ".json", ".txt"];

fn is_valid_release_filename(name: &str) -> bool {
    if name.is_empty() || name.len() > 200 || name.contains("..") {
        return false;
    }
    if !name
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
    {
        return false;
    }
    let lower = name.to_ascii_lowercase();
    ALLOWED_EXTENSIONS.iter().any(|ext| lower.ends_with(ext))
}

fn content_type_for_filename(name: &str) -> &'static str {
    let lower = name.to_ascii_lowercase();
    if lower.ends_with(".json") {
        "application/json; charset=utf-8"
    } else if lower.ends_with(".txt") {
        "text/plain; charset=utf-8"
    } else if lower.ends_with(".apk") {
        "application/vnd.android.package-archive"
    } else {
        "application/octet-stream"
    }
}

fn parse_apk_semver(name: &str) -> Option<(u64, u64, u64)> {
    let lower = name.to_ascii_lowercase();
    let stem = lower.strip_suffix(".apk")?;
    let (_, ver_part) = stem.rsplit_once("-v")?;
    let mut parts = ver_part.split('.');
    let major = parts.next()?.parse::<u64>().ok()?;
    let minor = parts.next()?.parse::<u64>().ok()?;
    let patch = parts.next()?.parse::<u64>().ok()?;
    if parts.next().is_some() {
        return None;
    }
    Some((major, minor, patch))
}

/// Returns `latest.json` from `config.releases_dir`, rewriting artifact URLs
/// to `/api/v1/releases/download/<filename>` whenever the matching file exists
/// locally so IT admins can drop raw GitHub Release assets into `deploy/releases/`.
pub async fn get_latest_release(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let manifest_path = state.config.releases_dir.join("latest.json");
    let raw = tokio::fs::read_to_string(&manifest_path)
        .await
        .map_err(|err| {
            if err.kind() == io::ErrorKind::NotFound {
                AppError::NotFound("Chưa có bản phát hành nào trên máy chủ LAN".to_string())
            } else {
                AppError::Internal(format!("failed to read release manifest: {err}"))
            }
        })?;

    let mut manifest: Value = serde_json::from_str(&raw)
        .map_err(|err| AppError::Internal(format!("invalid latest.json manifest: {err}")))?;

    if let Some(artifacts) = manifest.get_mut("artifacts").and_then(Value::as_object_mut) {
        for key in ["windows_exe", "windows_msi", "windows_zip", "android_apk"] {
            if let Some(entry) = artifacts.get_mut(key).and_then(Value::as_object_mut) {
                let filename = entry
                    .get("filename")
                    .and_then(Value::as_str)
                    .map(str::to_owned);
                if let Some(name) = filename
                    && is_valid_release_filename(&name)
                    && state.config.releases_dir.join(&name).is_file()
                {
                    entry.insert(
                        "url".to_string(),
                        Value::String(format!("/api/v1/releases/download/{name}")),
                    );
                }
            }
        }
    }

    Ok(Json(manifest))
}

async fn stream_release_file(
    releases_dir: &std::path::Path,
    filename: &str,
) -> Result<Response, AppError> {
    if !is_valid_release_filename(filename) {
        return Err(AppError::BadRequest(
            "Tên tệp phát hành không hợp lệ".to_string(),
        ));
    }

    let file_path = releases_dir.join(filename);
    let metadata = tokio::fs::symlink_metadata(&file_path)
        .await
        .map_err(|err| {
            if err.kind() == io::ErrorKind::NotFound {
                AppError::NotFound("Không tìm thấy tệp phát hành trên máy chủ LAN".to_string())
            } else {
                AppError::Internal(format!("failed to stat release file: {err}"))
            }
        })?;
    if !metadata.file_type().is_file() {
        return Err(AppError::NotFound(
            "Không tìm thấy tệp phát hành trên máy chủ LAN".to_string(),
        ));
    }

    let file = tokio::fs::File::open(&file_path).await.map_err(|err| {
        if err.kind() == io::ErrorKind::NotFound {
            AppError::NotFound("Không tìm thấy tệp phát hành trên máy chủ LAN".to_string())
        } else {
            AppError::Internal(format!("failed to open release file: {err}"))
        }
    })?;

    let file_len = metadata.len();
    let chunk_stream = stream::try_unfold(file, |mut f| async move {
        let mut buf = vec![0u8; CHUNK_SIZE];
        let n = f.read(&mut buf).await?;
        if n == 0 {
            return Ok::<_, io::Error>(None);
        }
        buf.truncate(n);
        Ok(Some((buf, f)))
    });

    let body = Body::from_stream(chunk_stream);
    let content_type = content_type_for_filename(filename);
    let disposition = format!("attachment; filename=\"{filename}\"");

    Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, HeaderValue::from_static(content_type))
        .header(header::CONTENT_LENGTH, file_len.to_string())
        .header(
            header::CONTENT_DISPOSITION,
            HeaderValue::from_str(&disposition)
                .map_err(|err| AppError::Internal(format!("invalid header value: {err}")))?,
        )
        .header(header::CACHE_CONTROL, HeaderValue::from_static("no-store"))
        .body(body)
        .map_err(|err| AppError::Internal(format!("failed to build response: {err}")))
}

/// Streams a validated release artifact from `config.releases_dir` in 64 KiB chunks.
pub async fn download_release_file(
    State(state): State<AppState>,
    Path(filename): Path<String>,
) -> Result<Response, AppError> {
    stream_release_file(&state.config.releases_dir, &filename).await
}

/// Streams the Windows Auto-Installer executable (`GET /api/v1/releases/install`).
pub async fn download_auto_installer(State(state): State<AppState>) -> Result<Response, AppError> {
    stream_release_file(&state.config.releases_dir, AUTO_INSTALLER_FILENAME).await
}

/// Streams the latest Android APK (`GET /api/v1/releases/android`), preferring
/// `latest.json` -> `artifacts.android_apk.filename` when present as a regular file,
/// otherwise selecting the highest-version `.apk` inside `config.releases_dir`.
pub async fn download_latest_android_apk(
    State(state): State<AppState>,
) -> Result<Response, AppError> {
    let releases_dir = &state.config.releases_dir;

    let manifest_path = releases_dir.join("latest.json");
    if let Ok(raw) = tokio::fs::read_to_string(&manifest_path).await
        && let Ok(manifest) = serde_json::from_str::<Value>(&raw)
        && let Some(name) = manifest
            .get("artifacts")
            .and_then(|a| a.get("android_apk"))
            .and_then(|e| e.get("filename"))
            .and_then(Value::as_str)
            .map(str::trim)
        && is_valid_release_filename(name)
        && name.to_ascii_lowercase().ends_with(".apk")
        && let Ok(meta) = tokio::fs::symlink_metadata(releases_dir.join(name)).await
        && meta.file_type().is_file()
    {
        return stream_release_file(releases_dir, name).await;
    }

    let mut entries = tokio::fs::read_dir(releases_dir).await.map_err(|err| {
        if err.kind() == io::ErrorKind::NotFound {
            AppError::NotFound("Chưa có tệp cài đặt Android (.apk) trên máy chủ LAN".to_string())
        } else {
            AppError::Internal(format!("failed to read releases dir: {err}"))
        }
    })?;

    type AndroidReleaseCandidate = (bool, Option<(u64, u64, u64)>, String);
    let mut best: Option<AndroidReleaseCandidate> = None;
    while let Some(entry) = entries
        .next_entry()
        .await
        .map_err(|err| AppError::Internal(format!("failed to iterate releases dir: {err}")))?
    {
        let ft = entry
            .file_type()
            .await
            .map_err(|err| AppError::Internal(format!("failed to stat release entry: {err}")))?;
        if !ft.is_file() {
            continue;
        }
        let Ok(name) = entry.file_name().into_string() else {
            continue;
        };
        let lower = name.to_ascii_lowercase();
        if !lower.ends_with(".apk") || !is_valid_release_filename(&name) {
            continue;
        }
        let key = (
            lower.starts_with("bvdkkh-workspace-android-"),
            parse_apk_semver(&name),
            name,
        );
        if best.as_ref().is_none_or(|cur| key > *cur) {
            best = Some(key);
        }
    }

    let Some((_, _, chosen)) = best else {
        return Err(AppError::NotFound(
            "Chưa có tệp cài đặt Android (.apk) trên máy chủ LAN".to_string(),
        ));
    };

    stream_release_file(releases_dir, &chosen).await
}

/// Adapts `config.releases_dir/latest.json` to the `ServerUpdateManifest` shape
/// consumed by `workspace-host`'s LAN self-updater (`GET /api/agent/update/latest`).
pub async fn get_agent_update_latest(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let manifest_path = state.config.releases_dir.join("latest.json");
    let raw = match tokio::fs::read_to_string(&manifest_path).await {
        Ok(s) => s,
        Err(err) if err.kind() == io::ErrorKind::NotFound => {
            return Ok(Json(serde_json::json!({
                "code": 200,
                "data": null,
                "message": "no update published",
            })));
        }
        Err(err) => {
            return Err(AppError::Internal(format!(
                "failed to read release manifest: {err}"
            )));
        }
    };

    let manifest: Value = serde_json::from_str(&raw)
        .map_err(|err| AppError::Internal(format!("invalid latest.json manifest: {err}")))?;

    let version = manifest
        .get("version")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let tag_name = manifest
        .get("tag_name")
        .and_then(Value::as_str)
        .unwrap_or(&version)
        .to_string();
    let notes = manifest
        .get("notes")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let published_at = manifest
        .get("published_at")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();

    let chosen = manifest
        .get("artifacts")
        .and_then(Value::as_object)
        .and_then(|arts| {
            arts.get("windows_exe")
                .or_else(|| arts.get("windows_msi"))
                .or_else(|| arts.get("windows_zip"))
        })
        .and_then(Value::as_object);

    let Some(entry) = chosen else {
        return Ok(Json(serde_json::json!({
            "code": 200,
            "data": null,
            "message": "no matching windows artifact",
        })));
    };
    let filename = entry
        .get("filename")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let sha256 = entry
        .get("sha256")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let file_size = entry.get("size").and_then(Value::as_u64).unwrap_or(0);
    if version.is_empty() || sha256.len() != 64 || !is_valid_release_filename(&filename) {
        return Ok(Json(serde_json::json!({
            "code": 200,
            "data": null,
            "message": "incomplete update manifest",
        })));
    }
    let download_url = format!("/api/v1/releases/download/{filename}");
    Ok(Json(serde_json::json!({
        "code": 200,
        "data": {
            "version": version,
            "tag_name": tag_name,
            "file_name": filename,
            "file_size": file_size,
            "sha256": sha256,
            "download_url": download_url,
            "notes": notes,
            "published_at": published_at,
        },
        "message": "ok",
    })))
}
