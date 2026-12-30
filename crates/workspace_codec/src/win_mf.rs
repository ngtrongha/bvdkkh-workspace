//! Windows Media Foundation hardware video encoder (`IMFTransform`) supporting
//! H.264, H.265 (HEVC), VP9, and AV1 on Windows 10/11 GPUs with zero external DLLs.
//!
//! Gracefully returns `Err` when Media Foundation or a synchronous hardware MFT
//! is unavailable (e.g. Windows 7, VMs, or async-only vendor MFTs) so
//! `DynamicVideoEncoder` automatically falls back to `OpenH264Encoder`.

use crate::color::{bgra_to_nv12, nv12_to_bgra, nv12_to_rgba};
use crate::{CodecError, DecodedFrame, EncodedFrame, VideoDecoder, VideoEncoder};
use std::ptr;
use windows::Win32::Media::MediaFoundation::{
    IMFActivate, IMFMediaEventGenerator, IMFMediaType, IMFSample, IMFTransform,
    METransformHaveOutput, METransformNeedInput, MF_E_TRANSFORM_NEED_MORE_INPUT,
    MF_E_TRANSFORM_STREAM_CHANGE, MF_LOW_LATENCY, MF_MT_AVG_BITRATE, MF_MT_DEFAULT_STRIDE,
    MF_MT_FRAME_RATE, MF_MT_FRAME_SIZE, MF_MT_INTERLACE_MODE, MF_MT_MAJOR_TYPE,
    MF_MT_MINIMUM_DISPLAY_APERTURE, MF_MT_PIXEL_ASPECT_RATIO, MF_MT_SUBTYPE, MF_TRANSFORM_ASYNC,
    MF_TRANSFORM_ASYNC_UNLOCK, MF_VERSION, MFCreateMediaType, MFCreateMemoryBuffer, MFCreateSample,
    MFMediaType_Video, MFSTARTUP_FULL, MFSampleExtension_CleanPoint, MFShutdown, MFStartup,
    MFT_CATEGORY_VIDEO_DECODER, MFT_CATEGORY_VIDEO_ENCODER, MFT_ENUM_FLAG_ASYNCMFT,
    MFT_ENUM_FLAG_HARDWARE, MFT_ENUM_FLAG_SORTANDFILTER, MFT_ENUM_FLAG_SYNCMFT,
    MFT_MESSAGE_COMMAND_FLUSH, MFT_MESSAGE_NOTIFY_BEGIN_STREAMING,
    MFT_MESSAGE_NOTIFY_START_OF_STREAM, MFT_OUTPUT_DATA_BUFFER, MFT_OUTPUT_STREAM_PROVIDES_SAMPLES,
    MFT_REGISTER_TYPE_INFO, MFTEnumEx, MFVideoArea, MFVideoFormat_AV1, MFVideoFormat_H264,
    MFVideoFormat_HEVC, MFVideoFormat_NV12, MFVideoFormat_VP90, MFVideoInterlace_Progressive,
};
use windows::Win32::System::Com::{COINIT_MULTITHREADED, CoInitializeEx, CoTaskMemFree};
use windows::core::{GUID, Interface};
use workspace_proto::VideoCodec;

fn codec_to_mf_guid(codec: VideoCodec) -> Option<GUID> {
    match codec {
        VideoCodec::H264 => Some(MFVideoFormat_H264),
        VideoCodec::H265 => Some(MFVideoFormat_HEVC),
        VideoCodec::Vp9 => Some(MFVideoFormat_VP90),
        VideoCodec::Av1 => Some(MFVideoFormat_AV1),
        VideoCodec::Vp8 => None,
    }
}

fn pack_u32_pair(hi: u32, lo: u32) -> u64 {
    ((hi as u64) << 32) | (lo as u64)
}

struct MfStartupGuard;

impl MfStartupGuard {
    fn init() -> Result<Self, CodecError> {
        unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
            MFStartup(MF_VERSION, MFSTARTUP_FULL)
                .map_err(|e| CodecError::Encode(format!("MFStartup: {e}")))?;
        }
        Ok(Self)
    }
}

impl Drop for MfStartupGuard {
    fn drop(&mut self) {
        unsafe {
            let _ = MFShutdown();
        }
    }
}

/// Probes synchronous hardware video encoders registered in Windows Media Foundation.
pub fn probe_mf_hw_codecs() -> Vec<VideoCodec> {
    let mut found = Vec::new();
    let Ok(_mf_guard) = MfStartupGuard::init() else {
        return found;
    };
    let candidates = [
        VideoCodec::H264,
        VideoCodec::H265,
        VideoCodec::Vp9,
        VideoCodec::Av1,
    ];
    unsafe {
        for codec in candidates {
            if let Some(sub) = codec_to_mf_guid(codec) {
                let output_info = MFT_REGISTER_TYPE_INFO {
                    guidMajorType: MFMediaType_Video,
                    guidSubtype: sub,
                };
                let mut activates: *mut Option<IMFActivate> = ptr::null_mut();
                let mut count: u32 = 0;
                let res = MFTEnumEx(
                    MFT_CATEGORY_VIDEO_ENCODER,
                    MFT_ENUM_FLAG_HARDWARE
                        | MFT_ENUM_FLAG_SYNCMFT
                        | MFT_ENUM_FLAG_ASYNCMFT
                        | MFT_ENUM_FLAG_SORTANDFILTER,
                    None,
                    Some(&output_info),
                    &mut activates,
                    &mut count,
                );
                if res.is_ok() && count > 0 {
                    found.push(codec);
                }
                if !activates.is_null() {
                    let slice = std::slice::from_raw_parts_mut(activates, count as usize);
                    for item in slice {
                        drop(item.take());
                    }
                    CoTaskMemFree(Some(activates as *const _));
                }
            }
        }
    }
    found
}

