use sha2::{Digest, Sha256};
use std::path::Path;
use workspace_agent::deployment::{
    build_deployment_ws_url, expand_hospital_vars, resolve_same_origin_deploy_url, verify_sha256,
};
use workspace_agent::identity::{
    PasswordPolicy, PasswordVerifyResult, dedup_ghost_machine_guids, hash_password_sha256,
    load_or_create_identity, verify_session_password,
};
use workspace_agent::inventory::{parse_wmi_inventory_json, should_sync_inventory};
use workspace_agent::privacy_curtain::PrivacyCurtainController;
use workspace_agent::support::{SupportTicket, build_webadmin_sso_url, validate_support_ticket};
use workspace_agent::updater::{
    ReleaseAsset, ServerUpdateManifest, UpdateState, evaluate_update_readiness,
    has_valid_sfx_footer, parse_server_update_manifest_json, select_windows_asset,
    validate_update_manifest, verify_sha256_constant_time,
};
use workspace_agent::wallpaper::{
    PrimaryIpCandidate, format_wallpaper_label, is_gpo_wallpaper_locked, is_hospital_lan_ipv4,
    normalize_adapter_guid, parse_hex_color_argb, parse_wallpaper_config_json,
    resolve_remote_image_url, select_primary_ipv4_from_candidates,
};
use workspace_agent::wol::{
    NetworkAdapterInfo, build_magic_packet, is_virtual_adapter, parse_mac, select_broadcast_targets,
};

#[test]
fn test_identity_vip_lock_and_ghost_dedup() {
    let code = "102938475";
    let custom_pw = "KhoaNoi@2026";
    let unlocked = PasswordPolicy {
        vip_locked: false,
        custom_password_sha256: Some(hash_password_sha256(custom_pw)),
        managed_password_hash: None,
    };
    assert_eq!(
        verify_session_password(code, custom_pw, &unlocked),
        PasswordVerifyResult::ValidCustom
    );
    assert_eq!(
        verify_session_password(code, "wrong", &unlocked),
        PasswordVerifyResult::Invalid
    );

    let locked = PasswordPolicy {
        vip_locked: true,
        custom_password_sha256: Some(hash_password_sha256(custom_pw)),
        managed_password_hash: None,
    };
    assert_eq!(
        verify_session_password(code, custom_pw, &locked),
        PasswordVerifyResult::BlockedByVipLock
    );

    let deduped = dedup_ghost_machine_guids(vec![
        ("111111111".into(), "GUID-ABC".into(), 100),
        ("222222222".into(), "guid-abc".into(), 200),
        ("333333333".into(), "GUID-XYZ".into(), 150),
    ]);
    assert_eq!(deduped.len(), 2);
    assert!(deduped.iter().any(|r| r.0 == "222222222"));

    let tmp = std::env::temp_dir().join("workspace_agent_id_test");
    let _ = std::fs::remove_dir_all(&tmp);
    let id = load_or_create_identity(&tmp, Some("102938475"), "GUID-1").unwrap();
    assert_eq!(id.device_code, "102938475");
    assert_eq!(id.protocol_version, "v2-cleanroom");
    let _ = std::fs::remove_dir_all(&tmp);
}

#[test]
fn test_wol_magic_packet_and_virtual_filter() {
    let mac = parse_mac("AA:BB:CC:DD:EE:FF").unwrap();
    let pkt = build_magic_packet(mac);
    assert_eq!(pkt.len(), 102);
    assert_eq!(&pkt[..6], &[0xFF; 6]);
    for i in 0..16 {
        assert_eq!(&pkt[6 + i * 6..12 + i * 6], &mac);
    }

    assert!(is_virtual_adapter(
        "vEthernet (Default Switch)",
        "Hyper-V Virtual Ethernet Adapter"
    ));
    assert!(is_virtual_adapter("Tailscale", "Wintun Userspace Tunnel"));
    assert!(!is_virtual_adapter(
        "Ethernet",
        "Realtek PCIe GbE Family Controller"
    ));

    let targets = select_broadcast_targets(&[
        NetworkAdapterInfo {
            name: "vEthernet".into(),
            description: "Hyper-V".into(),
            ip: "172.20.0.1".into(),
            broadcast_ip: "172.20.0.255".into(),
            is_up: true,
        },
        NetworkAdapterInfo {
            name: "Ethernet".into(),
            description: "Intel I219-V".into(),
            ip: "10.0.12.45".into(),
            broadcast_ip: "10.0.12.255".into(),
            is_up: true,
        },
    ]);
    assert_eq!(targets, vec!["255.255.255.255", "10.0.12.255"]);
}

