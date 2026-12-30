use crate::TransportError;
use bytes::BytesMut;
use futures_util::{
    SinkExt, StreamExt,
    stream::{SplitSink, SplitStream},
};
use subtle::ConstantTimeEq;
use tokio::net::TcpStream;
use tokio_tungstenite::{
    MaybeTlsStream, WebSocketStream, connect_async_with_config, tungstenite::Message,
};
use tokio_util::codec::Framed;
use workspace_crypto::{
    CryptoError, EphemeralKeyPair, SessionCipher, SessionReceiver, SessionSender,
};
use workspace_proto::{
    Channel, ControlMsg, Frame, FrameCodec, FrameFlags, PeerInfo, PeerRole, SessionMode,
    SignalingMsg,
};

type WsStream = WebSocketStream<MaybeTlsStream<TcpStream>>;

pub enum FrameSender {
    Tcp(SplitSink<Framed<TcpStream, FrameCodec>, Frame>),
    Ws(Box<SplitSink<WsStream, Message>>),
}

impl FrameSender {
    pub async fn send_frame(&mut self, frame: Frame) -> Result<(), TransportError> {
        match self {
            Self::Tcp(s) => s.send(frame).await.map_err(TransportError::Proto),
            Self::Ws(ws) => {
                let raw = frame.encode()?;
                ws.send(Message::Binary(raw))
                    .await
                    .map_err(|e| TransportError::WebSocket(e.to_string()))
            }
        }
    }
}

pub enum FrameReceiver {
    Tcp(SplitStream<Framed<TcpStream, FrameCodec>>),
    Ws(Box<SplitStream<WsStream>>),
}

impl FrameReceiver {
    pub async fn recv_frame(&mut self) -> Result<Frame, TransportError> {
        match self {
            Self::Tcp(f) => match f.next().await {
                Some(Ok(frame)) => Ok(frame),
                Some(Err(e)) => Err(TransportError::Proto(e)),
                None => Err(TransportError::Closed),
            },
            Self::Ws(ws) => loop {
                match ws.next().await {
                    Some(Ok(Message::Binary(raw))) => {
                        let mut buf = BytesMut::from(raw.as_ref());
                        return Frame::decode(&mut buf)?.ok_or(TransportError::Closed);
                    }
                    Some(Ok(Message::Close(_))) | None => return Err(TransportError::Closed),
                    Some(Ok(_)) => continue,
                    Some(Err(e)) => return Err(TransportError::WebSocket(e.to_string())),
                }
            },
        }
    }
}

pub enum FrameTransport {
    Tcp(Framed<TcpStream, FrameCodec>),
    Ws(Box<WsStream>),
}

impl FrameTransport {
    pub fn into_split(self) -> (FrameSender, FrameReceiver) {
        match self {
            Self::Tcp(f) => {
                let (sink, stream) = f.split();
                (FrameSender::Tcp(sink), FrameReceiver::Tcp(stream))
            }
            Self::Ws(ws) => {
                let (sink, stream) = (*ws).split();
                (
                    FrameSender::Ws(Box::new(sink)),
                    FrameReceiver::Ws(Box::new(stream)),
                )
            }
        }
    }
    pub fn from_tcp_stream(stream: TcpStream) -> Self {
        let _ = stream.set_nodelay(true);
        Self::Tcp(Framed::new(stream, FrameCodec))
    }

    pub async fn connect_tcp(addr: &str) -> Result<Self, TransportError> {
        let stream = TcpStream::connect(addr).await?;
        Ok(Self::from_tcp_stream(stream))
    }

    pub async fn connect_ws(url: &str) -> Result<Self, TransportError> {
        let (ws, _) = connect_async_with_config(url, None, true)
            .await
            .map_err(|e| TransportError::WebSocket(e.to_string()))?;
        Ok(Self::Ws(Box::new(ws)))
    }

