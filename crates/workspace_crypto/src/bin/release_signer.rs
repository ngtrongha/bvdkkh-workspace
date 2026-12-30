//! Offline Ed25519 release manifest signer/verifier CLI (`keygen`, `sign`, `verify`).

use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use ed25519_dalek::SigningKey;
use rand::RngCore;
use serde_json::Value;
use std::fs;
use workspace_crypto::{
    parse_ed25519_signing_key_b64, parse_ed25519_verifying_key_b64, sign_release_manifest,
    verify_release_manifest,
};

fn usage() -> ! {
    eprintln!(
        "Usage:\n  release-signer keygen\n  release-signer sign --manifest <path> [--key-env <ENV>]\n  release-signer verify --manifest <path> --pubkey <base64url>"
    );
    std::process::exit(2);
}

fn flag_value(args: &[String], flag: &str) -> Option<String> {
    args.windows(2).find(|w| w[0] == flag).map(|w| w[1].clone())
}

fn read_manifest(path: &str) -> Value {
    let raw = fs::read_to_string(path).unwrap_or_else(|e| {
        eprintln!("Failed to read manifest '{path}': {e}");
        std::process::exit(1);
    });
    let trimmed = raw.strip_prefix('\u{feff}').unwrap_or(&raw);
    serde_json::from_str(trimmed).unwrap_or_else(|e| {
        eprintln!("Failed to parse manifest JSON '{path}': {e}");
        std::process::exit(1);
    })
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() {
        usage();
    }

    match args[0].as_str() {
        "keygen" => {
            let mut seed = [0u8; 32];
            rand::rngs::OsRng.fill_bytes(&mut seed);
            let sk = SigningKey::from_bytes(&seed);
            let pk = sk.verifying_key();
            println!("PRIVATE_KEY_B64={}", URL_SAFE_NO_PAD.encode(seed));
            println!("PUBLIC_KEY_B64={}", URL_SAFE_NO_PAD.encode(pk.to_bytes()));
        }
        "sign" => {
            let manifest_path = flag_value(&args[1..], "--manifest").unwrap_or_else(|| usage());
            let key_env = flag_value(&args[1..], "--key-env")
                .unwrap_or_else(|| "RELEASE_SIGNING_PRIVATE_KEY_B64".to_string());
            let key_b64 = std::env::var(&key_env).unwrap_or_else(|_| {
                eprintln!("Environment variable '{key_env}' is not set");
                std::process::exit(1);
            });
            let sk = parse_ed25519_signing_key_b64(&key_b64).unwrap_or_else(|e| {
                eprintln!("Invalid Ed25519 signing key: {e}");
                std::process::exit(1);
            });
            let mut manifest = read_manifest(&manifest_path);
            sign_release_manifest(&mut manifest, &sk).unwrap_or_else(|e| {
                eprintln!("Failed to sign manifest: {e}");
                std::process::exit(1);
            });
            let formatted = serde_json::to_string_pretty(&manifest).unwrap();
            fs::write(&manifest_path, formatted).unwrap_or_else(|e| {
                eprintln!("Failed to write signed manifest '{manifest_path}': {e}");
                std::process::exit(1);
            });
            println!("Signed manifest: {manifest_path}");
        }
        "verify" => {
            let manifest_path = flag_value(&args[1..], "--manifest").unwrap_or_else(|| usage());
            let pubkey_b64 = flag_value(&args[1..], "--pubkey").unwrap_or_else(|| usage());
            let pk = parse_ed25519_verifying_key_b64(&pubkey_b64).unwrap_or_else(|e| {
                eprintln!("Invalid Ed25519 public key: {e}");
                std::process::exit(1);
            });
            let manifest = read_manifest(&manifest_path);
            if let Err(e) = verify_release_manifest(&manifest, &pk) {
                eprintln!("Manifest signature verification FAILED: {e}");
                std::process::exit(1);
            }
            println!("Manifest signature VALID: {manifest_path}");
        }
        _ => usage(),
    }
}