#[test]
fn test_deployment_sha256_and_vars() {
    let payload = b"bvdkkh-cleanroom-binary";
    let digest = format!("{:x}", Sha256::digest(payload));
    assert!(verify_sha256(payload, &digest).is_ok());
    assert!(verify_sha256(payload, &"0".repeat(64)).is_err());

    let expanded = expand_hospital_vars(
        "--id=%DEVICE_CODE% --dir=%DATA_DIR%",
        "102938475",
        Path::new("C:\\ProgramData\\BVDKKH-Remote"),
    );
    assert_eq!(
        expanded,
        "--id=102938475 --dir=C:\\ProgramData\\BVDKKH-Remote"
    );
}

#[test]
fn test_inventory_wmi_normalization_and_delta() {
    let raw = r#"{
        "cpu_name": "Intel(R) Core(TM) i5-10400",
        "cpu_cores": 6,
        "ram_total_mb": 16384,
        "motherboard_model": "B460M",
        "motherboard_serial": "To be filled by O.E.M.",
        "bios_serial": "SN-HOSP-001",
        "disks": {"model": "Samsung 970", "serial": "S466NX0M", "size_gb": 500, "media_type": "SSD"},
        "gpus": [
            {"name": "Microsoft Basic Display Adapter", "vram_mb": 0, "driver_version": "10.0"},
            {"name": "Intel(R) UHD Graphics 630", "vram_mb": 1024, "driver_version": "31.0"}
        ]
    }"#;
    let inv = parse_wmi_inventory_json(raw).unwrap();
    assert_eq!(inv.motherboard_serial, "");
    assert_eq!(inv.bios_serial, "SN-HOSP-001");
    assert_eq!(inv.disks.len(), 1);
    assert_eq!(inv.gpus.len(), 1);
    assert_eq!(inv.gpus[0].name, "Intel(R) UHD Graphics 630");

    let (changed1, h1) = should_sync_inventory(None, &inv).unwrap();
    assert!(changed1);
    let (changed2, _) = should_sync_inventory(Some(&h1), &inv).unwrap();
    assert!(!changed2);
}

#[test]
fn test_privacy_curtain_and_wallpaper_policy() {
    let mut curtain = PrivacyCurtainController::new();
    curtain.set_unlock_pin("2468");
    curtain.activate("Bao mat du lieu benh an");
    assert!(curtain.state().active);
    assert!(!curtain.try_emergency_unlock(Some("0000"), true));
    assert!(curtain.try_emergency_unlock(Some("2468"), false));
    assert!(!curtain.state().active);

    assert!(is_gpo_wallpaper_locked(Some("C:\\Windows\\gpo.jpg")));
    assert!(!is_gpo_wallpaper_locked(None));
}