    pub async fn send_frame(&mut self, frame: Frame) -> Result<(), TransportError> {
        match self {
            Self::Tcp(f) => f.send(frame).await.map_err(TransportError::Proto),
            Self::Ws(ws) => {
                let raw = frame.encode()?;
                ws.send(Message::Binary(raw))
                    .await
                    .map_err(|e| TransportError::WebSocket(e.to_string()))
            }
        }
    }

    pub async fn recv_frame(&mut self) -> Result<Frame, TransportError> {
        match self {
            Self::Tcp(f) => match f.next().await {
                Some(Ok(frame)) => Ok(frame),
                Some(Err(e)) => Err(TransportError::Proto(e)),
                None => Err(TransportError::Closed),
            },
            Self::Ws(ws) => loop {
                match ws.next().await {
                    Some(Ok(Message::Binary(raw))) => {
                        let mut buf = BytesMut::from(raw.as_ref());
                        return Frame::decode(&mut buf)?.ok_or(TransportError::Closed);
                    }
                    Some(Ok(Message::Close(_))) | None => return Err(TransportError::Closed),
                    Some(Ok(_)) => continue,
                    Some(Err(e)) => return Err(TransportError::WebSocket(e.to_string())),
                }
            },
        }
    }
}

pub struct EncryptedSender {
    tx: FrameSender,
    cipher: SessionSender,
}

impl EncryptedSender {
    pub async fn send_encrypted(
        &mut self,
        channel: Channel,
        plaintext: &[u8],
    ) -> Result<(), TransportError> {
        let aad = [channel as u8];
        let sealed = self.cipher.encrypt(plaintext, &aad)?;
        let frame = Frame::new(channel, FrameFlags::ENCRYPTED, sealed);
        self.tx.send_frame(frame).await
    }
}

pub struct EncryptedReceiver {
    rx: FrameReceiver,
    cipher: SessionReceiver,
}

impl EncryptedReceiver {
    pub async fn recv_decrypted(&mut self) -> Result<(Channel, Vec<u8>), TransportError> {
        let frame = self.rx.recv_frame().await?;
        if (frame.flags & FrameFlags::ENCRYPTED) == 0 {
            return Err(TransportError::Crypto(CryptoError::DecryptFailed));
        }
        let aad = [frame.channel as u8];
        let plain = self.cipher.decrypt(&frame.payload, &aad)?;
        Ok((frame.channel, plain))
    }
}

pub struct EncryptedSessionStream {
    transport: FrameTransport,
    cipher: SessionCipher,
}

impl EncryptedSessionStream {
    pub fn new(transport: FrameTransport, cipher: SessionCipher) -> Self {
        Self { transport, cipher }
    }

    pub fn into_split(self) -> (EncryptedSender, EncryptedReceiver) {
        let (tx, rx) = self.transport.into_split();
        let (tx_c, rx_c) = self.cipher.into_split();
        (
            EncryptedSender { tx, cipher: tx_c },
            EncryptedReceiver { rx, cipher: rx_c },
        )
    }

    pub async fn send_encrypted(
        &mut self,
        channel: Channel,
        plaintext: &[u8],
    ) -> Result<(), TransportError> {
        let aad = [channel as u8];
        let sealed = self.cipher.encrypt(plaintext, &aad)?;
        let frame = Frame::new(channel, FrameFlags::ENCRYPTED, sealed);
        self.transport.send_frame(frame).await
    }

    pub async fn recv_decrypted(&mut self) -> Result<(Channel, Vec<u8>), TransportError> {
        let frame = self.transport.recv_frame().await?;
        if (frame.flags & FrameFlags::ENCRYPTED) == 0 {
            return Err(TransportError::Crypto(CryptoError::DecryptFailed));
        }
        let aad = [frame.channel as u8];
        let plain = self.cipher.decrypt(&frame.payload, &aad)?;
        Ok((frame.channel, plain))
    }
}

pub struct HostRelayClient;