pub struct MfHardwareEncoder {
    codec: VideoCodec,
    transform: IMFTransform,
    event_gen: Option<IMFMediaEventGenerator>,
    pending_input_slots: u32,
    width: u32,
    height: u32,
    fps: u32,
    bitrate_bps: u32,
    sample_index: i64,
    nv12_scratch: Vec<u8>,
    force_key: bool,
    // Declared last so `transform` and `event_gen` drop before `MFShutdown()`.
    _mf_guard: MfStartupGuard,
}

// SAFETY: Access to `IMFTransform` is confined to the single blocking capture thread (`Send`).
unsafe impl Send for MfHardwareEncoder {}

impl MfHardwareEncoder {
    pub fn try_new(
        codec: VideoCodec,
        width: u32,
        height: u32,
        bitrate_bps: u32,
        fps: u32,
    ) -> Result<Self, CodecError> {
        let Some(sub) = codec_to_mf_guid(codec) else {
            return Err(CodecError::Encode(format!(
                "MF does not support codec {}",
                codec.as_wire_name()
            )));
        };
        let w = width & !1;
        let h = height & !1;
        if w < 2 || h < 2 {
            return Err(CodecError::InvalidDimensions(width, height));
        }

        let mf_guard = MfStartupGuard::init()?;
        unsafe {
            let output_info = MFT_REGISTER_TYPE_INFO {
                guidMajorType: MFMediaType_Video,
                guidSubtype: sub,
            };
            let mut activates: *mut Option<IMFActivate> = ptr::null_mut();
            let mut count: u32 = 0;
            MFTEnumEx(
                MFT_CATEGORY_VIDEO_ENCODER,
                MFT_ENUM_FLAG_HARDWARE
                    | MFT_ENUM_FLAG_SYNCMFT
                    | MFT_ENUM_FLAG_ASYNCMFT
                    | MFT_ENUM_FLAG_SORTANDFILTER,
                None,
                Some(&output_info),
                &mut activates,
                &mut count,
            )
            .map_err(|e| CodecError::Encode(format!("MFTEnumEx: {e}")))?;

            if count == 0 || activates.is_null() {
                if !activates.is_null() {
                    CoTaskMemFree(Some(activates as *const _));
                }
                return Err(CodecError::Encode(format!(
                    "no sync HW MFT for {}",
                    codec.as_wire_name()
                )));
            }

            let slice = std::slice::from_raw_parts_mut(activates, count as usize);
            let activate = slice[0].take();
            for item in slice {
                drop(item.take());
            }
            CoTaskMemFree(Some(activates as *const _));

            let Some(act) = activate else {
                return Err(CodecError::Encode("empty IMFActivate slot".into()));
            };

            let transform: IMFTransform = act
                .ActivateObject()
                .map_err(|e| CodecError::Encode(format!("ActivateObject: {e}")))?;

            // Hardware MFTs (Intel QuickSync, NVENC, AMD AMF) are commonly async
            // and return 0xC00D6D77 (MF_E_TRANSFORM_ASYNC_LOCKED) until unlocked.
            let mut event_gen: Option<IMFMediaEventGenerator> = None;
            if let Ok(attrs) = transform.GetAttributes() {
                let _ = attrs.SetUINT32(&MF_LOW_LATENCY, 1);
                if attrs.GetUINT32(&MF_TRANSFORM_ASYNC).unwrap_or(0) != 0 {
                    attrs
                        .SetUINT32(&MF_TRANSFORM_ASYNC_UNLOCK, 1)
                        .map_err(|e| {
                            CodecError::Encode(format!("MF_TRANSFORM_ASYNC_UNLOCK: {e}"))
                        })?;
                    event_gen =
                        Some(transform.cast::<IMFMediaEventGenerator>().map_err(|e| {
                            CodecError::Encode(format!("IMFMediaEventGenerator: {e}"))
                        })?);
                }
            }

            let out_type = MFCreateMediaType()
                .map_err(|e| CodecError::Encode(format!("MFCreateMediaType out: {e}")))?;
            out_type
                .SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            out_type
                .SetGUID(&MF_MT_SUBTYPE, &sub)
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            out_type
                .SetUINT32(&MF_MT_AVG_BITRATE, bitrate_bps.max(250_000))
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            out_type
                .SetUINT64(&MF_MT_FRAME_SIZE, pack_u32_pair(w, h))
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            out_type
                .SetUINT64(&MF_MT_FRAME_RATE, pack_u32_pair(fps.max(5), 1))
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            out_type
                .SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            out_type
                .SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, pack_u32_pair(1, 1))
                .map_err(|e| CodecError::Encode(e.to_string()))?;

            transform
                .SetOutputType(0, &out_type, 0)
                .map_err(|e| CodecError::Encode(format!("SetOutputType: {e}")))?;

            let in_type = MFCreateMediaType()
                .map_err(|e| CodecError::Encode(format!("MFCreateMediaType in: {e}")))?;
            in_type
                .SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            in_type
                .SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_NV12)
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            in_type
                .SetUINT64(&MF_MT_FRAME_SIZE, pack_u32_pair(w, h))
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            in_type
                .SetUINT64(&MF_MT_FRAME_RATE, pack_u32_pair(fps.max(5), 1))
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            in_type
                .SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)
                .map_err(|e| CodecError::Encode(e.to_string()))?;
            in_type
                .SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, pack_u32_pair(1, 1))
                .map_err(|e| CodecError::Encode(e.to_string()))?;

            transform
                .SetInputType(0, &in_type, 0)
                .map_err(|e| CodecError::Encode(format!("SetInputType: {e}")))?;

            let _ = transform.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
            let _ = transform.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);

            Ok(Self {
                codec,
                transform,
                event_gen,
                pending_input_slots: 0,
                width: w,
                height: h,
                fps: fps.max(5),
                bitrate_bps: bitrate_bps.max(250_000),
                sample_index: 0,
                nv12_scratch: Vec::new(),
                force_key: true,
                _mf_guard: mf_guard,
            })
        }
    }

    pub fn codec(&self) -> VideoCodec {
        self.codec
    }

    fn build_input_sample(&self, nv12: &[u8]) -> Result<IMFSample, CodecError> {
        unsafe {
            let buffer = MFCreateMemoryBuffer(nv12.len() as u32)
                .map_err(|e| CodecError::Encode(format!("MFCreateMemoryBuffer: {e}")))?;
            let mut dst: *mut u8 = ptr::null_mut();
            buffer
                .Lock(&mut dst, None, None)
                .map_err(|e| CodecError::Encode(format!("buffer Lock: {e}")))?;
            ptr::copy_nonoverlapping(nv12.as_ptr(), dst, nv12.len());
            let _ = buffer.Unlock();
            buffer
                .SetCurrentLength(nv12.len() as u32)
                .map_err(|e| CodecError::Encode(format!("SetCurrentLength: {e}")))?;

            let sample =
                MFCreateSample().map_err(|e| CodecError::Encode(format!("MFCreateSample: {e}")))?;
            sample
                .AddBuffer(&buffer)
                .map_err(|e| CodecError::Encode(format!("AddBuffer: {e}")))?;

            let duration_100ns = 10_000_000i64 / self.fps as i64;
            let _ = sample.SetSampleTime(self.sample_index * duration_100ns);
            let _ = sample.SetSampleDuration(duration_100ns);
            Ok(sample)
        }
    }
}

