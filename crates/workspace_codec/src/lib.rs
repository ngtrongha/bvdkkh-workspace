//! Clean-room video codec layer:
//! - Hardware capability probe & auto-config negotiation (`capabilities`)
//! - Windows Media Foundation HW encoder (`H.264`, `H.265`, `VP9`, `AV1`) with
//!   automatic fallback to `OpenH264` (`H.264` CPU) for Windows 7 and non-HW devices.

pub mod capabilities;
pub mod color;
pub mod h264;
pub mod quality;
#[cfg(windows)]
pub mod win_mf;

pub use capabilities::*;
pub use color::*;
pub use h264::*;
pub use quality::*;

use thiserror::Error;
use workspace_proto::VideoCodec;

#[derive(Debug, Error)]
pub enum CodecError {
    #[error("invalid dimensions {0}x{1}")]
    InvalidDimensions(u32, u32),
    #[error("input buffer too small: got {got}, expected at least {expected}")]
    BufferTooSmall { got: usize, expected: usize },
    #[error("encoder error: {0}")]
    Encode(String),
    #[error("decoder error: {0}")]
    Decode(String),
}

#[derive(Debug, Clone)]
pub struct EncodedFrame {
    pub codec: VideoCodec,
    pub is_key: bool,
    pub width: u16,
    pub height: u16,
    pub data: Vec<u8>,
}

#[derive(Debug, Clone)]
pub struct DecodedFrame {
    pub width: u16,
    pub height: u16,
    pub bgra: Vec<u8>,
}

pub trait VideoEncoder: Send {
    fn encode_bgra(
        &mut self,
        bgra: &[u8],
        width: u32,
        height: u32,
    ) -> Result<EncodedFrame, CodecError>;
    fn force_keyframe(&mut self);
    fn set_bitrate_bps(&mut self, bps: u32);
}

pub trait VideoDecoder: Send {
    fn decode(&mut self, encoded: &[u8]) -> Result<Option<DecodedFrame>, CodecError>;
}

/// Adaptive encoder that uses a Windows Media Foundation hardware MFT when
/// requested and available, seamlessly falling back to `OpenH264Encoder`.
pub struct DynamicVideoEncoder {
    target_codec: VideoCodec,
    prefer_hw: bool,
    bitrate_bps: u32,
    fps: u32,
    active_codec: VideoCodec,
    hardware_accelerated: bool,
    force_key: bool,
    sw_h264: OpenH264Encoder,
    #[cfg(windows)]
    hw_mf: Option<win_mf::MfHardwareEncoder>,
    #[cfg(windows)]
    hw_dims: (u32, u32),
    #[cfg(windows)]
    hw_failed: bool,
}

impl DynamicVideoEncoder {
    pub fn new(target_codec: VideoCodec, prefer_hw: bool, bitrate_bps: u32, fps: u32) -> Self {
        Self {
            target_codec,
            prefer_hw,
            bitrate_bps: bitrate_bps.max(200_000),
            fps: fps.clamp(5, 120),
            active_codec: VideoCodec::H264,
            hardware_accelerated: false,
            force_key: true,
            sw_h264: OpenH264Encoder::new(bitrate_bps),
            #[cfg(windows)]
            hw_mf: None,
            #[cfg(windows)]
            hw_dims: (0, 0),
            #[cfg(windows)]
            hw_failed: false,
        }
    }

    pub fn active_codec(&self) -> VideoCodec {
        self.active_codec
    }

    pub fn is_hardware_accelerated(&self) -> bool {
        self.hardware_accelerated
    }

    pub fn set_target_fps(&mut self, fps: u32) {
        self.fps = fps.clamp(5, 120);
    }

