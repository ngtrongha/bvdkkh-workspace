use std::sync::Arc;
use std::sync::atomic::Ordering;
use tokio::sync::watch;
use workspace_agent::privacy_curtain::{PrivacyCurtainController, hash_unlock_pin};
use workspace_host::ipc::{HostIpcState, load_unlock_pin_hash, send_ipc_command, spawn_ipc_server};

#[test]
fn ipc_roundtrip_and_unlock_pin_autoload() {
    let dir = std::env::temp_dir().join(format!(
        "workspace_host_ipc_unit_test_{}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();

    // Verify PIN hash load and constant-time unlock check
    let expected_hash = hash_unlock_pin("2468");
    std::fs::write(dir.join("bvdkkh_unlock_pin.sha256"), &expected_hash).unwrap();
    let loaded = load_unlock_pin_hash(&dir);
    assert_eq!(loaded.as_deref(), Some(expected_hash.as_str()));

    let mut curtain = PrivacyCurtainController::new();
    curtain.set_unlock_pin_hash(loaded);
    curtain.activate("test");
    assert!(!curtain.try_emergency_unlock(None, true));
    assert!(!curtain.try_emergency_unlock(Some("0000"), false));
    assert!(curtain.try_emergency_unlock(Some("2468"), false));

    // Verify loopback IPC status + deactivate_curtain + cleanup
    let state = Arc::new(HostIpcState::new("123456789".to_string()));
    state.host_ready.store(true, Ordering::Release);
    state.privacy_curtain_active.store(true, Ordering::Release);

    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let handle = spawn_ipc_server(dir.clone(), state.clone(), shutdown_rx).unwrap();

    let st = send_ipc_command(&dir, "status").unwrap();
    assert!(st.ok);
    assert!(st.host_ready);
    assert!(st.privacy_curtain_active);
    assert_eq!(st.device_code, "123456789");

    let deact = send_ipc_command(&dir, "deactivate_curtain").unwrap();
    assert!(deact.ok);
    assert!(!deact.privacy_curtain_active);
    assert!(state.take_deactivate_curtain_request());

    let _ = shutdown_tx.send(true);
    let _ = handle.join();
    assert!(!dir.join("bvdkkh_ipc.json").exists());
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn ipc_sign_device_binding_verifies_with_machine_public_key_and_rejects_invalid_payload() {
    use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
    use ed25519_dalek::{Signature, Verifier};
    use shared_protocol::workspace_identity::{SignedDeviceBinding, device_binding_signing_bytes};
    use uuid::Uuid;

    let dir = std::env::temp_dir().join(format!(
        "workspace_host_ipc_bind_test_{}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();

    let state = Arc::new(HostIpcState::new("555666777".to_string()));
    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let handle = spawn_ipc_server(dir.clone(), state.clone(), shutdown_rx).unwrap();

    // Invalid UUID rejected fail-closed
    let bad = workspace_host::ipc::send_ipc_request(
        &dir,
        "sign_device_binding",
        serde_json::json!({
            "user_id": "not-a-uuid",
            "client_device_id": Uuid::now_v7().to_string(),
            "nonce": "abc"
        }),
    )
    .unwrap();
    assert!(!bad.ok);

    // Empty nonce rejected fail-closed
    let bad_nonce = workspace_host::ipc::send_ipc_request(
        &dir,
        "sign_device_binding",
        serde_json::json!({
            "user_id": Uuid::now_v7().to_string(),
            "client_device_id": Uuid::now_v7().to_string(),
            "nonce": ""
        }),
    )
    .unwrap();
    assert!(!bad_nonce.ok);

    // Valid challenge signed by machine key verifies cryptographically
    let uid = Uuid::now_v7();
    let dev_id = Uuid::now_v7();
    let ok = workspace_host::ipc::send_ipc_request(
        &dir,
        "sign_device_binding",
        serde_json::json!({
            "user_id": uid.to_string(),
            "client_device_id": dev_id.to_string(),
            "nonce": "challenge-nonce-1"
        }),
    )
    .unwrap();
    assert!(ok.ok, "sign_device_binding failed: {}", ok.message);
    let signed: SignedDeviceBinding = serde_json::from_value(ok.data).unwrap();
    assert_eq!(signed.device_code, "555666777");
    assert_eq!(signed.user_id, uid);
    assert_eq!(signed.client_device_id, dev_id);
    assert_eq!(signed.nonce, "challenge-nonce-1");

    let msg = device_binding_signing_bytes(
        &signed.device_code,
        signed.user_id,
        signed.client_device_id,
        &signed.nonce,
        signed.issued_at_unix,
    );
    let sig_bytes: [u8; 64] = URL_SAFE_NO_PAD
        .decode(&signed.machine_signature_b64)
        .unwrap()
        .try_into()
        .unwrap();
    let sig = Signature::from_bytes(&sig_bytes);
    state
        .machine_key
        .verifying_key()
        .verify(&msg, &sig)
        .expect("signature must verify with host machine public key");

    let _ = shutdown_tx.send(true);
    let _ = handle.join();
    let _ = std::fs::remove_dir_all(&dir);
}