impl Drop for MfHardwareEncoder {
    fn drop(&mut self) {
        unsafe {
            let _ = self.transform.ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
        }
    }
}

impl VideoEncoder for MfHardwareEncoder {
    fn encode_bgra(
        &mut self,
        bgra: &[u8],
        width: u32,
        height: u32,
    ) -> Result<EncodedFrame, CodecError> {
        let (w, h) = bgra_to_nv12(bgra, width, height, &mut self.nv12_scratch)?;
        if w as u32 != self.width || h as u32 != self.height {
            return Err(CodecError::Encode(
                "resolution changed; recreate MFT".into(),
            ));
        }

        let sample = self.build_input_sample(&self.nv12_scratch)?;
        self.sample_index += 1;

        unsafe {
            let mut input_sent = false;
            let mut have_output = false;
            if let Some(ref ev) = self.event_gen {
                // Async MFT protocol: preserve unconsumed METransformNeedInput tokens
                // across calls so we never deadlock inside GetEvent().
                if self.pending_input_slots > 0 {
                    self.transform
                        .ProcessInput(0, &sample, 0)
                        .map_err(|e| CodecError::Encode(format!("ProcessInput: {e}")))?;
                    self.pending_input_slots -= 1;
                    input_sent = true;
                }
                for _ in 0..16 {
                    let event = ev
                        .GetEvent(windows::Win32::Media::MediaFoundation::MEDIA_EVENT_GENERATOR_GET_EVENT_FLAGS(0))
                        .map_err(|e| CodecError::Encode(format!("GetEvent: {e}")))?;
                    let ev_type = event
                        .GetType()
                        .map_err(|e| CodecError::Encode(format!("event GetType: {e}")))?;
                    if ev_type == METransformNeedInput.0 as u32 {
                        if !input_sent {
                            self.transform
                                .ProcessInput(0, &sample, 0)
                                .map_err(|e| CodecError::Encode(format!("ProcessInput: {e}")))?;
                            input_sent = true;
                        } else {
                            self.pending_input_slots += 1;
                            return Ok(EncodedFrame {
                                codec: self.codec,
                                is_key: false,
                                width: self.width as u16,
                                height: self.height as u16,
                                data: Vec::new(),
                            });
                        }
                    } else if ev_type == METransformHaveOutput.0 as u32 {
                        have_output = true;
                        break;
                    }
                }
                if !have_output {
                    return Ok(EncodedFrame {
                        codec: self.codec,
                        is_key: false,
                        width: self.width as u16,
                        height: self.height as u16,
                        data: Vec::new(),
                    });
                }
            } else {
                self.transform
                    .ProcessInput(0, &sample, 0)
                    .map_err(|e| CodecError::Encode(format!("ProcessInput: {e}")))?;
            }

            let out_info = self
                .transform
                .GetOutputStreamInfo(0)
                .map_err(|e| CodecError::Encode(format!("GetOutputStreamInfo: {e}")))?;

            let provides_samples =
                (out_info.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES.0 as u32) != 0;
            let initial_out_sample = if provides_samples {
                None
            } else {
                let out_sample = MFCreateSample()
                    .map_err(|e| CodecError::Encode(format!("MFCreateSample out: {e}")))?;
                let out_size = out_info.cbSize.max((self.width * self.height).max(262_144));
                let out_buf = MFCreateMemoryBuffer(out_size)
                    .map_err(|e| CodecError::Encode(format!("MFCreateMemoryBuffer out: {e}")))?;
                out_sample
                    .AddBuffer(&out_buf)
                    .map_err(|e| CodecError::Encode(format!("AddBuffer out: {e}")))?;
                Some(out_sample)
            };

            let mut out_data = [MFT_OUTPUT_DATA_BUFFER {
                dwStreamID: 0,
                pSample: std::mem::ManuallyDrop::new(initial_out_sample),
                dwStatus: 0,
                pEvents: std::mem::ManuallyDrop::new(None),
            }];
            let mut status = 0u32;
            let res = self.transform.ProcessOutput(0, &mut out_data, &mut status);

            let taken_sample = std::mem::ManuallyDrop::take(&mut out_data[0].pSample);
            let _ = std::mem::ManuallyDrop::take(&mut out_data[0].pEvents);

            if let Err(err) = res {
                if err.code() == MF_E_TRANSFORM_NEED_MORE_INPUT {
                    return Ok(EncodedFrame {
                        codec: self.codec,
                        is_key: false,
                        width: self.width as u16,
                        height: self.height as u16,
                        data: Vec::new(),
                    });
                }
                if err.code() == MF_E_TRANSFORM_STREAM_CHANGE {
                    if let Ok(new_type) = self.transform.GetOutputAvailableType(0, 0) {
                        let _ = self.transform.SetOutputType(0, &new_type, 0);
                    }
                    return Ok(EncodedFrame {
                        codec: self.codec,
                        is_key: false,
                        width: self.width as u16,
                        height: self.height as u16,
                        data: Vec::new(),
                    });
                }
                return Err(CodecError::Encode(format!("ProcessOutput: {err}")));
            }

            let Some(s) = taken_sample else {
                return Err(CodecError::Encode("missing output sample".into()));
            };
            let buf = s
                .ConvertToContiguousBuffer()
                .map_err(|e| CodecError::Encode(format!("ConvertToContiguousBuffer: {e}")))?;
            let mut ptr: *mut u8 = ptr::null_mut();
            let mut len: u32 = 0;
            buf.Lock(&mut ptr, None, Some(&mut len))
                .map_err(|e| CodecError::Encode(format!("out Lock: {e}")))?;
            let data = std::slice::from_raw_parts(ptr, len as usize).to_vec();
            let _ = buf.Unlock();

            let mf_clean_point = s.GetUINT32(&MFSampleExtension_CleanPoint).unwrap_or(0) != 0;
            let is_key = self.force_key
                || self.sample_index == 1
                || mf_clean_point
                || is_annexb_keyframe(self.codec, &data);
            self.force_key = false;

            Ok(EncodedFrame {
                codec: self.codec,
                is_key,
                width: self.width as u16,
                height: self.height as u16,
                data,
            })
        }
    }