    pub fn switch_codec(&mut self, target_codec: VideoCodec, prefer_hw: bool) {
        if self.target_codec == target_codec && self.prefer_hw == prefer_hw {
            return;
        }
        self.target_codec = target_codec;
        self.prefer_hw = prefer_hw;
        self.force_key = true;
        #[cfg(windows)]
        {
            self.hw_mf = None;
            self.hw_dims = (0, 0);
            self.hw_failed = false;
        }
        if !prefer_hw || !cfg!(windows) {
            self.active_codec = VideoCodec::H264;
            self.hardware_accelerated = false;
        }
    }
}

impl VideoEncoder for DynamicVideoEncoder {
    fn encode_bgra(
        &mut self,
        bgra: &[u8],
        width: u32,
        height: u32,
    ) -> Result<EncodedFrame, CodecError> {
        #[cfg(windows)]
        if self.prefer_hw && !self.hw_failed {
            let even = (width & !1, height & !1);
            if self.hw_mf.is_none() || self.hw_dims != even {
                match win_mf::MfHardwareEncoder::try_new(
                    self.target_codec,
                    width,
                    height,
                    self.bitrate_bps,
                    self.fps,
                ) {
                    Ok(enc) => {
                        self.active_codec = enc.codec();
                        self.hardware_accelerated = true;
                        self.hw_mf = Some(enc);
                        self.hw_dims = even;
                        self.force_key = true;
                    }
                    Err(err) => {
                        tracing::debug!(
                            codec = self.target_codec.as_wire_name(),
                            %err,
                            "HW MFT unavailable; falling back to OpenH264"
                        );
                        self.hw_failed = true;
                        self.active_codec = VideoCodec::H264;
                        self.hardware_accelerated = false;
                        self.sw_h264.force_keyframe();
                    }
                }
            }
            if let Some(ref mut hw) = self.hw_mf {
                if self.force_key {
                    hw.force_keyframe();
                    self.force_key = false;
                }
                match hw.encode_bgra(bgra, width, height) {
                    Ok(frame) => return Ok(frame),
                    Err(err) => {
                        tracing::warn!(%err, "HW MFT encode failed; falling back to OpenH264");
                        self.hw_mf = None;
                        self.hw_failed = true;
                        self.active_codec = VideoCodec::H264;
                        self.hardware_accelerated = false;
                        self.sw_h264.force_keyframe();
                    }
                }
            }
        }

        if self.force_key {
            self.sw_h264.force_keyframe();
            self.force_key = false;
        }
        self.active_codec = VideoCodec::H264;
        self.hardware_accelerated = false;
        self.sw_h264.encode_bgra(bgra, width, height)
    }

    fn force_keyframe(&mut self) {
        self.force_key = true;
        self.sw_h264.force_keyframe();
        #[cfg(windows)]
        if let Some(ref mut hw) = self.hw_mf {
            hw.force_keyframe();
        }
    }

    fn set_bitrate_bps(&mut self, bps: u32) {
        self.bitrate_bps = bps.max(200_000);
        self.sw_h264.set_bitrate_bps(self.bitrate_bps);
        #[cfg(windows)]
        if let Some(ref mut hw) = self.hw_mf {
            hw.set_bitrate_bps(self.bitrate_bps);
        }
    }
}

/// Returns `(supported_codecs, hw_codecs)` for this client's native decoder stack.
/// Always includes `"h264"` backed by `OpenH264Decoder`.
#[cfg_attr(not(windows), allow(unused_mut))]
pub fn probe_host_decoder_capabilities() -> (Vec<String>, Vec<String>) {
    let mut supported = vec!["h264".to_string()];
    let mut hw = Vec::new();
    #[cfg(windows)]
    {
        for codec in win_mf::probe_mf_hw_decoders() {
            let name = codec.as_wire_name().to_string();
            if !hw.contains(&name) {
                hw.push(name.clone());
            }
            if !supported.contains(&name) {
                supported.push(name);
            }
        }
    }
    (supported, hw)
}

