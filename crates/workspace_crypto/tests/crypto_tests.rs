use workspace_crypto::*;

const TEST_SECRET: &[u8] = b"bvdkkh-test-signing-secret-must-be-32-bytes!";

#[test]
fn jwt_sign_verify_and_security_rejections() {
    let claims = RelaySessionClaims {
        sub: "42".to_string(),
        actor_name: "KTV Ha".to_string(),
        target_device_code: "123456789".to_string(),
        session_id: "sess-1".to_string(),
        mode: "desktop".to_string(),
        is_vip: true,
        auto_auth_allowed: false,
        iat: 1_700_000_000,
        exp: 1_700_000_060,
    };

    assert!(matches!(
        sign_hs256(&claims, b"short"),
        Err(CryptoError::WeakSecret)
    ));

    let token = sign_hs256(&claims, TEST_SECRET).unwrap();
    let parsed: RelaySessionClaims = verify_hs256(&token, TEST_SECRET, 1_700_000_010).unwrap();
    assert_eq!(parsed, claims);

    // Expired
    assert!(matches!(
        verify_hs256::<RelaySessionClaims>(&token, TEST_SECRET, 1_700_000_060),
        Err(CryptoError::TokenExpired)
    ));

    // Tampered payload
    let mut parts: Vec<&str> = token.split('.').collect();
    let tampered_payload = format!("{}A", &parts[1][..parts[1].len() - 1]);
    parts[1] = &tampered_payload;
    let tampered = parts.join(".");
    assert!(matches!(
        verify_hs256::<RelaySessionClaims>(&tampered, TEST_SECRET, 1_700_000_010),
        Err(CryptoError::InvalidSignature)
    ));

    // Wrong secret
    assert!(matches!(
        verify_hs256::<RelaySessionClaims>(
            &token,
            b"another-32-byte-secret-key-for-testing!",
            1_700_000_010
        ),
        Err(CryptoError::InvalidSignature)
    ));
}

#[test]
fn go_to_rust_hs256_jwt_interop() {
    // Golden vector signed by Go backend service.SignRelayHS256
    let go_token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiI0MiIsImFjdG9yX25hbWUiOiJLVFYgSGEiLCJ0YXJnZXRfZGV2aWNlX2NvZGUiOiIxMjM0NTY3ODkiLCJzZXNzaW9uX2lkIjoic2Vzcy1jcm9zcy1sYW5nLTEiLCJtb2RlIjoiZGVza3RvcCIsImlzX3ZpcCI6dHJ1ZSwiYXV0b19hdXRoX2FsbG93ZWQiOmZhbHNlLCJpYXQiOjE3MDAwMDAwMDAsImV4cCI6MTcwMDAwMDA2MH0.ab7eq4rqLekllI9an6isZ2wfij2xHZiG8RE1UkjOAcc";
    let parsed: RelaySessionClaims = verify_hs256(go_token, TEST_SECRET, 1_700_000_010).unwrap();
    assert_eq!(parsed.sub, "42");
    assert_eq!(parsed.actor_name, "KTV Ha");
    assert_eq!(parsed.target_device_code, "123456789");
    assert_eq!(parsed.session_id, "sess-cross-lang-1");
    assert_eq!(parsed.mode, "desktop");
    assert!(parsed.is_vip);
    assert!(!parsed.auto_auth_allowed);
}

#[test]
fn x25519_chacha20_bidirectional_e2ee_and_anti_replay() {
    let viewer_kp = EphemeralKeyPair::generate();
    let host_kp = EphemeralKeyPair::generate();
    let viewer_pub = viewer_kp.public_bytes();
    let host_pub = host_kp.public_bytes();

    let mut viewer_cipher = viewer_kp.derive_session_cipher(host_pub, true).unwrap();
    let mut host_cipher = host_kp.derive_session_cipher(viewer_pub, false).unwrap();

    let pkt1 = viewer_cipher.encrypt(b"hello host", b"ch-control").unwrap();
    let pkt2 = viewer_cipher.encrypt(b"frame 2", b"ch-video").unwrap();

    assert_eq!(
        host_cipher.decrypt(&pkt1, b"ch-control").unwrap(),
        b"hello host"
    );
    // Replay of pkt1 must fail
    assert!(matches!(
        host_cipher.decrypt(&pkt1, b"ch-control"),
        Err(CryptoError::ReplayDetected(0))
    ));
    // Wrong AAD must fail
    assert!(matches!(
        host_cipher.decrypt(&pkt2, b"wrong-aad"),
        Err(CryptoError::DecryptFailed)
    ));
    // Valid pkt2 succeeds
    assert_eq!(host_cipher.decrypt(&pkt2, b"ch-video").unwrap(), b"frame 2");

    // Reverse direction
    let reply = host_cipher.encrypt(b"ack", b"ch-control").unwrap();
    assert_eq!(
        viewer_cipher.decrypt(&reply, b"ch-control").unwrap(),
        b"ack"
    );
}