    fn force_keyframe(&mut self) {
        self.force_key = true;
    }

    fn set_bitrate_bps(&mut self, bps: u32) {
        self.bitrate_bps = bps.max(250_000);
    }
}

fn is_annexb_keyframe(codec: VideoCodec, data: &[u8]) -> bool {
    let mut i = 0usize;
    while i + 4 < data.len() {
        let start = if data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1 {
            i + 3
        } else if i + 5 < data.len()
            && data[i] == 0
            && data[i + 1] == 0
            && data[i + 2] == 0
            && data[i + 3] == 1
        {
            i + 4
        } else {
            i += 1;
            continue;
        };
        if start < data.len() {
            match codec {
                VideoCodec::H264 => {
                    let nal = data[start] & 0x1F;
                    if nal == 5 || nal == 7 {
                        return true;
                    }
                }
                VideoCodec::H265 => {
                    let nal = (data[start] >> 1) & 0x3F;
                    if matches!(nal, 19..=21 | 32 | 33) {
                        return true;
                    }
                }
                _ => return true,
            }
        }
        i = start + 1;
    }
    false
}

/// Probes hardware video decoders registered in Windows Media Foundation.
pub fn probe_mf_hw_decoders() -> Vec<VideoCodec> {
    let mut found = Vec::new();
    let Ok(_mf_guard) = MfStartupGuard::init() else {
        return found;
    };
    let candidates = [
        VideoCodec::H264,
        VideoCodec::H265,
        VideoCodec::Vp9,
        VideoCodec::Av1,
    ];
    unsafe {
        for codec in candidates {
            if let Some(sub) = codec_to_mf_guid(codec) {
                let input_info = MFT_REGISTER_TYPE_INFO {
                    guidMajorType: MFMediaType_Video,
                    guidSubtype: sub,
                };
                let mut activates: *mut Option<IMFActivate> = ptr::null_mut();
                let mut count: u32 = 0;
                let res = MFTEnumEx(
                    MFT_CATEGORY_VIDEO_DECODER,
                    MFT_ENUM_FLAG_HARDWARE
                        | MFT_ENUM_FLAG_SYNCMFT
                        | MFT_ENUM_FLAG_ASYNCMFT
                        | MFT_ENUM_FLAG_SORTANDFILTER,
                    Some(&input_info),
                    None,
                    &mut activates,
                    &mut count,
                );
                if res.is_ok() && count > 0 {
                    found.push(codec);
                }
                if !activates.is_null() {
                    let slice = std::slice::from_raw_parts_mut(activates, count as usize);
                    for item in slice {
                        drop(item.take());
                    }
                    CoTaskMemFree(Some(activates as *const _));
                }
            }
        }
    }
    found
}