impl HostRelayClient {
    pub async fn register_tcp(
        addr: &str,
        msg: SignalingMsg,
    ) -> Result<FrameTransport, TransportError> {
        let mut t = FrameTransport::connect_tcp(addr).await?;
        t.send_frame(Frame::json(Channel::Signaling, &msg)?).await?;
        let ack = t.recv_frame().await?;
        match ack.parse_json::<SignalingMsg>()? {
            SignalingMsg::HostRegistered { .. } => Ok(t),
            SignalingMsg::Error { code, message } => {
                Err(TransportError::Rejected { code, message })
            }
            _ => Err(TransportError::Closed),
        }
    }

    pub async fn register_ws(
        url: &str,
        msg: SignalingMsg,
    ) -> Result<FrameTransport, TransportError> {
        let mut t = FrameTransport::connect_ws(url).await?;
        t.send_frame(Frame::json(Channel::Signaling, &msg)?).await?;
        let ack = t.recv_frame().await?;
        match ack.parse_json::<SignalingMsg>()? {
            SignalingMsg::HostRegistered { .. } => Ok(t),
            SignalingMsg::Error { code, message } => {
                Err(TransportError::Rejected { code, message })
            }
            _ => Err(TransportError::Closed),
        }
    }

    pub async fn accept_relay_and_handshake(
        relay_transport: FrameTransport,
        session_id: String,
        relay_token: String,
        peer_info: PeerInfo,
        expected_password: Option<&str>,
    ) -> Result<EncryptedSessionStream, TransportError> {
        Self::accept_relay_and_handshake_with_policy(
            relay_transport,
            session_id,
            relay_token,
            peer_info,
            expected_password,
            false,
            false,
        )
        .await
    }

    pub async fn accept_relay_and_handshake_with_policy(
        mut relay_transport: FrameTransport,
        session_id: String,
        relay_token: String,
        peer_info: PeerInfo,
        expected_password: Option<&str>,
        auto_auth_allowed: bool,
        vip_locked: bool,
    ) -> Result<EncryptedSessionStream, TransportError> {
        relay_transport
            .send_frame(Frame::json(
                Channel::Signaling,
                &SignalingMsg::RelayBind {
                    session_id,
                    relay_token,
                    role: PeerRole::Host,
                },
            )?)
            .await?;

        let bound = tokio::time::timeout(
            std::time::Duration::from_secs(10),
            relay_transport.recv_frame(),
        )
        .await
        .map_err(|_| TransportError::AuthFailed("relay bind timed out".into()))??;
        if !matches!(
            bound.parse_json::<SignalingMsg>()?,
            SignalingMsg::RelayBound { .. }
        ) {
            return Err(TransportError::Closed);
        }

        // Wait for Viewer's AuthRequest with ephemeral X25519 key
        let auth_frame = tokio::time::timeout(
            std::time::Duration::from_secs(10),
            relay_transport.recv_frame(),
        )
        .await
        .map_err(|_| TransportError::AuthFailed("auth request timed out".into()))??;
        let ControlMsg::AuthRequest {
            password,
            auto_auth,
            ephemeral_public_key,
            ..
        } = auth_frame.parse_json::<ControlMsg>()?
        else {
            return Err(TransportError::AuthFailed("expected AuthRequest".into()));
        };

        let effective_auto = auto_auth && auto_auth_allowed && !vip_locked;
        let auth_ok = if effective_auto {
            true
        } else if vip_locked {
            false
        } else {
            match expected_password {
                None => true,
                Some(exp) => password.as_deref().is_some_and(|p| {
                    p.len() == exp.len() && bool::from(p.as_bytes().ct_eq(exp.as_bytes()))
                }),
            }
        };
        if !auth_ok {
            let _ = relay_transport
                .send_frame(Frame::json(
                    Channel::Control,
                    &ControlMsg::AuthResult {
                        success: false,
                        error: Some("invalid password".into()),
                        peer_info: None,
                        ephemeral_public_key: None,
                    },
                )?)
                .await;
            return Err(TransportError::AuthFailed("invalid password".into()));
        }

        let host_kp = EphemeralKeyPair::generate();
        let host_pub = host_kp.public_bytes();
        let cipher = host_kp.derive_session_cipher(ephemeral_public_key, false)?;

        relay_transport
            .send_frame(Frame::json(
                Channel::Control,
                &ControlMsg::AuthResult {
                    success: true,
                    error: None,
                    peer_info: Some(peer_info),
                    ephemeral_public_key: Some(host_pub),
                },
            )?)
            .await?;

        Ok(EncryptedSessionStream::new(relay_transport, cipher))
    }
}

