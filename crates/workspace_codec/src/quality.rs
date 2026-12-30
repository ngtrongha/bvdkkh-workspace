use std::time::Duration;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QualityProfile {
    Saver,
    Low,
    Balanced,
    Best,
    Custom(u8),
}

#[derive(Debug, Clone)]
pub struct QualityController {
    profile: QualityProfile,
    fps: u8,
    max_width: u32,
    adaptive_bitrate: bool,
    congestion_scale_pct: u8,
    healthy_ticks: u8,
}

impl Default for QualityController {
    fn default() -> Self {
        Self::new("balanced", None, None)
    }
}

impl QualityController {
    pub fn new(preset: &str, custom_quality: Option<u8>, fps: Option<u8>) -> Self {
        let profile = parse_profile(preset, custom_quality);
        let default_fps = default_fps_for(profile);
        let default_max_width = default_max_width_for(profile);
        Self {
            profile,
            fps: fps.unwrap_or(default_fps).clamp(5, 120),
            max_width: default_max_width,
            adaptive_bitrate: true,
            congestion_scale_pct: 100,
            healthy_ticks: 0,
        }
    }

    pub fn update_settings(&mut self, preset: &str, custom_quality: Option<u8>, fps: Option<u8>) {
        self.update_settings_ext(preset, custom_quality, fps, None, None);
    }

    pub fn update_settings_ext(
        &mut self,
        preset: &str,
        custom_quality: Option<u8>,
        fps: Option<u8>,
        adaptive_bitrate: Option<bool>,
        max_width: Option<u32>,
    ) {
        let profile = parse_profile(preset, custom_quality);
        self.profile = profile;
        self.fps = fps
            .unwrap_or_else(|| default_fps_for(profile))
            .clamp(5, 120);
        if let Some(ab) = adaptive_bitrate {
            self.adaptive_bitrate = ab;
            if !ab {
                self.congestion_scale_pct = 100;
                self.healthy_ticks = 0;
            }
        }
        self.max_width = match max_width {
            Some(0) => 0,
            Some(w) => w.clamp(320, 3840),
            None => default_max_width_for(profile),
        };
    }

    pub fn set_fps(&mut self, fps: u8) {
        self.fps = fps.clamp(5, 120);
    }

    pub fn set_adaptive_bitrate(&mut self, enabled: bool) {
        self.adaptive_bitrate = enabled;
        if !enabled {
            self.congestion_scale_pct = 100;
            self.healthy_ticks = 0;
        }
    }

    pub fn adaptive_bitrate(&self) -> bool {
        self.adaptive_bitrate
    }

    pub fn max_width(&self) -> u32 {
        self.max_width
    }

    /// Adapts bitrate, effective FPS, and resolution downward with hysteresis
    /// when RTT spikes or relay outbound queue builds up on external/4G links.
    pub fn adapt_to_network(&mut self, rtt_ms: u32, queued_frames: usize) {
        if !self.adaptive_bitrate {
            self.congestion_scale_pct = 100;
            self.healthy_ticks = 0;
            return;
        }
        let target_pct = if rtt_ms > 300 || queued_frames > 24 {
            50
        } else if rtt_ms > 150 || queued_frames > 12 {
            75
        } else if rtt_ms > 80 || queued_frames > 6 {
            85
        } else {
            100
        };

        if target_pct < self.congestion_scale_pct {
            // React immediately to congestion to avoid bufferbloat.
            self.congestion_scale_pct = target_pct;
            self.healthy_ticks = 0;
        } else if target_pct > self.congestion_scale_pct {
            // Recover gently after consecutive healthy intervals.
            self.healthy_ticks = self.healthy_ticks.saturating_add(1);
            if self.healthy_ticks >= 2 {
                self.congestion_scale_pct = (self.congestion_scale_pct + 15).min(target_pct);
                self.healthy_ticks = 0;
            }
        } else {
            self.healthy_ticks = 0;
        }
    }

    pub fn target_bitrate_bps(&self) -> u32 {
        let base = match self.profile {
            QualityProfile::Saver => 350_000,
            QualityProfile::Low => 600_000,
            QualityProfile::Balanced => 2_000_000,
            QualityProfile::Best => 6_000_000,
            QualityProfile::Custom(q) => 300_000 + (q as u32) * 60_000,
        };
        ((base as u64 * self.congestion_scale_pct as u64) / 100).max(200_000) as u32
    }

    pub fn fps(&self) -> u8 {
        self.fps
    }