fn unpack_u32_pair(packed: u64) -> (u32, u32) {
    ((packed >> 32) as u32, (packed & 0xFFFF_FFFF) as u32)
}

unsafe fn read_nv12_layout(media_type: &IMFMediaType) -> (usize, usize, usize, usize, usize) {
    unsafe {
        let (coded_w, coded_h) = media_type
            .GetUINT64(&MF_MT_FRAME_SIZE)
            .map(unpack_u32_pair)
            .unwrap_or((1280, 720));
        let mut vis_w = coded_w;
        let mut vis_h = coded_h;
        let mut blob = [0u8; std::mem::size_of::<MFVideoArea>()];
        if media_type
            .GetBlob(&MF_MT_MINIMUM_DISPLAY_APERTURE, &mut blob, None)
            .is_ok()
        {
            let area: MFVideoArea = ptr::read_unaligned(blob.as_ptr() as *const MFVideoArea);
            if area.Area.cx > 0 && area.Area.cy > 0 {
                vis_w = (area.Area.cx as u32).min(coded_w);
                vis_h = (area.Area.cy as u32).min(coded_h);
            }
        }
        let stride = media_type
            .GetUINT32(&MF_MT_DEFAULT_STRIDE)
            .map(|v| (v as i32).unsigned_abs() as usize)
            .unwrap_or(coded_w as usize)
            .max(coded_w as usize);
        (
            coded_w as usize,
            coded_h as usize,
            vis_w as usize,
            vis_h as usize,
            stride,
        )
    }
}

unsafe fn select_nv12_output(
    transform: &IMFTransform,
) -> Result<(usize, usize, usize, usize, usize), CodecError> {
    unsafe {
        let mut idx = 0u32;
        while let Ok(candidate) = transform.GetOutputAvailableType(0, idx) {
            idx += 1;
            if candidate
                .GetGUID(&MF_MT_SUBTYPE)
                .map(|g| g == MFVideoFormat_NV12)
                .unwrap_or(false)
            {
                transform
                    .SetOutputType(0, &candidate, 0)
                    .map_err(|e| CodecError::Decode(format!("SetOutputType NV12: {e}")))?;
                return Ok(read_nv12_layout(&candidate));
            }
            if idx > 32 {
                break;
            }
        }
        let fallback = MFCreateMediaType()
            .map_err(|e| CodecError::Decode(format!("MFCreateMediaType NV12: {e}")))?;
        let _ = fallback.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video);
        let _ = fallback.SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_NV12);
        transform
            .SetOutputType(0, &fallback, 0)
            .map_err(|e| CodecError::Decode(format!("SetOutputType fallback NV12: {e}")))?;
        Ok(read_nv12_layout(&fallback))
    }
}

/// Hardware-accelerated Windows Media Foundation video decoder (`IMFTransform`)
/// supporting H.264, H.265 (HEVC), VP9, and AV1 on Windows 10/11 GPUs.
pub struct MfHardwareDecoder {
    codec: VideoCodec,
    transform: IMFTransform,
    event_gen: Option<IMFMediaEventGenerator>,
    pending_input_slots: u32,
    init_w: u32,
    init_h: u32,
    coded_h: usize,
    vis_w: usize,
    vis_h: usize,
    stride: usize,
    sample_index: i64,
    _mf_guard: MfStartupGuard,
}

// SAFETY: Access to `IMFTransform` is confined to a single decoder owner thread (`Send`).
unsafe impl Send for MfHardwareDecoder {}

