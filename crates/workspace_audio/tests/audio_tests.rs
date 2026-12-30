use workspace_audio::{AudioChunk, decode_pcm_frame, encode_pcm_frame, resample_to_48k_stereo};

#[test]
fn resampler_and_audio_frame_round_trip() {
    let chunk = AudioChunk {
        sample_rate: 24_000,
        channels: 1,
        pcm_i16: vec![1000, -1000, 2000, -2000],
        timestamp_us: 42_000,
    };
    let resampled = resample_to_48k_stereo(&chunk);
    assert_eq!(resampled.len(), 16); // 4 mono @ 24k -> 8 stereo @ 48k = 16 samples

    let encoded = encode_pcm_frame(&chunk);
    let decoded = decode_pcm_frame(&encoded).unwrap();
    assert_eq!(decoded.sample_rate, 24_000);
    assert_eq!(decoded.channels, 1);
    assert_eq!(decoded.pcm_i16, chunk.pcm_i16);
}
