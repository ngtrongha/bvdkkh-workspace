use workspace_codec::{
    OpenH264Decoder, OpenH264Encoder, QualityController, QualityProfile, VideoDecoder, VideoEncoder,
};
use workspace_proto::VideoCodec;

#[test]
fn openh264_round_trip_encodes_annexb_and_decodes_pixels() {
    let w = 160u32;
    let h = 120u32;
    let mut bgra = vec![0u8; (w * h * 4) as usize];
    for y in 0..h {
        for x in 0..w {
            let idx = ((y * w + x) * 4) as usize;
            bgra[idx] = (x * 2) as u8;
            bgra[idx + 1] = (y * 2) as u8;
            bgra[idx + 2] = 0x80;
            bgra[idx + 3] = 0xFF;
        }
    }

    let mut enc = OpenH264Encoder::new(1_500_000);
    let mut dec = OpenH264Decoder::new().unwrap();

    let pkt1 = enc.encode_bgra(&bgra, w, h).unwrap();
    assert_eq!(pkt1.codec, VideoCodec::H264);
    assert!(pkt1.is_key);
    assert_eq!(pkt1.width, w as u16);
    assert_eq!(pkt1.height, h as u16);
    assert!(pkt1.data.starts_with(&[0, 0, 0, 1]) || pkt1.data.starts_with(&[0, 0, 1]));

    let decoded1 = dec.decode(&pkt1.data).unwrap().expect("decoded frame");
    assert_eq!(decoded1.width, w as u16);
    assert_eq!(decoded1.height, h as u16);
    assert_eq!(decoded1.bgra.len(), (w * h * 4) as usize);
    assert!(decoded1.bgra.iter().any(|&b| b != 0 && b != 255));
}

#[test]
fn quality_controller_presets_and_congestion_clamping() {
    let low = QualityController::new("low", None, None);
    assert_eq!(low.profile(), QualityProfile::Low);
    assert_eq!(low.fps(), 15);
    assert_eq!(low.target_bitrate_bps(), 600_000);

    let mut custom = QualityController::new("custom", Some(5), Some(200));
    assert_eq!(custom.profile(), QualityProfile::Custom(10));
    assert_eq!(custom.fps(), 120);
    assert_eq!(custom.target_bitrate_bps(), 900_000);

    custom.adapt_to_network(350, 0);
    assert_eq!(custom.target_bitrate_bps(), 450_000);
}