impl MfHardwareDecoder {
    pub fn try_new(codec: VideoCodec, width: u32, height: u32) -> Result<Self, CodecError> {
        let Some(sub) = codec_to_mf_guid(codec) else {
            return Err(CodecError::Decode(format!(
                "MF decoder does not support codec {}",
                codec.as_wire_name()
            )));
        };
        let init_w = (width & !1).max(16);
        let init_h = (height & !1).max(16);
        let mf_guard = MfStartupGuard::init()?;
        unsafe {
            let input_info = MFT_REGISTER_TYPE_INFO {
                guidMajorType: MFMediaType_Video,
                guidSubtype: sub,
            };
            let mut activates: *mut Option<IMFActivate> = ptr::null_mut();
            let mut count: u32 = 0;
            MFTEnumEx(
                MFT_CATEGORY_VIDEO_DECODER,
                MFT_ENUM_FLAG_HARDWARE
                    | MFT_ENUM_FLAG_SYNCMFT
                    | MFT_ENUM_FLAG_ASYNCMFT
                    | MFT_ENUM_FLAG_SORTANDFILTER,
                Some(&input_info),
                None,
                &mut activates,
                &mut count,
            )
            .map_err(|e| CodecError::Decode(format!("MFTEnumEx decoder: {e}")))?;

            if count == 0 || activates.is_null() {
                if !activates.is_null() {
                    CoTaskMemFree(Some(activates as *const _));
                }
                return Err(CodecError::Decode(format!(
                    "no HW decoder MFT for {}",
                    codec.as_wire_name()
                )));
            }

            let slice = std::slice::from_raw_parts_mut(activates, count as usize);
            let activate = slice[0].take();
            for item in slice {
                drop(item.take());
            }
            CoTaskMemFree(Some(activates as *const _));

            let Some(act) = activate else {
                return Err(CodecError::Decode("empty decoder IMFActivate slot".into()));
            };

            let transform: IMFTransform = act
                .ActivateObject()
                .map_err(|e| CodecError::Decode(format!("ActivateObject decoder: {e}")))?;

            let mut event_gen: Option<IMFMediaEventGenerator> = None;
            if let Ok(attrs) = transform.GetAttributes() {
                let _ = attrs.SetUINT32(&MF_LOW_LATENCY, 1);
                if attrs.GetUINT32(&MF_TRANSFORM_ASYNC).unwrap_or(0) != 0 {
                    attrs
                        .SetUINT32(&MF_TRANSFORM_ASYNC_UNLOCK, 1)
                        .map_err(|e| {
                            CodecError::Decode(format!("MF_TRANSFORM_ASYNC_UNLOCK: {e}"))
                        })?;
                    event_gen =
                        Some(transform.cast::<IMFMediaEventGenerator>().map_err(|e| {
                            CodecError::Decode(format!("IMFMediaEventGenerator: {e}"))
                        })?);
                }
            }

            let in_type = MFCreateMediaType()
                .map_err(|e| CodecError::Decode(format!("MFCreateMediaType in: {e}")))?;
            in_type
                .SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)
                .map_err(|e| CodecError::Decode(e.to_string()))?;
            in_type
                .SetGUID(&MF_MT_SUBTYPE, &sub)
                .map_err(|e| CodecError::Decode(e.to_string()))?;
            let _ = in_type.SetUINT64(&MF_MT_FRAME_SIZE, pack_u32_pair(init_w, init_h));
            let _ = in_type.SetUINT64(&MF_MT_FRAME_RATE, pack_u32_pair(30, 1));
            let _ = in_type.SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, pack_u32_pair(1, 1));
            in_type
                .SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)
                .map_err(|e| CodecError::Decode(e.to_string()))?;
            transform
                .SetInputType(0, &in_type, 0)
                .map_err(|e| CodecError::Decode(format!("SetInputType decoder: {e}")))?;

            let (_cw, ch, vw, vh, stride) = select_nv12_output(&transform).unwrap_or((
                init_w as usize,
                init_h as usize,
                init_w as usize,
                init_h as usize,
                init_w as usize,
            ));

            let _ = transform.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
            let _ = transform.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);

            Ok(Self {
                codec,
                transform,
                event_gen,
                pending_input_slots: 0,
                init_w,
                init_h,
                coded_h: ch,
                vis_w: vw,
                vis_h: vh,
                stride,
                sample_index: 0,
                _mf_guard: mf_guard,
            })
        }
    }

    pub fn dims(&self) -> (u32, u32) {
        (self.init_w, self.init_h)
    }

    pub fn codec(&self) -> VideoCodec {
        self.codec
    }

    fn build_input_sample(&self, encoded: &[u8]) -> Result<IMFSample, CodecError> {
        unsafe {
            let buffer = MFCreateMemoryBuffer(encoded.len() as u32)
                .map_err(|e| CodecError::Decode(format!("MFCreateMemoryBuffer: {e}")))?;
            let mut dst: *mut u8 = ptr::null_mut();
            buffer
                .Lock(&mut dst, None, None)
                .map_err(|e| CodecError::Decode(format!("buffer Lock: {e}")))?;
            ptr::copy_nonoverlapping(encoded.as_ptr(), dst, encoded.len());
            let _ = buffer.Unlock();
            buffer
                .SetCurrentLength(encoded.len() as u32)
                .map_err(|e| CodecError::Decode(format!("SetCurrentLength: {e}")))?;

            let sample =
                MFCreateSample().map_err(|e| CodecError::Decode(format!("MFCreateSample: {e}")))?;
            sample
                .AddBuffer(&buffer)
                .map_err(|e| CodecError::Decode(format!("AddBuffer: {e}")))?;
            let duration_100ns = 10_000_000i64 / 30;
            let _ = sample.SetSampleTime(self.sample_index * duration_100ns);
            let _ = sample.SetSampleDuration(duration_100ns);
            Ok(sample)
        }
    }
}

