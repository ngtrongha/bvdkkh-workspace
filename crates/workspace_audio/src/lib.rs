//! Clean-room audio capture (WASAPI loopback) and resampling/framing for BVDKKH-Remote.

use bytes::Bytes;
use thiserror::Error;
use workspace_proto::{AudioCodec, AudioPacketHeader, decode_audio_payload, encode_audio_payload};

#[derive(Debug, Error)]
pub enum AudioError {
    #[error("audio platform error: {0}")]
    Platform(String),
    #[error("invalid audio payload")]
    InvalidPayload,
}

#[derive(Debug, Clone)]
pub struct AudioChunk {
    pub sample_rate: u32,
    pub channels: u8,
    pub pcm_i16: Vec<i16>,
    pub timestamp_us: u64,
}

pub trait AudioCapturer: Send {
    fn sample_rate(&self) -> u32;
    fn channels(&self) -> u8;
    fn read_chunk(&mut self) -> Result<Option<AudioChunk>, AudioError>;
}

/// Linear PCM resampler converting arbitrary input sample rate/channels to 48kHz stereo.
pub fn resample_to_48k_stereo(chunk: &AudioChunk) -> Vec<i16> {
    if chunk.pcm_i16.is_empty() || chunk.sample_rate == 0 || chunk.channels == 0 {
        return Vec::new();
    }
    let ch = chunk.channels as usize;
    let in_frames = chunk.pcm_i16.len() / ch;
    if in_frames == 0 {
        return Vec::new();
    }
    let out_frames = ((in_frames as u64 * 48_000) / chunk.sample_rate as u64).max(1) as usize;
    let mut out = Vec::with_capacity(out_frames * 2);

    for i in 0..out_frames {
        let pos = (i as f64) * (in_frames as f64) / (out_frames as f64);
        let idx = (pos as usize).min(in_frames - 1);
        let left = chunk.pcm_i16[idx * ch];
        let right = if ch > 1 {
            chunk.pcm_i16[idx * ch + 1]
        } else {
            left
        };
        out.push(left);
        out.push(right);
    }
    out
}

pub fn encode_pcm_frame(chunk: &AudioChunk) -> Bytes {
    let hdr = AudioPacketHeader {
        codec: AudioCodec::Pcm16,
        channels: chunk.channels,
        sample_rate: chunk.sample_rate,
        timestamp_us: chunk.timestamp_us,
    };
    let mut raw = Vec::with_capacity(chunk.pcm_i16.len() * 2);
    for &sample in &chunk.pcm_i16 {
        raw.extend_from_slice(&sample.to_le_bytes());
    }
    encode_audio_payload(&hdr, &raw)
}

pub fn decode_pcm_frame(payload: &[u8]) -> Result<AudioChunk, AudioError> {
    let (hdr, data) = decode_audio_payload(payload).map_err(|_| AudioError::InvalidPayload)?;
    if data.len() % 2 != 0 {
        return Err(AudioError::InvalidPayload);
    }
    let mut pcm_i16 = Vec::with_capacity(data.len() / 2);
    for &[lo, hi] in data.as_chunks::<2>().0 {
        pcm_i16.push(i16::from_le_bytes([lo, hi]));
    }
    Ok(AudioChunk {
        sample_rate: hdr.sample_rate,
        channels: hdr.channels,
        pcm_i16,
        timestamp_us: hdr.timestamp_us,
    })
}

#[cfg(windows)]
pub mod wasapi {
    use super::{AudioCapturer, AudioChunk, AudioError};
    use windows::Win32::Media::Audio::{
        AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK, IAudioCaptureClient, IAudioClient,
        IMMDeviceEnumerator, MMDeviceEnumerator, eConsole, eRender,
    };
    use windows::Win32::System::Com::{
        CLSCTX_ALL, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoTaskMemFree,
    };