pub struct ViewerRelayClient;

#[derive(Debug, Clone, Default)]
pub struct ViewerIdentityMeta {
    pub viewer_name: Option<String>,
    pub viewer_hostname: Option<String>,
    pub viewer_device_code: Option<String>,
    pub session_mode: Option<String>,
}

impl ViewerIdentityMeta {
    pub fn local_default(
        device_code: Option<&str>,
        viewer_name: Option<&str>,
        mode: Option<&str>,
    ) -> Self {
        let non_empty = |v: Option<&str>| -> Option<String> {
            v.map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToOwned::to_owned)
        };
        let viewer_hostname = std::env::var("COMPUTERNAME")
            .ok()
            .or_else(|| std::env::var("HOSTNAME").ok())
            .and_then(|s| non_empty(Some(&s)));
        let resolved_name = non_empty(viewer_name).or_else(|| {
            std::env::var("USERNAME")
                .ok()
                .or_else(|| std::env::var("USER").ok())
                .and_then(|s| non_empty(Some(&s)))
        });
        Self {
            viewer_name: resolved_name,
            viewer_hostname,
            viewer_device_code: non_empty(device_code),
            session_mode: non_empty(mode),
        }
    }
}

impl ViewerRelayClient {
    #[allow(clippy::too_many_arguments)]
    pub async fn connect_ws(
        signal_ws_url: &str,
        relay_ws_url: &str,
        session_id: String,
        target_device_code: String,
        session_token: String,
        mode: SessionMode,
        password: Option<String>,
        auto_auth: bool,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        Self::connect_ws_with_codecs(
            signal_ws_url,
            relay_ws_url,
            session_id,
            target_device_code,
            session_token,
            mode,
            password,
            auto_auth,
            vec!["h264".to_string()],
            Vec::new(),
        )
        .await
    }

    #[allow(clippy::too_many_arguments)]
    pub async fn connect_ws_with_codecs(
        signal_ws_url: &str,
        relay_ws_url: &str,
        session_id: String,
        target_device_code: String,
        session_token: String,
        mode: SessionMode,
        password: Option<String>,
        auto_auth: bool,
        viewer_codecs: Vec<String>,
        viewer_hw_codecs: Vec<String>,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        Self::connect_ws_with_auth(
            signal_ws_url,
            relay_ws_url,
            session_id,
            target_device_code,
            session_token,
            mode,
            password,
            auto_auth,
            false,
            viewer_codecs,
            viewer_hw_codecs,
        )
        .await
    }

    #[allow(clippy::too_many_arguments)]
    pub async fn connect_ws_with_auth(
        signal_ws_url: &str,
        relay_ws_url: &str,
        session_id: String,
        target_device_code: String,
        session_token: String,
        mode: SessionMode,
        password: Option<String>,
        auto_auth: bool,
        tech_auto_auth: bool,
        viewer_codecs: Vec<String>,
        viewer_hw_codecs: Vec<String>,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        let mode_str = match mode {
            SessionMode::FileTransfer => "file_transfer",
            SessionMode::Desktop => "desktop",
        };
        Self::connect_ws_with_identity(
            signal_ws_url,
            relay_ws_url,
            session_id,
            target_device_code,
            session_token,
            mode,
            password,
            auto_auth,
            tech_auto_auth,
            viewer_codecs,
            viewer_hw_codecs,
            ViewerIdentityMeta::local_default(None, None, Some(mode_str)),
        )
        .await
    }