#[test]
fn test_support_sso_and_updater() {
    let ticket = SupportTicket {
        device_code: "102938475".into(),
        department: "Khoa Noi".into(),
        requester_name: "BS. Nguyen Van A".into(),
        phone: "0912345678".into(),
        description: "May in phieu chi dinh khong in duoc".into(),
    };
    assert!(validate_support_ticket(&ticket).is_ok());

    let sso_token = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789_"; // 43 chars
    assert_eq!(sso_token.len(), 43);
    let url = build_webadmin_sso_url("https://remote.bvdkkh.vn", sso_token).unwrap();
    assert_eq!(
        url,
        "https://remote.bvdkkh.vn/#sso_ticket=ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789_"
    );
    assert!(build_webadmin_sso_url("https://remote.bvdkkh.vn", "short").is_err());

    assert_eq!(
        evaluate_update_readiness("2.0.0", "v2.0.1", 1),
        UpdateState::DeferredByActiveSession
    );
    assert_eq!(
        evaluate_update_readiness("2.0.0", "v2.0.1", 0),
        UpdateState::ReadyToInstall
    );

    let assets = vec![
        ReleaseAsset {
            name: "bvdkkh-workspace-windows-x64.zip".into(),
            download_url: "https://172.16.3.28/api/v1/releases/download/windows-x64.zip".into(),
            size: 200,
        },
        ReleaseAsset {
            name: "bvdkkh-workspace-win10-x64.zip".into(),
            download_url: "https://172.16.3.28/api/v1/releases/download/win10-x64.zip".into(),
            size: 200,
        },
    ];
    assert_eq!(
        select_windows_asset(&assets).unwrap().name,
        "bvdkkh-workspace-windows-x64.zip"
    );

    // Constant-time SHA-256 + BKSFX01 footer + same-origin manifest validation
    let mut sfx_payload = vec![0x41u8; 64];
    sfx_payload.extend_from_slice(b"BKSFX01\0");
    sfx_payload.extend_from_slice(&[0u8; 48]);
    assert!(has_valid_sfx_footer(&sfx_payload));
    assert!(!has_valid_sfx_footer(b"not-an-sfx"));

    use sha2::{Digest, Sha256};
    let expected_hex = format!("{:x}", Sha256::digest(&sfx_payload));
    assert!(verify_sha256_constant_time(&sfx_payload, &expected_hex).is_ok());
    assert!(verify_sha256_constant_time(b"tampered", &expected_hex).is_err());
    assert!(verify_sha256_constant_time(&sfx_payload, "short").is_err());

    let valid_manifest = ServerUpdateManifest {
        version: "2.0.1".into(),
        tag_name: "v2.0.1".into(),
        file_name: "BVDKKH-Remote-2.0.1.exe".into(),
        file_size: sfx_payload.len() as u64,
        sha256: expected_hex.clone(),
        download_url: "/api/agent/update/download/7".into(),
        notes: "Security update".into(),
        published_at: "2026-12-23T00:00:00Z".into(),
    };
    assert_eq!(
        validate_update_manifest("https://172.16.3.28", &valid_manifest).unwrap(),
        "https://172.16.3.28/api/agent/update/download/7"
    );

    let cross_origin = ServerUpdateManifest {
        download_url: "https://evil.invalid/payload.exe".into(),
        ..valid_manifest.clone()
    };
    assert!(validate_update_manifest("https://172.16.3.28", &cross_origin).is_err());

    let traversal_name = ServerUpdateManifest {
        file_name: "../evil.exe".into(),
        ..valid_manifest.clone()
    };
    assert!(validate_update_manifest("https://172.16.3.28", &traversal_name).is_err());

    let non_exe = ServerUpdateManifest {
        file_name: "payload.bat".into(),
        ..valid_manifest.clone()
    };
    assert!(validate_update_manifest("https://172.16.3.28", &non_exe).is_err());

    let bad_ver = ServerUpdateManifest {
        version: "invalid".into(),
        ..valid_manifest
    };
    assert!(validate_update_manifest("https://172.16.3.28", &bad_ver).is_err());

    let wrapped = serde_json::json!({
        "code": 200,
        "data": {
            "version": "2.0.1",
            "sha256": expected_hex,
            "file_name": "BVDKKH-Remote-2.0.1.exe",
            "download_url": "/api/agent/update/download/7"
        }
    });
    assert!(parse_server_update_manifest_json(&wrapped).is_some());
    assert!(
        parse_server_update_manifest_json(&serde_json::json!({ "code": 200, "data": null }))
            .is_none()
    );
}