    pub struct WasapiLoopbackCapturer {
        audio_client: IAudioClient,
        capture_client: IAudioCaptureClient,
        sample_rate: u32,
        channels: u8,
    }

    // SAFETY: Initialized in MTA (COINIT_MULTITHREADED); owned exclusively by one capture task.
    unsafe impl Send for WasapiLoopbackCapturer {}

    impl WasapiLoopbackCapturer {
        pub fn new() -> Result<Self, AudioError> {
            unsafe {
                let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
                let enumerator: IMMDeviceEnumerator =
                    CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)
                        .map_err(|e| AudioError::Platform(format!("MMDeviceEnumerator: {e}")))?;
                let device = enumerator
                    .GetDefaultAudioEndpoint(eRender, eConsole)
                    .map_err(|e| AudioError::Platform(format!("GetDefaultAudioEndpoint: {e}")))?;
                let audio_client: IAudioClient = device
                    .Activate(CLSCTX_ALL, None)
                    .map_err(|e| AudioError::Platform(format!("Activate IAudioClient: {e}")))?;
                let mix_fmt = audio_client
                    .GetMixFormat()
                    .map_err(|e| AudioError::Platform(format!("GetMixFormat: {e}")))?;
                let sample_rate = (*mix_fmt).nSamplesPerSec;
                let channels = (*mix_fmt).nChannels as u8;

                audio_client
                    .Initialize(
                        AUDCLNT_SHAREMODE_SHARED,
                        AUDCLNT_STREAMFLAGS_LOOPBACK,
                        1_000_000, // 100ms buffer
                        0,
                        mix_fmt,
                        None,
                    )
                    .map_err(|e| AudioError::Platform(format!("IAudioClient::Initialize: {e}")))?;
                CoTaskMemFree(Some(mix_fmt as *const _));

                let capture_client: IAudioCaptureClient = audio_client
                    .GetService()
                    .map_err(|e| AudioError::Platform(format!("GetService Capture: {e}")))?;
                audio_client
                    .Start()
                    .map_err(|e| AudioError::Platform(format!("IAudioClient::Start: {e}")))?;

                Ok(Self {
                    audio_client,
                    capture_client,
                    sample_rate,
                    channels,
                })
            }
        }
    }

    impl AudioCapturer for WasapiLoopbackCapturer {
        fn sample_rate(&self) -> u32 {
            self.sample_rate
        }

        fn channels(&self) -> u8 {
            self.channels
        }

        fn read_chunk(&mut self) -> Result<Option<AudioChunk>, AudioError> {
            unsafe {
                let packet_frames = self
                    .capture_client
                    .GetNextPacketSize()
                    .map_err(|e| AudioError::Platform(format!("GetNextPacketSize: {e}")))?;
                if packet_frames == 0 {
                    return Ok(None);
                }
                let mut data_ptr: *mut u8 = std::ptr::null_mut();
                let mut num_frames: u32 = 0;
                let mut flags: u32 = 0;
                self.capture_client
                    .GetBuffer(&mut data_ptr, &mut num_frames, &mut flags, None, None)
                    .map_err(|e| AudioError::Platform(format!("GetBuffer: {e}")))?;

                let samples_count = (num_frames as usize) * (self.channels as usize);
                let pcm_i16 = if (flags & 0x2) != 0 || data_ptr.is_null() {
                    vec![0i16; samples_count]
                } else {
                    let f32_slice =
                        std::slice::from_raw_parts(data_ptr as *const f32, samples_count);
                    f32_slice
                        .iter()
                        .map(|&s| (s.clamp(-1.0, 1.0) * 32767.0) as i16)
                        .collect()
                };

                let _ = self.capture_client.ReleaseBuffer(num_frames);
                let _ = &self.audio_client;
                let _ = packet_frames;
                Ok(Some(AudioChunk {
                    sample_rate: self.sample_rate,
                    channels: self.channels,
                    pcm_i16,
                    timestamp_us: 0,
                }))
            }
        }
    }
}