/// Adaptive decoder using Windows Media Foundation hardware MFTs for
/// H.264 / H.265 / VP9 / AV1, automatically falling back to `OpenH264Decoder`.
pub struct DynamicVideoDecoder {
    sw_h264: Option<OpenH264Decoder>,
    #[cfg(windows)]
    hw_mf: Option<win_mf::MfHardwareDecoder>,
    #[cfg(windows)]
    hw_failed: std::collections::HashSet<VideoCodec>,
    active_codec: VideoCodec,
    hardware_accelerated: bool,
}

impl DynamicVideoDecoder {
    pub fn new() -> Result<Self, CodecError> {
        Ok(Self {
            sw_h264: Some(OpenH264Decoder::new()?),
            #[cfg(windows)]
            hw_mf: None,
            #[cfg(windows)]
            hw_failed: std::collections::HashSet::new(),
            active_codec: VideoCodec::H264,
            hardware_accelerated: false,
        })
    }

    pub fn active_codec(&self) -> VideoCodec {
        self.active_codec
    }

    pub fn is_hardware_accelerated(&self) -> bool {
        self.hardware_accelerated
    }

    pub fn decode_packet(
        &mut self,
        codec: VideoCodec,
        width: u32,
        height: u32,
        encoded: &[u8],
    ) -> Result<Option<DecodedFrame>, CodecError> {
        let mut bgra = Vec::new();
        self.decode_packet_into(codec, width, height, encoded, false, &mut bgra)
            .map(|opt| {
                opt.map(|(w, h)| DecodedFrame {
                    width: w,
                    height: h,
                    bgra,
                })
            })
    }

    pub fn decode_packet_into_rgba(
        &mut self,
        codec: VideoCodec,
        width: u32,
        height: u32,
        encoded: &[u8],
        dst_rgba: &mut Vec<u8>,
    ) -> Result<Option<(u16, u16)>, CodecError> {
        self.decode_packet_into(codec, width, height, encoded, true, dst_rgba)
    }

    #[cfg_attr(not(windows), allow(unused_variables))]
    fn decode_packet_into(
        &mut self,
        codec: VideoCodec,
        width: u32,
        height: u32,
        encoded: &[u8],
        swap_rb: bool,
        dst: &mut Vec<u8>,
    ) -> Result<Option<(u16, u16)>, CodecError> {
        #[cfg(windows)]
        if !self.hw_failed.contains(&codec) {
            let need_new = self
                .hw_mf
                .as_ref()
                .map(|d| {
                    d.codec() != codec
                        || (width > 0
                            && height > 0
                            && d.dims() != ((width & !1).max(16), (height & !1).max(16)))
                })
                .unwrap_or(true);
            if need_new {
                match win_mf::MfHardwareDecoder::try_new(codec, width, height) {
                    Ok(dec) => {
                        self.hw_mf = Some(dec);
                    }
                    Err(err) => {
                        tracing::debug!(
                            codec = codec.as_wire_name(),
                            %err,
                            "HW decoder MFT unavailable; using fallback"
                        );
                        self.hw_failed.insert(codec);
                        self.hw_mf = None;
                    }
                }
            }
            if let Some(ref mut hw) = self.hw_mf {
                match hw.decode_into(encoded, swap_rb, dst) {
                    Ok(dims) => {
                        self.active_codec = codec;
                        self.hardware_accelerated = true;
                        return Ok(dims);
                    }
                    Err(err) => {
                        tracing::warn!(
                            codec = codec.as_wire_name(),
                            %err,
                            "HW decoder MFT failed; falling back"
                        );
                        self.hw_failed.insert(codec);
                        self.hw_mf = None;
                    }
                }
            }
        }

        if codec == VideoCodec::H264
            && let Some(ref mut sw) = self.sw_h264
        {
            self.active_codec = VideoCodec::H264;
            self.hardware_accelerated = false;
            return sw.decode_into(encoded, swap_rb, dst);
        }
        Err(CodecError::Decode(format!(
            "no decoder available for {}",
            codec.as_wire_name()
        )))
    }
}
