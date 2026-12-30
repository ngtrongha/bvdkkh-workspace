use crate::CryptoError;
use chacha20poly1305::{
    ChaCha20Poly1305, Nonce,
    aead::{Aead, KeyInit, Payload},
};
use rand::rngs::OsRng;
use sha2::{Digest, Sha256};
use x25519_dalek::{PublicKey, StaticSecret};

pub struct EphemeralKeyPair {
    secret: StaticSecret,
    public: PublicKey,
}

impl EphemeralKeyPair {
    pub fn generate() -> Self {
        let secret = StaticSecret::random_from_rng(OsRng);
        let public = PublicKey::from(&secret);
        Self { secret, public }
    }

    pub fn public_bytes(&self) -> [u8; 32] {
        self.public.to_bytes()
    }

    pub fn derive_session_cipher(
        self,
        peer_public_bytes: [u8; 32],
        is_initiator: bool,
    ) -> Result<SessionCipher, CryptoError> {
        let peer_pub = PublicKey::from(peer_public_bytes);
        let shared = self.secret.diffie_hellman(&peer_pub);
        if !shared.was_contributory() {
            return Err(CryptoError::InvalidKey);
        }

        let init_to_resp =
            derive_directional_key(shared.as_bytes(), b"bvdkkh-e2ee-v1-init-to-resp");
        let resp_to_init =
            derive_directional_key(shared.as_bytes(), b"bvdkkh-e2ee-v1-resp-to-init");

        let (send_key, recv_key) = if is_initiator {
            (init_to_resp, resp_to_init)
        } else {
            (resp_to_init, init_to_resp)
        };

        Ok(SessionCipher {
            send_cipher: ChaCha20Poly1305::new((&send_key).into()),
            recv_cipher: ChaCha20Poly1305::new((&recv_key).into()),
            send_seq: 0,
            expected_recv_seq: 0,
        })
    }
}

fn derive_directional_key(shared_secret: &[u8], domain: &[u8]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(domain);
    hasher.update(shared_secret);
    hasher.finalize().into()
}

pub struct SessionSender {
    cipher: ChaCha20Poly1305,
    send_seq: u64,
}

impl SessionSender {
    pub fn encrypt(&mut self, plaintext: &[u8], aad: &[u8]) -> Result<Vec<u8>, CryptoError> {
        let seq = self.send_seq;
        self.send_seq = self
            .send_seq
            .checked_add(1)
            .ok_or(CryptoError::SequenceOverflow)?;

        let nonce_bytes = seq_to_nonce(seq);
        let ciphertext = self
            .cipher
            .encrypt(
                Nonce::from_slice(&nonce_bytes),
                Payload {
                    msg: plaintext,
                    aad,
                },
            )
            .map_err(|_| CryptoError::EncryptFailed)?;

        let mut out = Vec::with_capacity(8 + ciphertext.len());
        out.extend_from_slice(&seq.to_be_bytes());
        out.extend_from_slice(&ciphertext);
        Ok(out)
    }
}

pub struct SessionReceiver {
    cipher: ChaCha20Poly1305,
    expected_recv_seq: u64,
}

impl SessionReceiver {
    pub fn decrypt(&mut self, packet: &[u8], aad: &[u8]) -> Result<Vec<u8>, CryptoError> {
        if packet.len() < 8 {
            return Err(CryptoError::TruncatedCiphertext);
        }
        let seq = u64::from_be_bytes([
            packet[0], packet[1], packet[2], packet[3], packet[4], packet[5], packet[6], packet[7],
        ]);
        if seq < self.expected_recv_seq {
            return Err(CryptoError::ReplayDetected(seq));
        }

        let nonce_bytes = seq_to_nonce(seq);
        let plaintext = self
            .cipher
            .decrypt(
                Nonce::from_slice(&nonce_bytes),
                Payload {
                    msg: &packet[8..],
                    aad,
                },
            )
            .map_err(|_| CryptoError::DecryptFailed)?;

        self.expected_recv_seq = seq.checked_add(1).ok_or(CryptoError::SequenceOverflow)?;
        Ok(plaintext)
    }
}

pub struct SessionCipher {
    send_cipher: ChaCha20Poly1305,
    recv_cipher: ChaCha20Poly1305,
    send_seq: u64,
    expected_recv_seq: u64,
}

impl SessionCipher {
    /// Splits this cipher into independent full-duplex sender and receiver halves.
    pub fn into_split(self) -> (SessionSender, SessionReceiver) {
        (
            SessionSender {
                cipher: self.send_cipher,
                send_seq: self.send_seq,
            },
            SessionReceiver {
                cipher: self.recv_cipher,
                expected_recv_seq: self.expected_recv_seq,
            },
        )
    }

    pub fn encrypt(&mut self, plaintext: &[u8], aad: &[u8]) -> Result<Vec<u8>, CryptoError> {
        let seq = self.send_seq;
        self.send_seq = self
            .send_seq
            .checked_add(1)
            .ok_or(CryptoError::SequenceOverflow)?;

        let nonce_bytes = seq_to_nonce(seq);
        let ciphertext = self
            .send_cipher
            .encrypt(
                Nonce::from_slice(&nonce_bytes),
                Payload {
                    msg: plaintext,
                    aad,
                },
            )
            .map_err(|_| CryptoError::EncryptFailed)?;

        let mut out = Vec::with_capacity(8 + ciphertext.len());
        out.extend_from_slice(&seq.to_be_bytes());
        out.extend_from_slice(&ciphertext);
        Ok(out)
    }

    pub fn decrypt(&mut self, packet: &[u8], aad: &[u8]) -> Result<Vec<u8>, CryptoError> {
        if packet.len() < 8 {
            return Err(CryptoError::TruncatedCiphertext);
        }
        let seq = u64::from_be_bytes([
            packet[0], packet[1], packet[2], packet[3], packet[4], packet[5], packet[6], packet[7],
        ]);
        if seq < self.expected_recv_seq {
            return Err(CryptoError::ReplayDetected(seq));
        }

        let nonce_bytes = seq_to_nonce(seq);
        let plaintext = self
            .recv_cipher
            .decrypt(
                Nonce::from_slice(&nonce_bytes),
                Payload {
                    msg: &packet[8..],
                    aad,
                },
            )
            .map_err(|_| CryptoError::DecryptFailed)?;

        self.expected_recv_seq = seq.checked_add(1).ok_or(CryptoError::SequenceOverflow)?;
        Ok(plaintext)
    }
}

fn seq_to_nonce(seq: u64) -> [u8; 12] {
    let mut nonce = [0u8; 12];
    nonce[4..12].copy_from_slice(&seq.to_be_bytes());
    nonce
}