impl Drop for MfHardwareDecoder {
    fn drop(&mut self) {
        unsafe {
            let _ = self.transform.ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
        }
    }
}

impl MfHardwareDecoder {
    pub fn decode_into(
        &mut self,
        encoded: &[u8],
        swap_rb: bool,
        dst: &mut Vec<u8>,
    ) -> Result<Option<(u16, u16)>, CodecError> {
        if encoded.is_empty() {
            return Ok(None);
        }
        let sample = self.build_input_sample(encoded)?;
        self.sample_index += 1;

        unsafe {
            let mut input_sent = false;
            let mut have_output = false;
            if let Some(ref ev) = self.event_gen {
                if self.pending_input_slots > 0 {
                    self.transform
                        .ProcessInput(0, &sample, 0)
                        .map_err(|e| CodecError::Decode(format!("ProcessInput: {e}")))?;
                    self.pending_input_slots -= 1;
                    input_sent = true;
                }
                for _ in 0..16 {
                    let event = ev
                        .GetEvent(
                            windows::Win32::Media::MediaFoundation::MEDIA_EVENT_GENERATOR_GET_EVENT_FLAGS(0),
                        )
                        .map_err(|e| CodecError::Decode(format!("GetEvent: {e}")))?;
                    let ev_type = event
                        .GetType()
                        .map_err(|e| CodecError::Decode(format!("event GetType: {e}")))?;
                    if ev_type == METransformNeedInput.0 as u32 {
                        if !input_sent {
                            self.transform
                                .ProcessInput(0, &sample, 0)
                                .map_err(|e| CodecError::Decode(format!("ProcessInput: {e}")))?;
                            input_sent = true;
                        } else {
                            self.pending_input_slots += 1;
                            return Ok(None);
                        }
                    } else if ev_type == METransformHaveOutput.0 as u32 {
                        have_output = true;
                        break;
                    }
                }
                if !have_output {
                    return Ok(None);
                }
            } else {
                self.transform
                    .ProcessInput(0, &sample, 0)
                    .map_err(|e| CodecError::Decode(format!("ProcessInput: {e}")))?;
            }

            let mut taken_sample: Option<IMFSample> = None;
            for _attempt in 0..2 {
                let out_info = self
                    .transform
                    .GetOutputStreamInfo(0)
                    .map_err(|e| CodecError::Decode(format!("GetOutputStreamInfo: {e}")))?;
                let provides_samples =
                    (out_info.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES.0 as u32) != 0;
                let initial_out_sample = if provides_samples {
                    None
                } else {
                    let out_sample = MFCreateSample()
                        .map_err(|e| CodecError::Decode(format!("MFCreateSample out: {e}")))?;
                    let est = (self.stride * self.coded_h * 3 / 2).max(1_048_576) as u32;
                    let out_size = out_info.cbSize.max(est);
                    let out_buf = MFCreateMemoryBuffer(out_size).map_err(|e| {
                        CodecError::Decode(format!("MFCreateMemoryBuffer out: {e}"))
                    })?;
                    out_sample
                        .AddBuffer(&out_buf)
                        .map_err(|e| CodecError::Decode(format!("AddBuffer out: {e}")))?;
                    Some(out_sample)
                };

                let mut out_data = [MFT_OUTPUT_DATA_BUFFER {
                    dwStreamID: 0,
                    pSample: std::mem::ManuallyDrop::new(initial_out_sample),
                    dwStatus: 0,
                    pEvents: std::mem::ManuallyDrop::new(None),
                }];
                let mut status = 0u32;
                let res = self.transform.ProcessOutput(0, &mut out_data, &mut status);
                let out_s = std::mem::ManuallyDrop::take(&mut out_data[0].pSample);
                let _ = std::mem::ManuallyDrop::take(&mut out_data[0].pEvents);

                if let Err(err) = res {
                    if err.code() == MF_E_TRANSFORM_NEED_MORE_INPUT {
                        return Ok(None);
                    }
                    if err.code() == MF_E_TRANSFORM_STREAM_CHANGE {
                        let (_cw, ch, vw, vh, stride) = select_nv12_output(&self.transform)?;
                        self.coded_h = ch;
                        self.vis_w = vw;
                        self.vis_h = vh;
                        self.stride = stride;
                        continue;
                    }
                    return Err(CodecError::Decode(format!("ProcessOutput: {err}")));
                }
                taken_sample = out_s;
                break;
            }

            let Some(s) = taken_sample else {
                return Ok(None);
            };
            let buf = s
                .ConvertToContiguousBuffer()
                .map_err(|e| CodecError::Decode(format!("ConvertToContiguousBuffer: {e}")))?;
            let mut ptr: *mut u8 = ptr::null_mut();
            let mut len: u32 = 0;
            buf.Lock(&mut ptr, None, Some(&mut len))
                .map_err(|e| CodecError::Decode(format!("out Lock: {e}")))?;
            let raw = std::slice::from_raw_parts(ptr, len as usize);

            let y_plane_bytes = self.stride.saturating_mul(self.coded_h);
            let decode_res = if y_plane_bytes > raw.len() {
                Err(CodecError::BufferTooSmall {
                    got: raw.len(),
                    expected: y_plane_bytes,
                })
            } else if swap_rb {
                nv12_to_rgba(
                    &raw[..y_plane_bytes],
                    &raw[y_plane_bytes..],
                    self.stride,
                    self.stride,
                    self.vis_w,
                    self.vis_h,
                    dst,
                )
                .map(|()| (self.vis_w as u16, self.vis_h as u16))
            } else {
                nv12_to_bgra(
                    &raw[..y_plane_bytes],
                    &raw[y_plane_bytes..],
                    self.stride,
                    self.stride,
                    self.vis_w,
                    self.vis_h,
                    dst,
                )
                .map(|()| (self.vis_w as u16, self.vis_h as u16))
            };
            let _ = buf.Unlock();
            Ok(Some(decode_res?))
        }
    }
}

