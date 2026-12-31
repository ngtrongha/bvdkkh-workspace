use axum::{
    body::Body,
    http::{Request, StatusCode},
};
use http_body_util::BodyExt;
use std::path::PathBuf;
use tower::ServiceExt;
use uuid::Uuid;
use workspace_server::{
    build_router,
    config::AppConfig,
    state::{AppState, SecurityContext},
    store::MemoryStore,
};

struct TempDirGuard(PathBuf);

impl TempDirGuard {
    fn new(prefix: &str) -> Self {
        let dir = std::env::temp_dir().join(format!("{prefix}_{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).expect("create temp dir");
        Self(dir)
    }

    fn path(&self) -> &PathBuf {
        &self.0
    }
}

impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn app_with_releases_dir(dir: PathBuf) -> axum::Router {
    let config = AppConfig {
        releases_dir: dir,
        ..AppConfig::default()
    };
    let security = SecurityContext::from_config(&config).expect("security context");
    build_router(AppState::new_memory(config, MemoryStore::new(), security))
}

#[tokio::test]
async fn latest_release_returns_404_when_manifest_missing() {
    let temp = TempDirGuard::new("bvdkkh_rel_empty");
    let app = app_with_releases_dir(temp.path().clone());

    let res = app
        .oneshot(
            Request::builder()
                .uri("/api/v1/releases/latest")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();

    assert_eq!(res.status(), StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn latest_release_rewrites_local_artifact_urls_and_streams_download() {
    let temp = TempDirGuard::new("bvdkkh_rel_ok");
    let zip_name = "BVDKKH-Message-v0.2.0-windows-x64-portable.zip";
    let zip_bytes = b"PK\x03\x04fake-zip-payload-for-lan-update".to_vec();
    std::fs::write(temp.path().join(zip_name), &zip_bytes).expect("write zip");

    let manifest = serde_json::json!({
        "version": "0.2.0",
        "build_number": 5,
        "tag": "v0.2.0",
        "artifacts": {
            "windows_zip": {
                "filename": zip_name,
                "url": format!("https://github.com/org/repo/releases/download/v0.2.0/{zip_name}"),
                "sha256": "deadbeef",
                "size_bytes": zip_bytes.len()
            }
        }
    });
    std::fs::write(
        temp.path().join("latest.json"),
        serde_json::to_string_pretty(&manifest).unwrap(),
    )
    .expect("write latest.json");

    let app = app_with_releases_dir(temp.path().clone());

    let latest_res = app
        .clone()
        .oneshot(
            Request::builder()
                .uri("/api/v1/releases/latest")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();

    assert_eq!(latest_res.status(), StatusCode::OK);
    let latest_body = latest_res.into_body().collect().await.unwrap().to_bytes();
    let json: serde_json::Value = serde_json::from_slice(&latest_body).unwrap();
    assert_eq!(json["version"], "0.2.0");
    assert_eq!(
        json["artifacts"]["windows_zip"]["url"],
        format!("/api/v1/releases/download/{zip_name}")
    );

    let dl_res = app
        .oneshot(
            Request::builder()
                .uri(format!("/api/v1/releases/download/{zip_name}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();

    assert_eq!(dl_res.status(), StatusCode::OK);
    assert_eq!(
        dl_res
            .headers()
            .get("content-type")
            .and_then(|v| v.to_str().ok()),
        Some("application/octet-stream")
    );
    let dl_bytes = dl_res.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(dl_bytes.as_ref(), zip_bytes.as_slice());
}

#[tokio::test]
async fn download_release_rejects_traversal_and_disallowed_extensions() {
    let temp = TempDirGuard::new("bvdkkh_rel_sec");
    let app = app_with_releases_dir(temp.path().clone());

    for bad_name in ["..%2Fsecret.txt", "script.ps1", "shell.sh", "bad..file.exe"] {
        let res = app
            .clone()
            .oneshot(
                Request::builder()
                    .uri(format!("/api/v1/releases/download/{bad_name}"))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert!(
            res.status() == StatusCode::BAD_REQUEST || res.status() == StatusCode::NOT_FOUND,
            "expected 400 or 404 for {bad_name}, got {}",
            res.status()
        );
    }
}

#[tokio::test]
async fn install_endpoint_returns_404_when_missing_and_streams_auto_installer_when_present() {
    let temp = TempDirGuard::new("bvdkkh_rel_install");
    let app = app_with_releases_dir(temp.path().clone());

    let missing = app
        .clone()
        .oneshot(
            Request::builder()
                .uri("/api/v1/releases/install")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing.status(), StatusCode::NOT_FOUND);

    let exe_bytes = b"MZfake-auto-installer-binary".to_vec();
    std::fs::write(
        temp.path().join("BVDKKH-Workspace-AutoInstall.exe"),
        &exe_bytes,
    )
    .expect("write installer");

    let res = app
        .oneshot(
            Request::builder()
                .uri("/api/v1/releases/install")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    assert_eq!(
        res.headers()
            .get("content-disposition")
            .and_then(|v| v.to_str().ok()),
        Some("attachment; filename=\"BVDKKH-Workspace-AutoInstall.exe\"")
    );
    assert_eq!(
        res.headers()
            .get("cache-control")
            .and_then(|v| v.to_str().ok()),
        Some("no-store")
    );
    let body = res.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(body.as_ref(), exe_bytes.as_slice());
}

#[tokio::test]
async fn android_endpoint_returns_404_when_missing_and_picks_highest_semver_apk() {
    let temp = TempDirGuard::new("bvdkkh_rel_android_semver");
    let app = app_with_releases_dir(temp.path().clone());

    let missing = app
        .clone()
        .oneshot(
            Request::builder()
                .uri("/api/v1/releases/android")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing.status(), StatusCode::NOT_FOUND);

    std::fs::write(
        temp.path().join("bvdkkh-workspace-android-v1.0.2.apk"),
        b"apk-1.0.2",
    )
    .expect("write old apk");
    std::fs::write(
        temp.path().join("bvdkkh-workspace-android-v1.0.10.apk"),
        b"apk-1.0.10",
    )
    .expect("write new apk");

    let res = app
        .oneshot(
            Request::builder()
                .uri("/api/v1/releases/android")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    assert_eq!(
        res.headers()
            .get("content-type")
            .and_then(|v| v.to_str().ok()),
        Some("application/vnd.android.package-archive")
    );
    assert_eq!(
        res.headers()
            .get("content-disposition")
            .and_then(|v| v.to_str().ok()),
        Some("attachment; filename=\"bvdkkh-workspace-android-v1.0.10.apk\"")
    );
    assert_eq!(
        res.headers()
            .get("cache-control")
            .and_then(|v| v.to_str().ok()),
        Some("no-store")
    );
    let body = res.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(body.as_ref(), b"apk-1.0.10");
}

#[tokio::test]
async fn android_endpoint_and_latest_manifest_respect_android_apk_entry() {
    let temp = TempDirGuard::new("bvdkkh_rel_android_manifest");
    let chosen_apk = "bvdkkh-workspace-android-v1.0.1.apk";
    std::fs::write(temp.path().join(chosen_apk), b"apk-from-manifest").expect("write manifest apk");
    std::fs::write(
        temp.path().join("bvdkkh-workspace-android-v9.9.9.apk"),
        b"apk-other",
    )
    .expect("write other apk");

    let manifest = serde_json::json!({
        "version": "1.0.1",
        "build_number": 3,
        "tag": "v1.0.1",
        "artifacts": {
            "android_apk": {
                "filename": chosen_apk,
                "url": format!("https://github.com/org/repo/releases/download/v1.0.1/{chosen_apk}"),
                "sha256": "deadbeef",
                "size_bytes": 17
            }
        }
    });
    std::fs::write(
        temp.path().join("latest.json"),
        serde_json::to_string_pretty(&manifest).unwrap(),
    )
    .expect("write latest.json");

    let app = app_with_releases_dir(temp.path().clone());

    let latest_res = app
        .clone()
        .oneshot(
            Request::builder()
                .uri("/api/v1/releases/latest")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(latest_res.status(), StatusCode::OK);
    let latest_body = latest_res.into_body().collect().await.unwrap().to_bytes();
    let json: serde_json::Value = serde_json::from_slice(&latest_body).unwrap();
    assert_eq!(
        json["artifacts"]["android_apk"]["url"],
        format!("/api/v1/releases/download/{chosen_apk}")
    );

    let android_res = app
        .oneshot(
            Request::builder()
                .uri("/api/v1/releases/android")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(android_res.status(), StatusCode::OK);
    assert_eq!(
        android_res
            .headers()
            .get("content-disposition")
            .and_then(|v| v.to_str().ok()),
        Some("attachment; filename=\"bvdkkh-workspace-android-v1.0.1.apk\"")
    );
    let body = android_res.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(body.as_ref(), b"apk-from-manifest");
}