    #[allow(clippy::too_many_arguments)]
    pub async fn connect_ws_with_identity(
        signal_ws_url: &str,
        relay_ws_url: &str,
        session_id: String,
        target_device_code: String,
        session_token: String,
        mode: SessionMode,
        password: Option<String>,
        auto_auth: bool,
        tech_auto_auth: bool,
        viewer_codecs: Vec<String>,
        viewer_hw_codecs: Vec<String>,
        viewer_meta: ViewerIdentityMeta,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        let mut sig = FrameTransport::connect_ws(signal_ws_url).await?;
        sig.send_frame(Frame::json(
            Channel::Signaling,
            &SignalingMsg::SessionOpen {
                session_id: session_id.clone(),
                target_device_code,
                session_token,
                mode,
            },
        )?)
        .await?;

        let resp = sig.recv_frame().await?;
        let relay_token = match resp.parse_json::<SignalingMsg>()? {
            SignalingMsg::SessionReady { relay_token, .. } => relay_token,
            SignalingMsg::SessionReject { code, message, .. } => {
                return Err(TransportError::Rejected { code, message });
            }
            _ => return Err(TransportError::Closed),
        };

        let mut relay = FrameTransport::connect_ws(relay_ws_url).await?;
        relay
            .send_frame(Frame::json(
                Channel::Signaling,
                &SignalingMsg::RelayBind {
                    session_id,
                    relay_token,
                    role: PeerRole::Viewer,
                },
            )?)
            .await?;

        let bound = relay.recv_frame().await?;
        if !matches!(
            bound.parse_json::<SignalingMsg>()?,
            SignalingMsg::RelayBound { .. }
        ) {
            return Err(TransportError::Closed);
        }

        Self::viewer_auth_and_e2ee(
            relay,
            password,
            auto_auth,
            tech_auto_auth,
            viewer_codecs,
            viewer_hw_codecs,
            viewer_meta,
        )
        .await
    }

    /// Connects directly over TCP to a LAN host (`IP:port`) with zero central relay
    /// and establishes an X25519 + ChaCha20-Poly1305 E2EE session (`auto_auth` is always false).
    pub async fn connect_direct_tcp_with_codecs(
        addr: &str,
        password: Option<String>,
        viewer_codecs: Vec<String>,
        viewer_hw_codecs: Vec<String>,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        Self::connect_direct_tcp_with_timeouts(
            addr,
            password,
            viewer_codecs,
            viewer_hw_codecs,
            std::time::Duration::from_secs(5),
            std::time::Duration::from_secs(35),
        )
        .await
    }

    /// Connects directly over TCP to a LAN host (`IP:port`) with separate TCP dial and
    /// auth/click-accept timeouts so dead hosts fail fast while click-accept has 35s.
    pub async fn connect_direct_tcp_with_timeouts(
        addr: &str,
        password: Option<String>,
        viewer_codecs: Vec<String>,
        viewer_hw_codecs: Vec<String>,
        dial_timeout: std::time::Duration,
        auth_timeout: std::time::Duration,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        Self::connect_direct_tcp_with_auth(
            addr,
            password,
            false,
            viewer_codecs,
            viewer_hw_codecs,
            dial_timeout,
            auth_timeout,
        )
        .await
    }

    /// Connects directly over TCP to a LAN host (`IP:port`), optionally attaching a
    /// technician HMAC auth proof when Technician Mode is unlocked on the controller.
    pub async fn connect_direct_tcp_with_auth(
        addr: &str,
        password: Option<String>,
        tech_auto_auth: bool,
        viewer_codecs: Vec<String>,
        viewer_hw_codecs: Vec<String>,
        dial_timeout: std::time::Duration,
        auth_timeout: std::time::Duration,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        Self::connect_direct_tcp_with_identity(
            addr,
            password,
            tech_auto_auth,
            viewer_codecs,
            viewer_hw_codecs,
            dial_timeout,
            auth_timeout,
            ViewerIdentityMeta::local_default(None, None, Some("desktop")),
        )
        .await
    }

