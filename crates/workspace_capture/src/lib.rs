//! Clean-room screen capture for BVDKKH Workspace (Windows 10/11 x64):
//! - Primary: DXGI Desktop Duplication
//! - UAC/Winlogon Secure Desktop fallback: GDI BitBlt

use std::time::{SystemTime, UNIX_EPOCH};
use thiserror::Error;

#[cfg(windows)]
pub mod win_dxgi;
#[cfg(windows)]
pub mod win_gdi;

#[derive(Debug, Error)]
pub enum CaptureError {
    #[error("no displays available")]
    NoDisplays,
    #[error("invalid display index: {0}")]
    InvalidDisplay(u32),
    #[error("platform capture error: {0}")]
    Platform(String),
    #[error("capture timed out")]
    Timeout,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DisplayMonitor {
    pub index: u32,
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub name: String,
    pub is_primary: bool,
    pub scale_percent: u32,
    pub supported_modes: Vec<(u32, u32)>,
}

/// Filters, deduplicates, prefers 32-bpp modes when available, ensures the
/// current mode is included when within safe bounds, and sorts descending.
pub fn normalize_display_modes(raw: &[(u32, u32, u32)], current: (u32, u32)) -> Vec<(u32, u32)> {
    let in_bounds = |w: u32, h: u32| (640..=7680).contains(&w) && (480..=4320).contains(&h);
    let has_32bpp = raw.iter().any(|&(w, h, bpp)| bpp == 32 && in_bounds(w, h));
    let mut modes: Vec<(u32, u32)> = raw
        .iter()
        .filter(|&&(w, h, bpp)| in_bounds(w, h) && (!has_32bpp || bpp == 32))
        .map(|&(w, h, _)| (w, h))
        .collect();
    if in_bounds(current.0, current.1) {
        modes.push(current);
    }
    modes.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| b.1.cmp(&a.1)));
    modes.dedup();
    modes
}

#[derive(Debug, Clone)]
pub struct CapturedFrame {
    pub width: u32,
    pub height: u32,
    pub stride: u32,
    pub bgra: Vec<u8>,
    pub timestamp_us: u64,
    pub display_index: u32,
    pub changed: bool,
}

pub trait ScreenCapturer: Send {
    fn enumerate_displays(&self) -> Result<Vec<DisplayMonitor>, CaptureError>;
    fn select_display(&mut self, index: u32) -> Result<(), CaptureError>;
    fn capture_next(&mut self, timeout_ms: u32) -> Result<CapturedFrame, CaptureError>;
    fn backend_name(&self) -> &'static str;
    fn set_resolution(
        &mut self,
        _width: u32,
        _height: u32,
    ) -> Result<Option<(u32, u32)>, CaptureError> {
        Err(CaptureError::Platform(
            "changing display resolution is not supported".into(),
        ))
    }
}

pub fn now_timestamp_us() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_micros() as u64)
        .unwrap_or(0)
}

/// Fast non-cryptographic FNV-1a 64-bit hash (sub-sampled for large BGRA buffers)
/// used for dirty-frame detection.
pub fn fnv1a_frame_hash(bgra: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    let step = if bgra.len() > 256 * 1024 { 16 } else { 4 };
    let mut i = 0;
    while i < bgra.len() {
        hash ^= bgra[i] as u64;
        hash = hash.wrapping_mul(0x0100_0000_01b3);
        i += step;
    }
    hash
}

/// Deterministic BGRA frame generator for unit and E2E tests.
pub struct SyntheticCapturer {
    width: u32,
    height: u32,
    display_index: u32,
    tick: u64,
    last_hash: Option<u64>,
    freeze_pattern: bool,
}

impl SyntheticCapturer {
    pub fn new(width: u32, height: u32) -> Self {
        Self {
            width,
            height,
            display_index: 0,
            tick: 0,
            last_hash: None,
            freeze_pattern: false,
        }
    }

    pub fn set_freeze(&mut self, freeze: bool) {
        self.freeze_pattern = freeze;
    }