#[test]
fn test_privacy_curtain_safe_no_overlay_mode() {
    let mut curtain = PrivacyCurtainController::new();
    assert!(!curtain.is_os_overlay_active());
    curtain.activate("Bao tri ky thuat");
    assert!(curtain.state().active);
    assert!(!curtain.is_os_overlay_active());
    // Without PIN, emergency hotkey unlocks immediately
    assert!(curtain.try_emergency_unlock(None, true));
    assert!(!curtain.state().active);

    // With PIN, hotkey alone does not unlock
    curtain.set_unlock_pin("9876");
    curtain.activate("VIP session");
    assert!(!curtain.try_emergency_unlock(None, true));
    assert!(curtain.state().active);
    assert!(curtain.try_emergency_unlock(Some("9876"), false));
    assert!(!curtain.state().active);
}

#[tokio::test]
async fn test_inventory_delta_upload_mock_server() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;
    use workspace_agent::inventory::{
        DiskInfo, GpuInfo, HardwareInventory, upload_inventory_snapshot_if_changed,
    };

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let srv = tokio::spawn(async move {
        let mut received = 0usize;
        if let Ok((mut sock, _)) = listener.accept().await {
            let mut buf = vec![0u8; 4096];
            let n = sock.read(&mut buf).await.unwrap_or(0);
            let req_str = String::from_utf8_lossy(&buf[..n]);
            assert!(req_str.starts_with("POST /api/sysinfo"));
            assert!(req_str.contains("\"id\":\"102938475\""));
            received += 1;
            let resp = "HTTP/1.1 200 OK\r\nContent-Length: 15\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\nSYSINFO_UPDATED";
            let _ = sock.write_all(resp.as_bytes()).await;
        }
        received
    });

    let inv = HardwareInventory {
        cpu_name: "Intel i5-10400".into(),
        cpu_cores: 6,
        ram_total_mb: 16384,
        motherboard_model: "B460M".into(),
        motherboard_serial: "MB-123".into(),
        bios_serial: "BIOS-456".into(),
        disks: vec![DiskInfo {
            model: "SSD 512".into(),
            serial: "DSK-1".into(),
            size_gb: 512,
            media_type: "SSD".into(),
        }],
        gpus: vec![GpuInfo {
            name: "Intel UHD 630".into(),
            vram_mb: 1024,
            driver_version: "31.0".into(),
        }],
    };
    let client = reqwest::Client::new();
    let base = format!("http://{addr}");

    let h1 =
        upload_inventory_snapshot_if_changed(&client, &base, "102938475", "GUID-1", &inv, None)
            .await
            .unwrap();
    assert!(h1.is_some());

    // Same inventory & hash -> skipped without contacting server
    let h2 = upload_inventory_snapshot_if_changed(
        &client,
        &base,
        "102938475",
        "GUID-1",
        &inv,
        h1.as_deref(),
    )
    .await
    .unwrap();
    assert!(h2.is_none());

    assert_eq!(srv.await.unwrap(), 1);
}