#[test]
fn rejects_all_zero_low_order_x25519_public_key() {
    let kp = EphemeralKeyPair::generate();
    assert!(matches!(
        kp.derive_session_cipher([0u8; 32], true),
        Err(CryptoError::InvalidKey)
    ));
}

#[test]
fn pbkdf2_salted_hashing_and_verification() {
    let h1 = hash_secret_pbkdf2("KhoaNoi@2026");
    let h2 = hash_secret_pbkdf2("KhoaNoi@2026");
    assert_ne!(h1, h2);
    assert!(verify_secret_hash("KhoaNoi@2026", &h1, None));
    assert!(!verify_secret_hash("WrongPass", &h1, None));
}

#[test]
fn ed25519_jwt_sign_verify_and_security_rejections() {
    use ed25519_dalek::SigningKey;

    let signing_key = SigningKey::from_bytes(&[7u8; 32]);
    let verifying_key = signing_key.verifying_key();
    let other_key = SigningKey::from_bytes(&[9u8; 32]).verifying_key();

    let claims = RelaySessionClaims {
        sub: "emp-001".to_string(),
        actor_name: "KTV Ha".to_string(),
        target_device_code: "123456789".to_string(),
        session_id: "sess-ed-1".to_string(),
        mode: "desktop".to_string(),
        is_vip: false,
        auto_auth_allowed: true,
        iat: 1_700_000_000,
        exp: 1_700_000_060,
    };

    let token = sign_ed25519(&claims, &signing_key).unwrap();
    let parsed: RelaySessionClaims = verify_ed25519(&token, &verifying_key, 1_700_000_010).unwrap();
    assert_eq!(parsed, claims);

    // Wrong key rejected
    assert!(matches!(
        verify_ed25519::<RelaySessionClaims>(&token, &other_key, 1_700_000_010),
        Err(CryptoError::InvalidSignature)
    ));

    // Expired rejected
    assert!(matches!(
        verify_ed25519::<RelaySessionClaims>(&token, &verifying_key, 1_700_000_060),
        Err(CryptoError::TokenExpired)
    ));

    // Algorithm confusion (HS256 passed to Ed25519 verifier) rejected
    let hs_token = sign_hs256(&claims, TEST_SECRET).unwrap();
    assert!(matches!(
        verify_ed25519::<RelaySessionClaims>(&hs_token, &verifying_key, 1_700_000_010),
        Err(CryptoError::UnsupportedJwtHeader)
    ));

    // Tampered payload rejected
    let mut parts: Vec<&str> = token.split('.').collect();
    let tampered_payload = format!("{}A", &parts[1][..parts[1].len() - 1]);
    parts[1] = &tampered_payload;
    let tampered = parts.join(".");
    assert!(matches!(
        verify_ed25519::<RelaySessionClaims>(&tampered, &verifying_key, 1_700_000_010),
        Err(CryptoError::InvalidSignature)
    ));
}

#[test]
fn device_binding_ed25519_signature_rejects_spoofed_device_or_user() {
    use ed25519_dalek::{Signer, SigningKey, Verifier};
    use shared_protocol::workspace_identity::device_binding_signing_bytes;
    use uuid::Uuid;

    let host_key = SigningKey::from_bytes(&[11u8; 32]);
    let host_pub = host_key.verifying_key();
    let user_id = Uuid::from_u128(0x1001);
    let spoofed_user_id = Uuid::from_u128(0x1002);
    let client_device_id = Uuid::from_u128(0x2001);

    let msg = device_binding_signing_bytes(
        "102938475",
        user_id,
        client_device_id,
        "nonce-123",
        1_700_000_000,
    );
    let sig = host_key.sign(&msg);
    assert!(host_pub.verify(&msg, &sig).is_ok());

    let spoofed_device = device_binding_signing_bytes(
        "999888777",
        user_id,
        client_device_id,
        "nonce-123",
        1_700_000_000,
    );
    assert!(host_pub.verify(&spoofed_device, &sig).is_err());

    let spoofed_user = device_binding_signing_bytes(
        "102938475",
        spoofed_user_id,
        client_device_id,
        "nonce-123",
        1_700_000_000,
    );
    assert!(host_pub.verify(&spoofed_user, &sig).is_err());
}