impl VideoDecoder for MfHardwareDecoder {
    fn decode(&mut self, encoded: &[u8]) -> Result<Option<DecodedFrame>, CodecError> {
        let mut bgra = Vec::new();
        self.decode_into(encoded, false, &mut bgra).map(|opt| {
            opt.map(|(width, height)| DecodedFrame {
                width,
                height,
                bgra,
            })
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "requires Windows GPU with Media Foundation hardware MFTs"]
    fn probe_and_encode_hw_mft_smoke() {
        let codecs = probe_mf_hw_codecs();
        println!("PROBED_MF_HW_CODECS={codecs:?}");
        let bgra = vec![128u8; 640 * 360 * 4];
        for codec in codecs {
            match MfHardwareEncoder::try_new(codec, 640, 360, 2_000_000, 30) {
                Ok(mut enc) => {
                    let mut emitted = false;
                    for i in 0..10 {
                        match enc.encode_bgra(&bgra, 640, 360) {
                            Ok(frame) if !frame.data.is_empty() => {
                                println!(
                                    "MFT {codec:?} OK frame#{i}: key={}, bytes={}, head={:02x?}",
                                    frame.is_key,
                                    frame.data.len(),
                                    &frame.data[..frame.data.len().min(8)]
                                );
                                emitted = true;
                                break;
                            }
                            Ok(_) => {}
                            Err(e) => {
                                println!("MFT {codec:?} ENCODE ERR frame#{i}: {e}");
                                break;
                            }
                        }
                    }
                    if !emitted {
                        println!("MFT {codec:?} produced 0 bytes in 10 frames");
                    }
                }
                Err(e) => println!("MFT {codec:?} INIT ERR: {e}"),
            }
        }
    }

    #[test]
    #[ignore = "requires Windows GPU with Media Foundation hardware encoder and decoder MFTs"]
    fn hw_mft_encode_decode_roundtrip_smoke() {
        let enc_codecs = probe_mf_hw_codecs();
        let dec_codecs = probe_mf_hw_decoders();
        println!("PROBED_DEC_HW={dec_codecs:?}");
        let w = 640u32;
        let h = 360u32;
        let mut bgra = vec![255u8; (w * h * 4) as usize];
        for y in 0..h {
            for x in 0..w {
                let p = ((y * w + x) * 4) as usize;
                bgra[p] = ((x * 255) / w) as u8;
                bgra[p + 1] = ((y * 255) / h) as u8;
                bgra[p + 2] = 64;
                bgra[p + 3] = 255;
            }
        }

        let mut failures = Vec::new();
        for codec in enc_codecs {
            if !dec_codecs.contains(&codec) {
                println!("SKIP {codec:?}: no HW decoder");
                continue;
            }
            let mut enc = match MfHardwareEncoder::try_new(codec, w, h, 2_000_000, 30) {
                Ok(e) => e,
                Err(e) => {
                    failures.push(format!("{codec:?} enc init: {e}"));
                    continue;
                }
            };
            let mut dec = match MfHardwareDecoder::try_new(codec, w, h) {
                Ok(d) => d,
                Err(e) => {
                    failures.push(format!("{codec:?} dec init: {e}"));
                    continue;
                }
            };
            let mut decoded_ok = false;
            let mut encoded_count = 0usize;
            for i in 0..32 {
                let encoded = enc.encode_bgra(&bgra, w, h).expect("hw encode");
                if encoded.data.is_empty() {
                    continue;
                }
                encoded_count += 1;
                match dec.decode(&encoded.data) {
                    Ok(Some(df)) => {
                        println!(
                            "HW ROUNDTRIP {codec:?} OK frame#{i} (enc_sent={encoded_count}): {}x{}, bgra={}, sample_px={:?}",
                            df.width,
                            df.height,
                            df.bgra.len(),
                            &df.bgra[..4]
                        );
                        decoded_ok = df.width > 0 && df.height > 0 && !df.bgra.is_empty();
                        break;
                    }
                    Ok(None) => {}
                    Err(e) => {
                        failures.push(format!("{codec:?} dec frame#{i}: {e}"));
                        break;
                    }
                }
            }
            if !decoded_ok {
                println!("HW ROUNDTRIP {codec:?} NO OUTPUT (enc_sent={encoded_count})");
                failures.push(format!("{codec:?} no output"));
            }
        }
        assert!(failures.is_empty(), "HW roundtrip failures: {failures:?}");
    }
}