    fn supported_modes(&self) -> Vec<(u32, u32)> {
        normalize_display_modes(
            &[
                (1920, 1080, 32),
                (1366, 768, 32),
                (1280, 720, 32),
                (1024, 768, 32),
            ],
            (self.width, self.height),
        )
    }
}

impl ScreenCapturer for SyntheticCapturer {
    fn enumerate_displays(&self) -> Result<Vec<DisplayMonitor>, CaptureError> {
        Ok(vec![DisplayMonitor {
            index: 0,
            x: 0,
            y: 0,
            width: self.width,
            height: self.height,
            name: "SYNTHETIC-DISPLAY-0".to_string(),
            is_primary: true,
            scale_percent: 100,
            supported_modes: self.supported_modes(),
        }])
    }

    fn set_resolution(
        &mut self,
        width: u32,
        height: u32,
    ) -> Result<Option<(u32, u32)>, CaptureError> {
        if !(640..=7680).contains(&width) || !(480..=4320).contains(&height) {
            return Err(CaptureError::Platform(format!(
                "invalid display dimensions {width}x{height}"
            )));
        }
        if !self.supported_modes().contains(&(width, height)) {
            return Err(CaptureError::Platform(format!(
                "unsupported display mode {width}x{height}"
            )));
        }
        let prev = (self.width, self.height);
        self.width = width;
        self.height = height;
        self.last_hash = None;
        Ok(Some(prev))
    }

    fn select_display(&mut self, index: u32) -> Result<(), CaptureError> {
        if index != 0 {
            return Err(CaptureError::InvalidDisplay(index));
        }
        self.display_index = index;
        Ok(())
    }

    fn capture_next(&mut self, _timeout_ms: u32) -> Result<CapturedFrame, CaptureError> {
        if !self.freeze_pattern {
            self.tick = self.tick.wrapping_add(1);
        }
        let stride = self.width * 4;
        let mut bgra = vec![0u8; (stride * self.height) as usize];
        let offset = (self.tick % 255) as u8;
        for y in 0..self.height {
            for x in 0..self.width {
                let idx = ((y * self.width + x) * 4) as usize;
                bgra[idx] = (x as u8).wrapping_add(offset); // B
                bgra[idx + 1] = (y as u8).wrapping_add(offset); // G
                bgra[idx + 2] = 0x40; // R
                bgra[idx + 3] = 0xFF; // A
            }
        }
        let hash = fnv1a_frame_hash(&bgra);
        let changed = self.last_hash != Some(hash);
        self.last_hash = Some(hash);

        Ok(CapturedFrame {
            width: self.width,
            height: self.height,
            stride,
            bgra,
            timestamp_us: now_timestamp_us(),
            display_index: self.display_index,
            changed,
        })
    }

    fn backend_name(&self) -> &'static str {
        "synthetic"
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_display_modes_filters_dedups_and_prefers_32bpp() {
        let raw = vec![
            (800, 600, 16),
            (1920, 1080, 32),
            (1920, 1080, 32),
            (1280, 720, 32),
            (1366, 768, 32),
            (320, 240, 32),
            (9000, 4000, 32),
        ];
        let modes = normalize_display_modes(&raw, (1366, 768));
        assert_eq!(modes, vec![(1920, 1080), (1366, 768), (1280, 720)]);

        let fallback = normalize_display_modes(&[(800, 600, 16), (1024, 768, 16)], (800, 600));
        assert_eq!(fallback, vec![(1024, 768), (800, 600)]);
    }

    #[test]
    fn synthetic_capturer_changes_resolution_and_rejects_unsupported() {
        let mut cap = SyntheticCapturer::new(1366, 768);
        let prev = cap.set_resolution(1280, 720).unwrap();
        assert_eq!(prev, Some((1366, 768)));
        let frame = cap.capture_next(16).unwrap();
        assert_eq!((frame.width, frame.height), (1280, 720));

        assert!(cap.set_resolution(999, 555).is_err());
        assert!(cap.set_resolution(320, 240).is_err());
        let frame2 = cap.capture_next(16).unwrap();
        assert_eq!((frame2.width, frame2.height), (1280, 720));
    }
}