#[test]
fn test_deployment_heartbeat_schema_and_wol_parse() {
    use workspace_agent::deployment::{
        build_deployment_ws_url, build_heartbeat_request, parse_ws_wol_job,
    };

    let hb = build_heartbeat_request("102938475", "GUID-99", "2.0.0", "PC-KHOA-NOI");
    let json = serde_json::to_value(&hb).unwrap();
    assert_eq!(json["device_id"], "102938475");
    assert_eq!(json["uuid"], "GUID-99");
    assert_eq!(json["agent_version"], "2.0.0");
    assert_eq!(json["hostname"], "PC-KHOA-NOI");
    assert!(json["os"].as_str().is_some());

    let ws_url = build_deployment_ws_url(
        "https://172.16.3.28/",
        "102938475",
        "GUID-99",
        "2.0.0",
        "PC KHOA NOI",
    )
    .unwrap();
    assert!(ws_url.starts_with("wss://172.16.3.28/api/agent/deployment/ws?"));
    assert!(ws_url.contains("device_id=102938475"));
    assert!(ws_url.contains("uuid=GUID-99"));
    assert!(ws_url.contains("hostname=PC%20KHOA%20NOI"));
    assert!(ws_url.contains("agent_version=2.0.0"));

    let wol_val = serde_json::json!({
        "type": "wol_job",
        "id": 42,
        "macs": ["AA:BB:CC:DD:EE:FF", "11-22-33-44-55-66"]
    });
    let job = parse_ws_wol_job(&wol_val).unwrap();
    assert_eq!(job.id, 42);
    assert_eq!(job.macs.len(), 2);
}

#[test]
fn test_password_policy_persistence() {
    use workspace_agent::identity::{load_password_policy, save_password_policy};

    let tmp = std::env::temp_dir().join("workspace_agent_policy_test");
    let _ = std::fs::remove_dir_all(&tmp);
    let policy = PasswordPolicy {
        vip_locked: true,
        custom_password_sha256: Some(hash_password_sha256("Secret@123")),
        managed_password_hash: None,
    };
    save_password_policy(&tmp, &policy).unwrap();
    let loaded = load_password_policy(&tmp);
    assert!(loaded.vip_locked);
    assert_eq!(loaded.custom_password_sha256, policy.custom_password_sha256);
    let _ = std::fs::remove_dir_all(&tmp);
}

#[test]
fn test_wallpaper_label_color_and_config_parsing() {
    assert_eq!(
        format_wallpaper_label("HA-CNTT-PC", Some("10.0.2.251")),
        "HA-CNTT-PC (10.0.2.251)"
    );
    assert_eq!(format_wallpaper_label("HA-CNTT-PC", None), "HA-CNTT-PC");
    assert_eq!(
        format_wallpaper_label("HA-CNTT-PC", Some("127.0.0.1")),
        "HA-CNTT-PC"
    );
    assert_eq!(
        format_wallpaper_label("HA-CNTT-PC", Some("169.254.10.2")),
        "HA-CNTT-PC"
    );

    assert_eq!(parse_hex_color_argb("#296AC4"), 0xFF29_6AC4);
    assert_eq!(parse_hex_color_argb("invalid"), 0xFF29_6AC4);

    let flat = r##"{"font_size":28,"image_url":"/api/wallpaper/image","max_width":300,"pos_x":750,"pos_y":100,"text_color":"#1E293B","updated_at":123}"##;
    let cfg_flat = parse_wallpaper_config_json(flat).unwrap();
    assert_eq!(cfg_flat.pos_x, 750.0);
    assert_eq!(cfg_flat.font_size, 28.0);
    assert_eq!(cfg_flat.text_color, "#1E293B");

    let wrapped = r##"{"code":200,"message":"ok","data":{"pos_x":760,"pos_y":101,"max_width":265,"font_size":32,"text_color":"#296AC4","file_hash":"abc","updated_at":456}}"##;
    let cfg_wrap = parse_wallpaper_config_json(wrapped).unwrap();
    assert_eq!(cfg_wrap.file_hash, "abc");
    assert_eq!(cfg_wrap.updated_at, 456);
}

