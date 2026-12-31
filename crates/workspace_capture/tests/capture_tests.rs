use workspace_capture::{ScreenCapturer, SyntheticCapturer};

#[test]
fn synthetic_capturer_produces_bgra_and_detects_dirty_frames() {
    let mut cap = SyntheticCapturer::new(160, 90);
    assert_eq!(cap.backend_name(), "synthetic");
    let displays = cap.enumerate_displays().unwrap();
    assert_eq!(displays.len(), 1);
    assert!(cap.select_display(1).is_err());

    let f1 = cap.capture_next(16).unwrap();
    assert_eq!(f1.width, 160);
    assert_eq!(f1.height, 90);
    assert_eq!(f1.bgra.len(), 160 * 90 * 4);
    assert!(f1.changed);

    let f2 = cap.capture_next(16).unwrap();
    assert!(f2.changed);

    cap.set_freeze(true);
    let _ = cap.capture_next(16).unwrap();
    let f4 = cap.capture_next(16).unwrap();
    assert!(!f4.changed);
}

#[cfg(windows)]
#[test]
fn windows_display_enumeration_and_gdi_smoke() {
    use workspace_capture::CaptureError;
    use workspace_capture::win_gdi::{GdiCapturer, enumerate_windows_displays};

    match enumerate_windows_displays() {
        Ok(displays) => {
            assert!(!displays.is_empty());
            let mut cap = GdiCapturer::new(0);
            match cap.capture_next(50) {
                Ok(frame) => {
                    assert!(frame.width > 0 && frame.height > 0);
                    assert_eq!(frame.bgra.len(), (frame.stride * frame.height) as usize);
                }
                Err(CaptureError::Platform(_)) => {
                    // Acceptable in headless Windows Service Session 0 without an active desktop
                }
                Err(e) => panic!("unexpected capture error: {e}"),
            }
        }
        Err(CaptureError::NoDisplays) => {}
        Err(e) => panic!("unexpected display enum error: {e}"),
    }
}
