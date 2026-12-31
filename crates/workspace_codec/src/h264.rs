use crate::color::{bgra_to_i420, i420_to_bgra, i420_to_rgba};
use crate::{CodecError, DecodedFrame, EncodedFrame, VideoDecoder, VideoEncoder};
use openh264::decoder::Decoder;
use openh264::encoder::{BitRate, Encoder, EncoderConfig, FrameRate, FrameType};
use openh264::formats::{YUVSlices, YUVSource};
use workspace_proto::VideoCodec;

pub struct OpenH264Encoder {
    encoder: Option<Encoder>,
    width: usize,
    height: usize,
    bitrate_bps: u32,
    force_idr: bool,
    yuv_scratch: Vec<u8>,
}

impl OpenH264Encoder {
    pub fn new(bitrate_bps: u32) -> Self {
        Self {
            encoder: None,
            width: 0,
            height: 0,
            bitrate_bps: bitrate_bps.max(200_000),
            force_idr: true,
            yuv_scratch: Vec::new(),
        }
    }

    fn ensure_encoder(&mut self, w: usize, h: usize) -> Result<(), CodecError> {
        if self.encoder.is_some() && self.width == w && self.height == h {
            return Ok(());
        }
        let cfg = EncoderConfig::new()
            .bitrate(BitRate::from_bps(self.bitrate_bps))
            .max_frame_rate(FrameRate::from_hz(60.0));
        let api = openh264::OpenH264API::from_source();
        let enc = Encoder::with_api_config(api, cfg)
            .map_err(|e| CodecError::Encode(format!("init openh264 encoder: {e:?}")))?;
        self.encoder = Some(enc);
        self.width = w;
        self.height = h;
        self.force_idr = true;
        Ok(())
    }
}

impl VideoEncoder for OpenH264Encoder {
    fn encode_bgra(
        &mut self,
        bgra: &[u8],
        width: u32,
        height: u32,
    ) -> Result<EncodedFrame, CodecError> {
        let (w, h) = bgra_to_i420(bgra, width, height, &mut self.yuv_scratch)?;
        self.ensure_encoder(w, h)?;

        let enc = self.encoder.as_mut().expect("encoder initialized");
        if self.force_idr {
            enc.force_intra_frame();
            self.force_idr = false;
        }
        let y_len = w * h;
        let uv_len = (w / 2) * (h / 2);
        let y_plane = &self.yuv_scratch[..y_len];
        let u_plane = &self.yuv_scratch[y_len..y_len + uv_len];
        let v_plane = &self.yuv_scratch[y_len + uv_len..y_len + uv_len * 2];
        let yuv = YUVSlices::new((y_plane, u_plane, v_plane), (w, h), (w, w / 2, w / 2));
        let bitstream = enc
            .encode(&yuv)
            .map_err(|e| CodecError::Encode(format!("openh264 encode: {e:?}")))?;

        let is_key = matches!(bitstream.frame_type(), FrameType::IDR | FrameType::I);
        let data = bitstream.to_vec();

        Ok(EncodedFrame {
            codec: VideoCodec::H264,
            is_key,
            width: w as u16,
            height: h as u16,
            data,
        })
    }

    fn force_keyframe(&mut self) {
        self.force_idr = true;
    }

    fn set_bitrate_bps(&mut self, bps: u32) {
        let clamped = bps.max(200_000);
        if self.bitrate_bps.abs_diff(clamped) > self.bitrate_bps / 8 {
            self.bitrate_bps = clamped;
            self.encoder = None;
        }
    }
}

pub struct OpenH264Decoder {
    decoder: Decoder,
    bgra_scratch: Vec<u8>,
}

impl OpenH264Decoder {
    pub fn new() -> Result<Self, CodecError> {
        let decoder = Decoder::new()
            .map_err(|e| CodecError::Decode(format!("init openh264 decoder: {e:?}")))?;
        Ok(Self {
            decoder,
            bgra_scratch: Vec::new(),
        })
    }

    pub fn decode_into(
        &mut self,
        encoded: &[u8],
        swap_rb: bool,
        dst: &mut Vec<u8>,
    ) -> Result<Option<(u16, u16)>, CodecError> {
        let maybe_yuv = self
            .decoder
            .decode(encoded)
            .map_err(|e| CodecError::Decode(format!("openh264 decode: {e:?}")))?;
        let Some(yuv) = maybe_yuv else {
            return Ok(None);
        };
        let (w, h) = yuv.dimensions();
        let (y_stride, u_stride, v_stride) = yuv.strides();
        if swap_rb {
            i420_to_rgba(
                yuv.y(),
                yuv.u(),
                yuv.v(),
                y_stride,
                u_stride,
                v_stride,
                w,
                h,
                dst,
            );
        } else {
            i420_to_bgra(
                yuv.y(),
                yuv.u(),
                yuv.v(),
                y_stride,
                u_stride,
                v_stride,
                w,
                h,
                dst,
            );
        }
        Ok(Some((w as u16, h as u16)))
    }
}

impl VideoDecoder for OpenH264Decoder {
    fn decode(&mut self, encoded: &[u8]) -> Result<Option<DecodedFrame>, CodecError> {
        let mut scratch = std::mem::take(&mut self.bgra_scratch);
        let res = self.decode_into(encoded, false, &mut scratch);
        self.bgra_scratch = scratch;
        match res? {
            Some((w, h)) => Ok(Some(DecodedFrame {
                width: w,
                height: h,
                bgra: self.bgra_scratch.clone(),
            })),
            None => Ok(None),
        }
    }
}
