//! Optional remote audio playback for `client_core` with mute toggle.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};
use workspace_audio::{AudioChunk, decode_pcm_frame, resample_to_48k_stereo};

#[derive(Clone)]
pub struct AudioPlayerHandle {
    muted: Arc<AtomicBool>,
    tx: Option<mpsc::SyncSender<Vec<i16>>>,
}

impl Default for AudioPlayerHandle {
    fn default() -> Self {
        Self::new()
    }
}

impl AudioPlayerHandle {
    pub fn new() -> Self {
        let muted = Arc::new(AtomicBool::new(false));
        let tx = spawn_audio_thread(muted.clone());
        Self { muted, tx }
    }

    pub fn set_muted(&self, mute: bool) {
        self.muted.store(mute, Ordering::Release);
    }

    pub fn is_muted(&self) -> bool {
        self.muted.load(Ordering::Acquire)
    }

    pub fn push_encoded_packet(&self, payload: &[u8]) {
        if self.is_muted() {
            return;
        }
        let Some(ref tx) = self.tx else {
            return;
        };
        if let Ok(chunk) = decode_pcm_frame(payload) {
            let pcm_48k = resample_to_48k_stereo(&chunk);
            if !pcm_48k.is_empty() {
                let _ = tx.try_send(pcm_48k);
            }
        }
    }
}

#[cfg(windows)]
fn spawn_audio_thread(muted: Arc<AtomicBool>) -> Option<mpsc::SyncSender<Vec<i16>>> {
    let (tx, rx) = mpsc::sync_channel::<Vec<i16>>(32);
    std::thread::Builder::new()
        .name("workspace-remote-audio".into())
        .spawn(move || {
            let _ = wasapi_render_loop(rx, muted);
        })
        .ok()?;
    Some(tx)
}

#[cfg(not(windows))]
fn spawn_audio_thread(_muted: Arc<AtomicBool>) -> Option<mpsc::SyncSender<Vec<i16>>> {
    None
}

#[cfg(windows)]
fn wasapi_render_loop(rx: mpsc::Receiver<Vec<i16>>, muted: Arc<AtomicBool>) -> Result<(), String> {
    use windows::Win32::Media::Audio::{
        AUDCLNT_SHAREMODE_SHARED, IAudioClient, IAudioRenderClient, IMMDeviceEnumerator,
        MMDeviceEnumerator, WAVEFORMATEX, eConsole, eRender,
    };
    use windows::Win32::System::Com::{
        CLSCTX_ALL, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoTaskMemFree,
    };

    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let enumerator: IMMDeviceEnumerator =
            CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL).map_err(|e| e.to_string())?;
        let device = enumerator
            .GetDefaultAudioEndpoint(eRender, eConsole)
            .map_err(|e| e.to_string())?;
        let client: IAudioClient = device
            .Activate(CLSCTX_ALL, None)
            .map_err(|e| e.to_string())?;
        let mix_fmt_ptr = client.GetMixFormat().map_err(|e| e.to_string())?;
        CoTaskMemFree(Some(mix_fmt_ptr.cast()));

        let desired = WAVEFORMATEX {
            wFormatTag: 1,
            nChannels: 2,
            nSamplesPerSec: 48_000,
            nAvgBytesPerSec: 48_000 * 4,
            nBlockAlign: 4,
            wBitsPerSample: 16,
            cbSize: 0,
        };
        let init_res = client.Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 1_000_000, 0, &desired, None);
        if init_res.is_err() {
            while rx.recv().is_ok() {}
            return Ok(());
        }
        let buffer_frames = client.GetBufferSize().map_err(|e| e.to_string())?;
        let render: IAudioRenderClient = client.GetService().map_err(|e| e.to_string())?;
        let _ = client.Start();

        while let Ok(samples) = rx.recv() {
            if muted.load(Ordering::Acquire) {
                continue;
            }
            let frames_needed = (samples.len() / 2) as u32;
            if frames_needed == 0 {
                continue;
            }
            let padding = client.GetCurrentPadding().unwrap_or(0);
            let avail = buffer_frames.saturating_sub(padding);
            let to_write = frames_needed.min(avail);
            if to_write == 0 {
                continue;
            }
            if let Ok(dst) = render.GetBuffer(to_write) {
                let byte_len = (to_write as usize) * 4;
                let src_bytes = std::slice::from_raw_parts(
                    samples.as_ptr() as *const u8,
                    (samples.len() * 2).min(byte_len),
                );
                std::ptr::copy_nonoverlapping(src_bytes.as_ptr(), dst, src_bytes.len());
                let _ = render.ReleaseBuffer(to_write, 0);
            }
        }
    }
    Ok(())
}

#[allow(dead_code)]
fn _unused(_c: AudioChunk) {}
