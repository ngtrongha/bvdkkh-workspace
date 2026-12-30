use crate::frame::ProtoError;
use bytes::{BufMut, Bytes, BytesMut};

pub const VIDEO_HEADER_LEN: usize = 16;
pub const AUDIO_HEADER_LEN: usize = 14;
pub const PING_PAYLOAD_LEN: usize = 9;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum VideoCodec {
    H264 = 1,
    Vp8 = 2,
    Vp9 = 3,
    Av1 = 4,
    H265 = 5,
}

impl VideoCodec {
    pub fn as_wire_name(self) -> &'static str {
        match self {
            Self::H264 => "h264",
            Self::Vp8 => "vp8",
            Self::Vp9 => "vp9",
            Self::Av1 => "av1",
            Self::H265 => "h265",
        }
    }

    pub fn from_wire_name(name: &str) -> Option<Self> {
        match name.trim().to_ascii_lowercase().as_str() {
            "h264" | "avc" => Some(Self::H264),
            "vp8" => Some(Self::Vp8),
            "vp9" => Some(Self::Vp9),
            "av1" => Some(Self::Av1),
            "h265" | "hevc" => Some(Self::H265),
            _ => None,
        }
    }
}

impl TryFrom<u8> for VideoCodec {
    type Error = ProtoError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            1 => Ok(Self::H264),
            2 => Ok(Self::Vp8),
            3 => Ok(Self::Vp9),
            4 => Ok(Self::Av1),
            5 => Ok(Self::H265),
            other => Err(ProtoError::InvalidCodec(other)),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct VideoPacketHeader {
    pub codec: VideoCodec,
    pub display_index: u8,
    pub is_key: bool,
    pub width: u16,
    pub height: u16,
    pub timestamp_us: u64,
}

pub fn encode_video_payload(header: &VideoPacketHeader, data: &[u8]) -> Bytes {
    let mut buf = BytesMut::with_capacity(VIDEO_HEADER_LEN + data.len());
    buf.put_u8(header.codec as u8);
    buf.put_u8(header.display_index);
    buf.put_u8(u8::from(header.is_key));
    buf.put_u8(0);
    buf.put_u16(header.width);
    buf.put_u16(header.height);
    buf.put_u64(header.timestamp_us);
    buf.put_slice(data);
    buf.freeze()
}

pub fn decode_video_payload(payload: &[u8]) -> Result<(VideoPacketHeader, &[u8]), ProtoError> {
    if payload.len() < VIDEO_HEADER_LEN {
        return Err(ProtoError::Truncated);
    }
    let header = VideoPacketHeader {
        codec: VideoCodec::try_from(payload[0])?,
        display_index: payload[1],
        is_key: payload[2] != 0,
        width: u16::from_be_bytes([payload[4], payload[5]]),
        height: u16::from_be_bytes([payload[6], payload[7]]),
        timestamp_us: u64::from_be_bytes([
            payload[8],
            payload[9],
            payload[10],
            payload[11],
            payload[12],
            payload[13],
            payload[14],
            payload[15],
        ]),
    };
    Ok((header, &payload[VIDEO_HEADER_LEN..]))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum AudioCodec {
    Opus = 1,
    Pcm16 = 2,
}

impl TryFrom<u8> for AudioCodec {
    type Error = ProtoError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            1 => Ok(Self::Opus),
            2 => Ok(Self::Pcm16),
            other => Err(ProtoError::InvalidCodec(other)),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AudioPacketHeader {
    pub codec: AudioCodec,
    pub channels: u8,
    pub sample_rate: u32,
    pub timestamp_us: u64,
}

pub fn encode_audio_payload(header: &AudioPacketHeader, data: &[u8]) -> Bytes {
    let mut buf = BytesMut::with_capacity(AUDIO_HEADER_LEN + data.len());
    buf.put_u8(header.codec as u8);
    buf.put_u8(header.channels);
    buf.put_u32(header.sample_rate);
    buf.put_u64(header.timestamp_us);
    buf.put_slice(data);
    buf.freeze()
}

pub fn decode_audio_payload(payload: &[u8]) -> Result<(AudioPacketHeader, &[u8]), ProtoError> {
    if payload.len() < AUDIO_HEADER_LEN {
        return Err(ProtoError::Truncated);
    }
    let header = AudioPacketHeader {
        codec: AudioCodec::try_from(payload[0])?,
        channels: payload[1],
        sample_rate: u32::from_be_bytes([payload[2], payload[3], payload[4], payload[5]]),
        timestamp_us: u64::from_be_bytes([
            payload[6],
            payload[7],
            payload[8],
            payload[9],
            payload[10],
            payload[11],
            payload[12],
            payload[13],
        ]),
    };
    Ok((header, &payload[AUDIO_HEADER_LEN..]))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PingPayload {
    pub timestamp_ms: u64,
    pub is_pong: bool,
}

impl PingPayload {
    pub fn encode(&self) -> Bytes {
        let mut buf = BytesMut::with_capacity(PING_PAYLOAD_LEN);
        buf.put_u64(self.timestamp_ms);
        buf.put_u8(u8::from(self.is_pong));
        buf.freeze()
    }

    pub fn decode(payload: &[u8]) -> Result<Self, ProtoError> {
        if payload.len() < PING_PAYLOAD_LEN {
            return Err(ProtoError::Truncated);
        }
        Ok(Self {
            timestamp_ms: u64::from_be_bytes([
                payload[0], payload[1], payload[2], payload[3], payload[4], payload[5], payload[6],
                payload[7],
            ]),
            is_pong: payload[8] != 0,
        })
    }
}