    /// Connects directly over TCP to a LAN host (`IP:port`) with explicit viewer identity metadata.
    #[allow(clippy::too_many_arguments)]
    pub async fn connect_direct_tcp_with_identity(
        addr: &str,
        password: Option<String>,
        tech_auto_auth: bool,
        viewer_codecs: Vec<String>,
        viewer_hw_codecs: Vec<String>,
        dial_timeout: std::time::Duration,
        auth_timeout: std::time::Duration,
        viewer_meta: ViewerIdentityMeta,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        let transport =
            match tokio::time::timeout(dial_timeout, FrameTransport::connect_tcp(addr)).await {
                Ok(res) => res?,
                Err(_) => {
                    return Err(TransportError::Io(std::io::Error::new(
                        std::io::ErrorKind::TimedOut,
                        format!("Không thể kết nối TCP tới {addr}"),
                    )));
                }
            };
        let has_pw = password.as_deref().is_some_and(|s| !s.is_empty());
        match tokio::time::timeout(
            auth_timeout,
            Self::viewer_auth_and_e2ee(
                transport,
                password,
                false,
                tech_auto_auth,
                viewer_codecs,
                viewer_hw_codecs,
                viewer_meta,
            ),
        )
        .await
        {
            Ok(res) => res,
            Err(_) => Err(TransportError::AuthFailed(if has_pw || tech_auto_auth {
                "Hết thời gian chờ xác thực kết nối".into()
            } else {
                "Hết thời gian chờ máy đích chấp nhận kết nối".into()
            })),
        }
    }

    async fn viewer_auth_and_e2ee(
        mut transport: FrameTransport,
        password: Option<String>,
        auto_auth: bool,
        tech_auto_auth: bool,
        viewer_codecs: Vec<String>,
        viewer_hw_codecs: Vec<String>,
        viewer_meta: ViewerIdentityMeta,
    ) -> Result<(PeerInfo, EncryptedSessionStream), TransportError> {
        let viewer_kp = EphemeralKeyPair::generate();
        let viewer_pub = viewer_kp.public_bytes();
        let tech_auth_proof = if tech_auto_auth {
            workspace_crypto::compute_technician_auth_proof(&viewer_pub)
        } else {
            None
        };
        transport
            .send_frame(Frame::json(
                Channel::Control,
                &ControlMsg::AuthRequest {
                    password,
                    auto_auth: auto_auth || tech_auto_auth,
                    ephemeral_public_key: viewer_pub,
                    viewer_codecs,
                    viewer_hw_codecs,
                    tech_auth_proof,
                    viewer_name: viewer_meta.viewer_name,
                    viewer_hostname: viewer_meta.viewer_hostname,
                    viewer_device_code: viewer_meta.viewer_device_code,
                    session_mode: viewer_meta.session_mode,
                },
            )?)
            .await?;

        let auth_resp = transport.recv_frame().await?;
        let ControlMsg::AuthResult {
            success,
            error,
            peer_info,
            ephemeral_public_key,
        } = auth_resp.parse_json::<ControlMsg>()?
        else {
            return Err(TransportError::AuthFailed("expected AuthResult".into()));
        };

        if !success {
            return Err(TransportError::AuthFailed(
                error.unwrap_or_else(|| "rejected".into()),
            ));
        }

        let host_pub = ephemeral_public_key
            .ok_or_else(|| TransportError::AuthFailed("missing host public key".into()))?;
        let peer =
            peer_info.ok_or_else(|| TransportError::AuthFailed("missing peer_info".into()))?;
        let cipher = viewer_kp.derive_session_cipher(host_pub, true)?;

        Ok((peer, EncryptedSessionStream::new(transport, cipher)))
    }
}
