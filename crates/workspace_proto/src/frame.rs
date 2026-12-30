use bytes::{Buf, BufMut, Bytes, BytesMut};
use serde::{Serialize, de::DeserializeOwned};
use thiserror::Error;
use tokio_util::codec::{Decoder, Encoder};

pub const FRAME_MAGIC: [u8; 2] = *b"BK";
pub const PROTOCOL_VERSION: u8 = 1;
pub const HEADER_LEN: usize = 10;
pub const MAX_PAYLOAD_LEN: usize = 16 * 1024 * 1024; // 16 MiB
pub const MAX_PRE_AUTH_PAYLOAD_LEN: usize = 64 * 1024; // 64 KiB

#[derive(Debug, Error)]
pub enum ProtoError {
    #[error("invalid frame magic")]
    InvalidMagic,
    #[error("unsupported protocol version: {0}")]
    UnsupportedVersion(u8),
    #[error("unknown channel id: {0}")]
    UnknownChannel(u8),
    #[error("payload exceeds maximum size ({0} bytes)")]
    PayloadTooLarge(usize),
    #[error("truncated binary payload")]
    Truncated,
    #[error("invalid codec id: {0}")]
    InvalidCodec(u8),
    #[error("json error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum Channel {
    Control = 1,
    Video = 2,
    Audio = 3,
    Input = 4,
    Clipboard = 5,
    FileTransfer = 6,
    Chat = 7,
    Whiteboard = 8,
    Ping = 9,
    Signaling = 10,
}

impl TryFrom<u8> for Channel {
    type Error = ProtoError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            1 => Ok(Self::Control),
            2 => Ok(Self::Video),
            3 => Ok(Self::Audio),
            4 => Ok(Self::Input),
            5 => Ok(Self::Clipboard),
            6 => Ok(Self::FileTransfer),
            7 => Ok(Self::Chat),
            8 => Ok(Self::Whiteboard),
            9 => Ok(Self::Ping),
            10 => Ok(Self::Signaling),
            other => Err(ProtoError::UnknownChannel(other)),
        }
    }
}

pub struct FrameFlags;
impl FrameFlags {
    pub const NONE: u8 = 0x00;
    pub const ENCRYPTED: u8 = 0x01;
    pub const COMPRESSED: u8 = 0x02;
    pub const KEYFRAME: u8 = 0x04;
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Frame {
    pub channel: Channel,
    pub flags: u8,
    pub payload: Bytes,
}

impl Frame {
    pub fn new(channel: Channel, flags: u8, payload: impl Into<Bytes>) -> Self {
        Self {
            channel,
            flags,
            payload: payload.into(),
        }
    }

    pub fn json<T: Serialize>(channel: Channel, value: &T) -> Result<Self, ProtoError> {
        let data = serde_json::to_vec(value)?;
        Ok(Self::new(channel, FrameFlags::NONE, data))
    }

    pub fn parse_json<T: DeserializeOwned>(&self) -> Result<T, ProtoError> {
        Ok(serde_json::from_slice(&self.payload)?)
    }

    pub fn encode(&self) -> Result<Bytes, ProtoError> {
        if self.payload.len() > MAX_PAYLOAD_LEN {
            return Err(ProtoError::PayloadTooLarge(self.payload.len()));
        }
        let mut buf = BytesMut::with_capacity(HEADER_LEN + self.payload.len());
        buf.put_slice(&FRAME_MAGIC);
        buf.put_u8(PROTOCOL_VERSION);
        buf.put_u8(self.channel as u8);
        buf.put_u8(self.flags);
        buf.put_u8(0);
        buf.put_u32(self.payload.len() as u32);
        buf.put_slice(&self.payload);
        Ok(buf.freeze())
    }

    pub fn decode(src: &mut BytesMut) -> Result<Option<Self>, ProtoError> {
        Self::decode_with_limit(src, MAX_PAYLOAD_LEN)
    }

    pub fn decode_with_limit(
        src: &mut BytesMut,
        max_payload_len: usize,
    ) -> Result<Option<Self>, ProtoError> {
        if src.len() < HEADER_LEN {
            return Ok(None);
        }
        if src[0..2] != FRAME_MAGIC {
            return Err(ProtoError::InvalidMagic);
        }
        let version = src[2];
        if version != PROTOCOL_VERSION {
            return Err(ProtoError::UnsupportedVersion(version));
        }
        let channel = Channel::try_from(src[3])?;
        let flags = src[4];
        let len = u32::from_be_bytes([src[6], src[7], src[8], src[9]]) as usize;
        let effective_max = max_payload_len.min(MAX_PAYLOAD_LEN);
        if len > effective_max {
            return Err(ProtoError::PayloadTooLarge(len));
        }
        let total = HEADER_LEN + len;
        if src.len() < total {
            src.reserve((total - src.len()).min(64 * 1024));
            return Ok(None);
        }
        src.advance(HEADER_LEN);
        let payload = src.split_to(len).freeze();
        Ok(Some(Self {
            channel,
            flags,
            payload,
        }))
    }
}

#[derive(Debug, Default, Clone, Copy)]
pub struct FrameCodec;

impl Decoder for FrameCodec {
    type Item = Frame;
    type Error = ProtoError;

    fn decode(&mut self, src: &mut BytesMut) -> Result<Option<Self::Item>, Self::Error> {
        Frame::decode(src)
    }
}

#[derive(Debug, Clone, Copy)]
pub struct LimitedFrameCodec {
    max_payload_len: usize,
}

impl LimitedFrameCodec {
    pub fn new(max_payload_len: usize) -> Self {
        Self {
            max_payload_len: max_payload_len.min(MAX_PAYLOAD_LEN),
        }
    }
}

impl Decoder for LimitedFrameCodec {
    type Item = Frame;
    type Error = ProtoError;

    fn decode(&mut self, src: &mut BytesMut) -> Result<Option<Self::Item>, Self::Error> {
        Frame::decode_with_limit(src, self.max_payload_len)
    }
}

impl Encoder<Frame> for FrameCodec {
    type Error = ProtoError;

    fn encode(&mut self, item: Frame, dst: &mut BytesMut) -> Result<(), Self::Error> {
        if item.payload.len() > MAX_PAYLOAD_LEN {
            return Err(ProtoError::PayloadTooLarge(item.payload.len()));
        }
        dst.reserve(HEADER_LEN + item.payload.len());
        dst.put_slice(&FRAME_MAGIC);
        dst.put_u8(PROTOCOL_VERSION);
        dst.put_u8(item.channel as u8);
        dst.put_u8(item.flags);
        dst.put_u8(0);
        dst.put_u32(item.payload.len() as u32);
        dst.put_slice(&item.payload);
        Ok(())
    }
}