#[test]
fn test_primary_ipv4_selection_excludes_virtual_and_apipa() {
    use std::net::Ipv4Addr;

    let candidates = vec![
        PrimaryIpCandidate {
            ip: Ipv4Addr::new(172, 20, 144, 1),
            name: "vEthernet (WSL (Hyper-V firewall))".into(),
            description: "Hyper-V Virtual Ethernet Adapter".into(),
            has_gateway: false,
            is_ethernet: true,
            is_wifi: false,
            is_virtual: true,
        },
        PrimaryIpCandidate {
            ip: Ipv4Addr::new(172, 19, 64, 1),
            name: "vEthernet (Default Switch)".into(),
            description: "Hyper-V Virtual Ethernet Adapter".into(),
            has_gateway: false,
            is_ethernet: true,
            is_wifi: false,
            is_virtual: true,
        },
        PrimaryIpCandidate {
            ip: Ipv4Addr::new(169, 254, 1, 2),
            name: "Wi-Fi".into(),
            description: "Intel(R) Wi-Fi 6".into(),
            has_gateway: false,
            is_ethernet: false,
            is_wifi: true,
            is_virtual: false,
        },
        PrimaryIpCandidate {
            ip: Ipv4Addr::new(10, 0, 2, 251),
            name: "Ethernet".into(),
            description: "Realtek PCIe GbE Family Controller".into(),
            has_gateway: true,
            is_ethernet: true,
            is_wifi: false,
            is_virtual: false,
        },
    ];
    assert_eq!(
        select_primary_ipv4_from_candidates(&candidates, Some(Ipv4Addr::new(10, 0, 2, 251))),
        Some("10.0.2.251".to_string())
    );

    let vm_only = vec![PrimaryIpCandidate {
        ip: Ipv4Addr::new(10, 0, 5, 20),
        name: "Ethernet0".into(),
        description: "vmxnet3 Ethernet Adapter".into(),
        has_gateway: true,
        is_ethernet: true,
        is_wifi: false,
        is_virtual: true,
    }];
    assert_eq!(
        select_primary_ipv4_from_candidates(&vm_only, None),
        Some("10.0.5.20".to_string())
    );

    let unusable = vec![PrimaryIpCandidate {
        ip: Ipv4Addr::new(169, 254, 8, 9),
        name: "Ethernet".into(),
        description: "Realtek".into(),
        has_gateway: false,
        is_ethernet: true,
        is_wifi: false,
        is_virtual: false,
    }];
    assert_eq!(select_primary_ipv4_from_candidates(&unusable, None), None);
}