    /// Returns FPS after applying adaptive WAN congestion cap.
    pub fn effective_fps(&self) -> u8 {
        if !self.adaptive_bitrate {
            return self.fps;
        }
        if self.congestion_scale_pct <= 50 {
            self.fps.min(15)
        } else if self.congestion_scale_pct <= 75 {
            self.fps.min(24)
        } else {
            self.fps
        }
    }

    /// Returns max encode width (`0` = native) after adaptive WAN cap.
    pub fn effective_max_width(&self) -> u32 {
        if !self.adaptive_bitrate {
            return self.max_width;
        }
        let abr_cap = if self.congestion_scale_pct <= 50 {
            960
        } else if self.congestion_scale_pct <= 75 {
            1280
        } else {
            0
        };
        match (self.max_width, abr_cap) {
            (0, c) => c,
            (w, 0) => w,
            (w, c) => w.min(c),
        }
    }

    /// Limits unacknowledged in-flight video frames to prevent bufferbloat on WAN.
    pub fn effective_in_flight_limit(&self, rtt_ms: u32) -> u32 {
        if rtt_ms > 150 || self.congestion_scale_pct <= 75 {
            1
        } else if rtt_ms > 60 {
            2
        } else {
            4
        }
    }

    pub fn congestion_scale_pct(&self) -> u8 {
        self.congestion_scale_pct
    }

    pub fn frame_interval(&self) -> Duration {
        Duration::from_millis((1000 / self.effective_fps() as u64).max(8))
    }

    pub fn profile(&self) -> QualityProfile {
        self.profile
    }
}

fn parse_profile(preset: &str, custom_quality: Option<u8>) -> QualityProfile {
    match preset.trim().to_ascii_lowercase().as_str() {
        "saver" | "data_saver" | "wan" => QualityProfile::Saver,
        "low" => QualityProfile::Low,
        "best" | "good" => QualityProfile::Best,
        "custom" => QualityProfile::Custom(custom_quality.unwrap_or(75).clamp(10, 100)),
        _ => QualityProfile::Balanced,
    }
}

fn default_fps_for(profile: QualityProfile) -> u8 {
    match profile {
        QualityProfile::Saver => 15,
        QualityProfile::Low => 15,
        QualityProfile::Balanced => 30,
        QualityProfile::Best => 60,
        QualityProfile::Custom(_) => 30,
    }
}

fn default_max_width_for(profile: QualityProfile) -> u32 {
    match profile {
        QualityProfile::Saver => 960,
        QualityProfile::Low => 1280,
        QualityProfile::Balanced | QualityProfile::Best | QualityProfile::Custom(_) => 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wan_presets_and_abr_hysteresis() {
        let qc = QualityController::new("saver", None, None);
        assert_eq!(qc.profile(), QualityProfile::Saver);
        assert_eq!(qc.effective_fps(), 15);
        assert_eq!(qc.effective_max_width(), 960);
        assert_eq!(qc.target_bitrate_bps(), 350_000);

        let good = QualityController::new("good", None, None);
        assert_eq!(good.profile(), QualityProfile::Best);

        let mut abr = QualityController::new("best", None, Some(60));
        abr.adapt_to_network(350, 0);
        assert_eq!(abr.congestion_scale_pct(), 50);
        assert_eq!(abr.effective_fps(), 15);
        assert_eq!(abr.effective_max_width(), 960);
        assert_eq!(abr.effective_in_flight_limit(350), 1);

        // Single healthy tick must not snap immediately back to 100% (hysteresis)
        abr.adapt_to_network(20, 0);
        assert_eq!(abr.congestion_scale_pct(), 50);
        abr.adapt_to_network(20, 0);
        assert!(abr.congestion_scale_pct() > 50);

        abr.set_adaptive_bitrate(false);
        assert_eq!(abr.congestion_scale_pct(), 100);
        assert_eq!(abr.effective_fps(), 60);
    }

    #[test]
    fn resolution_presets_from_4k_down_to_360p_are_preserved() {
        let mut qc = QualityController::default();
        for width in [0u32, 3840, 2560, 1920, 1600, 1280, 960, 720, 640] {
            qc.update_settings_ext("custom", Some(80), Some(30), Some(false), Some(width));
            assert_eq!(qc.max_width(), width);
        }

        // Out-of-range caps clamp safely to [320, 3840].
        qc.update_settings_ext("custom", Some(80), Some(30), Some(false), Some(7680));
        assert_eq!(qc.max_width(), 3840);
        qc.update_settings_ext("custom", Some(80), Some(30), Some(false), Some(160));
        assert_eq!(qc.max_width(), 320);
    }
}