#[cfg(windows)]
#[test]
fn test_render_stamped_wallpaper_gdiplus_on_template() {
    use workspace_agent::wallpaper::{WallpaperRenderConfig, render_stamped_wallpaper};

    let tpl = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests")
        .join("fixtures")
        .join("hinh_nen.jpg");
    assert!(tpl.exists(), "missing template at {}", tpl.display());

    let tmp = std::env::temp_dir().join(format!("bvdkkh_wp_render_test_{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp).unwrap();

    let dst_jpg = tmp.join("wallpaper.jpg");
    let cfg = WallpaperRenderConfig::default();

    let font_sz =
        render_stamped_wallpaper(&tpl, &dst_jpg, "HA-CNTT-PC (10.0.2.251)", &cfg).unwrap();
    assert!((15.0..=32.0).contains(&font_sz));

    let jpg_bytes = std::fs::read(&dst_jpg).unwrap();
    assert!(jpg_bytes.len() > 50_000);
    assert_eq!(&jpg_bytes[0..2], &[0xFF, 0xD8]);

    // Verify max_width = 0.0 (auto-width) does not shrink font down to 11px.
    let auto_cfg = WallpaperRenderConfig {
        max_width: 0.0,
        ..Default::default()
    };
    let auto_sz =
        render_stamped_wallpaper(&tpl, &dst_jpg, "HA-CNTT-PC (10.0.2.251)", &auto_cfg).unwrap();
    assert!(
        auto_sz >= 31.0,
        "auto-width font shrunk unexpectedly to {auto_sz}"
    );

    let _ = std::fs::remove_dir_all(&tmp);
}

#[test]
fn deployment_and_wallpaper_reject_cleartext_tokens_and_cross_origin_ssrf() {
    assert!(
        build_deployment_ws_url("http://172.16.3.28:21114", "123456789", "g", "2.0", "PC").is_err(),
        "non-loopback cleartext ws:// deployment must be blocked by default"
    );
    let wss = build_deployment_ws_url(
        "https://workspace.bvdkkh.local",
        "123456789",
        "g",
        "2.0",
        "PC",
    )
    .unwrap();
    assert!(wss.starts_with("wss://workspace.bvdkkh.local/api/agent/deployment/ws?"));
    assert!(!wss.contains("token="));

    assert!(
        resolve_same_origin_deploy_url(
            "https://workspace.bvdkkh.local",
            "https://evil.example/payload.exe"
        )
        .is_err()
    );
    assert!(
        resolve_same_origin_deploy_url(
            "https://workspace.bvdkkh.local",
            "/api/agent/packages/1/download"
        )
        .is_ok()
    );

    assert_eq!(
        resolve_remote_image_url(
            "https://workspace.bvdkkh.local",
            "https://evil.example/ssrf.jpg"
        ),
        None
    );
    assert_eq!(
        resolve_remote_image_url("https://workspace.bvdkkh.local", "/api/wallpaper/image")
            .as_deref(),
        Some("https://workspace.bvdkkh.local/api/wallpaper/image")
    );
}

#[test]
fn test_hospital_lan_ipv4_and_guid_normalization() {
    use std::net::Ipv4Addr;

    assert!(is_hospital_lan_ipv4(Ipv4Addr::new(10, 0, 2, 250)));
    assert!(is_hospital_lan_ipv4(Ipv4Addr::new(172, 16, 3, 28)));
    assert!(is_hospital_lan_ipv4(Ipv4Addr::new(172, 31, 255, 1)));
    assert!(!is_hospital_lan_ipv4(Ipv4Addr::new(192, 168, 1, 10)));
    assert!(!is_hospital_lan_ipv4(Ipv4Addr::new(10, 1, 0, 1)));
    assert!(!is_hospital_lan_ipv4(Ipv4Addr::new(169, 254, 1, 2)));
    assert!(!is_hospital_lan_ipv4(Ipv4Addr::new(8, 8, 8, 8)));

    assert_eq!(
        normalize_adapter_guid("{a1b2c3d4-e5f6-7890-abcd-ef1234567890}"),
        Some("A1B2C3D4-E5F6-7890-ABCD-EF1234567890".to_string())
    );
    assert_eq!(
        normalize_adapter_guid("  a1b2c3d4-e5f6-7890-abcd-ef1234567890 "),
        Some("A1B2C3D4-E5F6-7890-ABCD-EF1234567890".to_string())
    );
    assert_eq!(normalize_adapter_guid("{not-a-guid}"), None);
    assert_eq!(
        normalize_adapter_guid("a1b2c3d4e5f67890abcdef1234567890"),
        None
    );
    assert_eq!(
        normalize_adapter_guid("zzzzzzzz-e5f6-7890-abcd-ef1234567890"),
        None
    );
}

#[test]
fn test_full_device_telemetry_parser_and_filters() {
    use workspace_agent::inventory::{parse_full_device_telemetry_json, should_sync_telemetry};

    let raw = r#"{
        "hostname": "KHOA-NOI-01",
        "username": "BVDKKH\\bs.an",
        "os": "Microsoft Windows 11 Pro",
        "cpu": "Intel(R) Core(TM) i7-12700",
        "memory": "16 GB",
        "hardware_info": {
            "motherboard": {"Manufacturer": "ASUS", "Product": "B660M", "SerialNumber": "To be filled by O.E.M."},
            "bios": {"Manufacturer": "AMI", "Version": "1.0", "SerialNumber": "BIOS-999"},
            "ram_modules": {"DeviceLocator": "DIMM_A1", "CapacityGB": 16, "Speed": 3200},
            "storage_drives": [{"Model": "Samsung 980", "SerialNumber": "Default string", "SizeGB": 512, "MediaType": "SSD"}],
            "disks": [{"name": "C: (OS)", "mount_point": "C:", "total_gb": 250, "available_gb": 120}],
            "gpus": [
                {"Name": "Microsoft Basic Display Adapter", "AdapterRAM_MB": 0},
                {"Name": "NVIDIA RTX 3060", "AdapterRAM_MB": 12288, "DriverVersion": "551.86"}
            ],
            "printers": [{"Name": "HP M404", "PortName": "USB001", "Default": true}],
            "com_ports": [{"DeviceID": "COM1", "Name": "Medical Scale"}]
        },
        "network_info": [
            {"name": "Ethernet", "mac": "AA:BB:CC:DD:EE:FF", "ips": ["10.0.12.34"], "gateway": "10.0.12.1", "subnet": "255.255.255.0"}
        ]
    }"#;

    let t = parse_full_device_telemetry_json(raw).unwrap();
    assert_eq!(t.hostname, "KHOA-NOI-01");
    assert_eq!(t.username, "bs.an");
    assert_eq!(t.ip_address, "10.0.12.34");
    assert_eq!(t.hardware_info["motherboard"]["SerialNumber"], "");
    assert_eq!(t.hardware_info["bios"]["SerialNumber"], "BIOS-999");
    assert_eq!(t.hardware_info["storage_drives"][0]["SerialNumber"], "");
    assert_eq!(t.hardware_info["ram_modules"].as_array().unwrap().len(), 1);
    assert_eq!(t.hardware_info["disks"].as_array().unwrap().len(), 1);
    assert_eq!(t.hardware_info["gpus"].as_array().unwrap().len(), 1);
    assert_eq!(t.hardware_info["gpus"][0]["Name"], "NVIDIA RTX 3060");
    assert_eq!(t.network_info[0]["mac"], "AA:BB:CC:DD:EE:FF");

    let (changed1, h1) = should_sync_telemetry(None, &t).unwrap();
    assert!(changed1);
    let (changed2, _) = should_sync_telemetry(Some(&h1), &t).unwrap();
    assert!(!changed2);
}

#[tokio::test]
async fn test_full_telemetry_upload_sends_bearer_token_and_objects() {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;
    use workspace_agent::inventory::{FullDeviceTelemetry, upload_telemetry_snapshot_if_changed};

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let srv = tokio::spawn(async move {
        let (mut sock, _) = listener.accept().await.unwrap();
        let mut buf = vec![0u8; 8192];
        let n = sock.read(&mut buf).await.unwrap();
        let req_str = String::from_utf8_lossy(&buf[..n]).to_string();
        let resp = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n{}";
        let _ = sock.write_all(resp.as_bytes()).await;
        req_str
    });

    let telemetry = FullDeviceTelemetry {
        hostname: "PC-TEST".into(),
        username: "nv01".into(),
        os: "Windows 11 Pro".into(),
        cpu: "i5-12400".into(),
        memory: "16 GB".into(),
        ip_address: "172.16.20.15".into(),
        hardware_info: serde_json::json!({ "motherboard": { "Product": "B660" } }),
        network_info: serde_json::json!([{ "name": "Ethernet", "mac": "11:22:33:44:55:66", "ips": ["172.16.20.15"] }]),
    };

    let client = reqwest::Client::new();
    let h = upload_telemetry_snapshot_if_changed(
        &client,
        &format!("http://{addr}"),
        "102938475",
        "GUID-1",
        Some("dev-tok-123"),
        &telemetry,
        None,
    )
    .await
    .unwrap();
    assert!(h.is_some());

    let req_raw = srv.await.unwrap();
    let lower = req_raw.to_ascii_lowercase();
    assert!(
        lower.contains("authorization: bearer dev-tok-123"),
        "{req_raw}"
    );
    assert!(
        req_raw.contains("\"device_code\":\"102938475\""),
        "{req_raw}"
    );
    assert!(
        req_raw.contains("\"hardware_info\":{\"motherboard\""),
        "{req_raw}"
    );
    assert!(req_raw.contains("\"network_info\":[{\"ips\""), "{req_raw}");
}
