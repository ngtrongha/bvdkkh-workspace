use crate::CodecError;

/// Clamps dimensions to even multiples of 2 required by 4:2:0 YUV planar codecs.
pub fn clamp_even_dimensions(width: u32, height: u32) -> Result<(usize, usize), CodecError> {
    let w = (width & !1) as usize;
    let h = (height & !1) as usize;
    if w < 2 || h < 2 {
        return Err(CodecError::InvalidDimensions(width, height));
    }
    Ok((w, h))
}

/// Downscales a packed 32-bit BGRA frame so its width does not exceed `max_width`
/// (preserving aspect ratio and rounding to even dimensions for I420).
/// Returns `Ok(None)` when no scaling is needed (`max_width == 0 || width <= max_width`).
pub fn scale_bgra_max_width(
    bgra: &[u8],
    width: u32,
    height: u32,
    max_width: u32,
    dst_bgra: &mut Vec<u8>,
) -> Result<Option<(u32, u32)>, CodecError> {
    if max_width == 0 || width <= max_width {
        return Ok(None);
    }
    let expected = (width as usize) * (height as usize) * 4;
    if bgra.len() < expected {
        return Err(CodecError::BufferTooSmall {
            got: bgra.len(),
            expected,
        });
    }
    let target_w = (max_width & !1).max(2);
    let raw_h = ((height as u64 * target_w as u64) / width.max(1) as u64) as u32;
    let target_h = (raw_h & !1).max(2);
    let tw = target_w as usize;
    let th = target_h as usize;
    let sw = width as usize;
    let sh = height as usize;

    dst_bgra.resize(tw * th * 4, 255);
    for dy in 0..th {
        let sy0 = (dy * sh) / th;
        let sy1 = (((dy + 1) * sh) / th).max(sy0 + 1).min(sh);
        let row_count = (sy1 - sy0) as u32;
        for dx in 0..tw {
            let sx0 = (dx * sw) / tw;
            let sx1 = (((dx + 1) * sw) / tw).max(sx0 + 1).min(sw);
            let col_count = (sx1 - sx0) as u32;
            let count = (row_count * col_count).max(1);
            let mut sum_b = 0u32;
            let mut sum_g = 0u32;
            let mut sum_r = 0u32;
            for sy in sy0..sy1 {
                let row_off = sy * sw * 4;
                for sx in sx0..sx1 {
                    let p = row_off + sx * 4;
                    sum_b += bgra[p] as u32;
                    sum_g += bgra[p + 1] as u32;
                    sum_r += bgra[p + 2] as u32;
                }
            }
            let out = (dy * tw + dx) * 4;
            dst_bgra[out] = (sum_b / count) as u8;
            dst_bgra[out + 1] = (sum_g / count) as u8;
            dst_bgra[out + 2] = (sum_r / count) as u8;
            dst_bgra[out + 3] = 255;
        }
    }
    Ok(Some((target_w, target_h)))
}

#[cfg(target_arch = "x86_64")]
#[inline]
unsafe fn sse2_bgra_to_y8(
    px01: std::arch::x86_64::__m128i,
    px23: std::arch::x86_64::__m128i,
    px45: std::arch::x86_64::__m128i,
    px67: std::arch::x86_64::__m128i,
) -> std::arch::x86_64::__m128i {
    unsafe {
        use std::arch::x86_64::*;

        // BT.601 limited-range luma: Y = ((25*B + 129*G + 66*R + 128) >> 8) + 16
        let k_y = _mm_set_epi16(0, 66, 129, 25, 0, 66, 129, 25);
        let c128 = _mm_set1_epi32(128);
        let c16 = _mm_set1_epi32(16);

        let s01 = _mm_madd_epi16(px01, k_y);
        let s23 = _mm_madd_epi16(px23, k_y);
        let s45 = _mm_madd_epi16(px45, k_y);
        let s67 = _mm_madd_epi16(px67, k_y);

        let bg03 = _mm_castps_si128(_mm_shuffle_ps(
            _mm_castsi128_ps(s01),
            _mm_castsi128_ps(s23),
            0x88,
        ));
        let r03 = _mm_castps_si128(_mm_shuffle_ps(
            _mm_castsi128_ps(s01),
            _mm_castsi128_ps(s23),
            0xDD,
        ));
        let bg47 = _mm_castps_si128(_mm_shuffle_ps(
            _mm_castsi128_ps(s45),
            _mm_castsi128_ps(s67),
            0x88,
        ));
        let r47 = _mm_castps_si128(_mm_shuffle_ps(
            _mm_castsi128_ps(s45),
            _mm_castsi128_ps(s67),
            0xDD,
        ));

        let y03 = _mm_add_epi32(
            _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(bg03, r03), c128), 8),
            c16,
        );
        let y47 = _mm_add_epi32(
            _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(bg47, r47), c128), 8),
            c16,
        );

        _mm_packus_epi16(_mm_packs_epi32(y03, y47), _mm_setzero_si128())
    }
}

#[cfg(target_arch = "x86_64")]
#[inline]
unsafe fn sse2_bgra_even4_to_uv(
    px01: std::arch::x86_64::__m128i,
    px23: std::arch::x86_64::__m128i,
    px45: std::arch::x86_64::__m128i,
    px67: std::arch::x86_64::__m128i,
) -> (std::arch::x86_64::__m128i, std::arch::x86_64::__m128i) {
    unsafe {
        use std::arch::x86_64::*;

        // Extract even-column pixels (0, 2, 4, 6) from the already-unpacked luma rows.
        let ev02 = _mm_castpd_si128(_mm_unpacklo_pd(
            _mm_castsi128_pd(px01),
            _mm_castsi128_pd(px23),
        ));
        let ev46 = _mm_castpd_si128(_mm_unpacklo_pd(
            _mm_castsi128_pd(px45),
            _mm_castsi128_pd(px67),
        ));

        // BT.601 chroma:
        //   U = ((112*B - 74*G - 38*R + 128) >> 8) + 128
        //   V = ((-18*B - 94*G + 112*R + 128) >> 8) + 128
        let k_u = _mm_set_epi16(0, -38, -74, 112, 0, -38, -74, 112);
        let k_v = _mm_set_epi16(0, 112, -94, -18, 0, 112, -94, -18);
        let c128 = _mm_set1_epi32(128);

        let su02 = _mm_madd_epi16(ev02, k_u);
        let su46 = _mm_madd_epi16(ev46, k_u);
        let u_bg = _mm_castps_si128(_mm_shuffle_ps(
            _mm_castsi128_ps(su02),
            _mm_castsi128_ps(su46),
            0x88,
        ));
        let u_r = _mm_castps_si128(_mm_shuffle_ps(
            _mm_castsi128_ps(su02),
            _mm_castsi128_ps(su46),
            0xDD,
        ));
        let u4 = _mm_add_epi32(
            _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(u_bg, u_r), c128), 8),
            c128,
        );

        let sv02 = _mm_madd_epi16(ev02, k_v);
        let sv46 = _mm_madd_epi16(ev46, k_v);
        let v_bg = _mm_castps_si128(_mm_shuffle_ps(
            _mm_castsi128_ps(sv02),
            _mm_castsi128_ps(sv46),
            0x88,
        ));
        let v_r = _mm_castps_si128(_mm_shuffle_ps(
            _mm_castsi128_ps(sv02),
            _mm_castsi128_ps(sv46),
            0xDD,
        ));
        let v4 = _mm_add_epi32(
            _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(v_bg, v_r), c128), 8),
            c128,
        );

        let zero = _mm_setzero_si128();
        (
            _mm_packus_epi16(_mm_packs_epi32(u4, zero), zero),
            _mm_packus_epi16(_mm_packs_epi32(v4, zero), zero),
        )
    }
}

#[allow(clippy::too_many_arguments)]
#[inline(always)]
fn bgra_to_yuv_2x2_scalar<const NV12: bool>(
    src0: &[u8],
    src1: &[u8],
    y0: &mut [u8],
    y1: &mut [u8],
    uv_or_u: &mut [u8],
    v_opt: Option<&mut [u8]>,
    start_col: usize,
    w: usize,
) {
    #[inline(always)]
    fn rgb_to_y(r: i32, g: i32, b: i32) -> u8 {
        (((66 * r + 129 * g + 25 * b + 128) >> 8) + 16).clamp(0, 255) as u8
    }

    let mut v_row = v_opt;
    let mut col = start_col;
    while col < w {
        let p0 = col * 4;
        let b00 = src0[p0] as i32;
        let g00 = src0[p0 + 1] as i32;
        let r00 = src0[p0 + 2] as i32;
        y0[col] = rgb_to_y(r00, g00, b00);

        let b01 = src0[p0 + 4] as i32;
        let g01 = src0[p0 + 5] as i32;
        let r01 = src0[p0 + 6] as i32;
        y0[col + 1] = rgb_to_y(r01, g01, b01);

        let b10 = src1[p0] as i32;
        let g10 = src1[p0 + 1] as i32;
        let r10 = src1[p0 + 2] as i32;
        y1[col] = rgb_to_y(r10, g10, b10);

        let b11 = src1[p0 + 4] as i32;
        let g11 = src1[p0 + 5] as i32;
        let r11 = src1[p0 + 6] as i32;
        y1[col + 1] = rgb_to_y(r11, g11, b11);

        let u = (((-38 * r00 - 74 * g00 + 112 * b00 + 128) >> 8) + 128).clamp(0, 255) as u8;
        let v = (((112 * r00 - 94 * g00 - 18 * b00 + 128) >> 8) + 128).clamp(0, 255) as u8;
        if NV12 {
            uv_or_u[col] = u;
            uv_or_u[col + 1] = v;
        } else {
            let uv_col = col / 2;
            uv_or_u[uv_col] = u;
            if let Some(vr) = v_row.as_deref_mut() {
                vr[uv_col] = v;
            }
        }
        col += 2;
    }
}

/// Converts 32-bit BGRA pixels into semi-planar NV12 (Y plane + interleaved UV plane)
/// required by Windows Media Foundation hardware encoders (H.264 / H.265 / AV1).
/// Uses an x86_64 SSE2 8-pixel kernel with unrolled 2x2 scalar tail handling.
pub fn bgra_to_nv12(
    bgra: &[u8],
    width: u32,
    height: u32,
    dst_nv12: &mut Vec<u8>,
) -> Result<(usize, usize), CodecError> {
    let (w, h) = clamp_even_dimensions(width, height)?;
    let expected = (width as usize) * (height as usize) * 4;
    if bgra.len() < expected {
        return Err(CodecError::BufferTooSmall {
            got: bgra.len(),
            expected,
        });
    }
    let y_len = w * h;
    let uv_len = y_len / 2;
    dst_nv12.resize(y_len + uv_len, 0);
    let (y_plane, uv_plane) = dst_nv12.split_at_mut(y_len);
    let src_stride = (width as usize) * 4;

    let mut row = 0usize;
    while row < h {
        let src0 = &bgra[row * src_stride..row * src_stride + w * 4];
        let src1 = &bgra[(row + 1) * src_stride..(row + 1) * src_stride + w * 4];
        let (y0, y1) = y_plane[row * w..(row + 2) * w].split_at_mut(w);
        let uv_row = &mut uv_plane[(row / 2) * w..(row / 2 + 1) * w];

        let mut col = 0usize;
        #[cfg(target_arch = "x86_64")]
        {
            use std::arch::x86_64::*;
            let zero = unsafe { _mm_setzero_si128() };
            while col + 8 <= w {
                unsafe {
                    let s0_a = _mm_loadu_si128(src0.as_ptr().add(col * 4) as *const __m128i);
                    let s0_b = _mm_loadu_si128(src0.as_ptr().add(col * 4 + 16) as *const __m128i);
                    let p0_01 = _mm_unpacklo_epi8(s0_a, zero);
                    let p0_23 = _mm_unpackhi_epi8(s0_a, zero);
                    let p0_45 = _mm_unpacklo_epi8(s0_b, zero);
                    let p0_67 = _mm_unpackhi_epi8(s0_b, zero);
                    let y0_vec = sse2_bgra_to_y8(p0_01, p0_23, p0_45, p0_67);
                    _mm_storel_epi64(y0.as_mut_ptr().add(col) as *mut __m128i, y0_vec);

                    let (u4, v4) = sse2_bgra_even4_to_uv(p0_01, p0_23, p0_45, p0_67);
                    _mm_storel_epi64(
                        uv_row.as_mut_ptr().add(col) as *mut __m128i,
                        _mm_unpacklo_epi8(u4, v4),
                    );

                    let s1_a = _mm_loadu_si128(src1.as_ptr().add(col * 4) as *const __m128i);
                    let s1_b = _mm_loadu_si128(src1.as_ptr().add(col * 4 + 16) as *const __m128i);
                    let y1_vec = sse2_bgra_to_y8(
                        _mm_unpacklo_epi8(s1_a, zero),
                        _mm_unpackhi_epi8(s1_a, zero),
                        _mm_unpacklo_epi8(s1_b, zero),
                        _mm_unpackhi_epi8(s1_b, zero),
                    );
                    _mm_storel_epi64(y1.as_mut_ptr().add(col) as *mut __m128i, y1_vec);
                }
                col += 8;
            }
        }
        bgra_to_yuv_2x2_scalar::<true>(src0, src1, y0, y1, uv_row, None, col, w);
        row += 2;
    }
    Ok((w, h))
}

/// Converts 32-bit BGRA pixels into planar I420 (BT.601 limited/full-compatible)
/// using an x86_64 SSE2 8-pixel kernel with unrolled 2x2 scalar tail handling.
pub fn bgra_to_i420(
    bgra: &[u8],
    width: u32,
    height: u32,
    dst_yuv: &mut Vec<u8>,
) -> Result<(usize, usize), CodecError> {
    let (w, h) = clamp_even_dimensions(width, height)?;
    let expected = (width as usize) * (height as usize) * 4;
    if bgra.len() < expected {
        return Err(CodecError::BufferTooSmall {
            got: bgra.len(),
            expected,
        });
    }

    let y_len = w * h;
    let hw = w / 2;
    let uv_len = hw * (h / 2);
    dst_yuv.resize(y_len + uv_len * 2, 0);

    let (y_plane, uv_planes) = dst_yuv.split_at_mut(y_len);
    let (u_plane, v_plane) = uv_planes.split_at_mut(uv_len);
    let src_stride = (width as usize) * 4;

    let mut row = 0usize;
    while row < h {
        let src0 = &bgra[row * src_stride..row * src_stride + w * 4];
        let src1 = &bgra[(row + 1) * src_stride..(row + 1) * src_stride + w * 4];
        let (y0, y1) = y_plane[row * w..(row + 2) * w].split_at_mut(w);
        let u_row = &mut u_plane[(row / 2) * hw..(row / 2 + 1) * hw];
        let v_row = &mut v_plane[(row / 2) * hw..(row / 2 + 1) * hw];

        let mut col = 0usize;
        #[cfg(target_arch = "x86_64")]
        {
            use std::arch::x86_64::*;
            let zero = unsafe { _mm_setzero_si128() };
            while col + 8 <= w {
                unsafe {
                    let s0_a = _mm_loadu_si128(src0.as_ptr().add(col * 4) as *const __m128i);
                    let s0_b = _mm_loadu_si128(src0.as_ptr().add(col * 4 + 16) as *const __m128i);
                    let p0_01 = _mm_unpacklo_epi8(s0_a, zero);
                    let p0_23 = _mm_unpackhi_epi8(s0_a, zero);
                    let p0_45 = _mm_unpacklo_epi8(s0_b, zero);
                    let p0_67 = _mm_unpackhi_epi8(s0_b, zero);
                    let y0_vec = sse2_bgra_to_y8(p0_01, p0_23, p0_45, p0_67);
                    _mm_storel_epi64(y0.as_mut_ptr().add(col) as *mut __m128i, y0_vec);

                    let (u4, v4) = sse2_bgra_even4_to_uv(p0_01, p0_23, p0_45, p0_67);
                    std::ptr::write_unaligned(
                        u_row.as_mut_ptr().add(col / 2) as *mut i32,
                        _mm_cvtsi128_si32(u4),
                    );
                    std::ptr::write_unaligned(
                        v_row.as_mut_ptr().add(col / 2) as *mut i32,
                        _mm_cvtsi128_si32(v4),
                    );

                    let s1_a = _mm_loadu_si128(src1.as_ptr().add(col * 4) as *const __m128i);
                    let s1_b = _mm_loadu_si128(src1.as_ptr().add(col * 4 + 16) as *const __m128i);
                    let y1_vec = sse2_bgra_to_y8(
                        _mm_unpacklo_epi8(s1_a, zero),
                        _mm_unpackhi_epi8(s1_a, zero),
                        _mm_unpacklo_epi8(s1_b, zero),
                        _mm_unpackhi_epi8(s1_b, zero),
                    );
                    _mm_storel_epi64(y1.as_mut_ptr().add(col) as *mut __m128i, y1_vec);
                }
                col += 8;
            }
        }
        bgra_to_yuv_2x2_scalar::<false>(src0, src1, y0, y1, u_row, Some(v_row), col, w);
        row += 2;
    }

    Ok((w, h))
}

#[cfg(target_arch = "x86_64")]
#[inline]
unsafe fn sse2_store_8_yuv_pixels<const SWAP_RB: bool>(
    y8: std::arch::x86_64::__m128i,
    u8_vec: std::arch::x86_64::__m128i,
    v8_vec: std::arch::x86_64::__m128i,
    dst: *mut u8,
) {
    unsafe {
        use std::arch::x86_64::*;

        // Expand low/high 4 bytes into 4x i16 pairs matching the scalar BT.601 formula bit-for-bit:
        //   c128 = 298*(Y-16) + 128
        //   R = (c128 + 409*(V-128)) >> 8
        //   G = (c128 - 100*(U-128) - 208*(V-128)) >> 8
        //   B = (c128 + 516*(U-128)) >> 8
        let bias_y = _mm_set1_epi16(16);
        let bias_uv = _mm_set1_epi16(128);
        let k_y_128 = _mm_set1_epi32((1 << 16) | 298); // [298, 1] for _mm_madd_epi16
        let k_r_uv = _mm_set1_epi32(409 << 16); // [0, 409]
        let k_g_uv =
            _mm_set1_epi32(((-208i16 as u16 as u32) << 16 | (-100i16 as u16 as u32)) as i32);
        let k_b_uv = _mm_set1_epi32(516); // [516, 0]
        let const_128 = _mm_set1_epi16(128);
        let alpha = _mm_set1_epi8(-1i8); // 0xFF

        let y_s = _mm_sub_epi16(y8, bias_y);
        let u_s = _mm_sub_epi16(u8_vec, bias_uv);
        let v_s = _mm_sub_epi16(v8_vec, bias_uv);

        let y128_lo = _mm_unpacklo_epi16(y_s, const_128);
        let y128_hi = _mm_unpackhi_epi16(y_s, const_128);
        let c_lo = _mm_madd_epi16(y128_lo, k_y_128);
        let c_hi = _mm_madd_epi16(y128_hi, k_y_128);

        let uv_lo = _mm_unpacklo_epi16(u_s, v_s);
        let uv_hi = _mm_unpackhi_epi16(u_s, v_s);

        let r_lo = _mm_srai_epi32(_mm_add_epi32(c_lo, _mm_madd_epi16(uv_lo, k_r_uv)), 8);
        let r_hi = _mm_srai_epi32(_mm_add_epi32(c_hi, _mm_madd_epi16(uv_hi, k_r_uv)), 8);
        let g_lo = _mm_srai_epi32(_mm_add_epi32(c_lo, _mm_madd_epi16(uv_lo, k_g_uv)), 8);
        let g_hi = _mm_srai_epi32(_mm_add_epi32(c_hi, _mm_madd_epi16(uv_hi, k_g_uv)), 8);
        let b_lo = _mm_srai_epi32(_mm_add_epi32(c_lo, _mm_madd_epi16(uv_lo, k_b_uv)), 8);
        let b_hi = _mm_srai_epi32(_mm_add_epi32(c_hi, _mm_madd_epi16(uv_hi, k_b_uv)), 8);

        let r8 = _mm_packus_epi16(_mm_packs_epi32(r_lo, r_hi), _mm_setzero_si128());
        let g8 = _mm_packus_epi16(_mm_packs_epi32(g_lo, g_hi), _mm_setzero_si128());
        let b8 = _mm_packus_epi16(_mm_packs_epi32(b_lo, b_hi), _mm_setzero_si128());

        let (c0, c2) = if SWAP_RB { (r8, b8) } else { (b8, r8) };
        let c0g = _mm_unpacklo_epi8(c0, g8);
        let c2a = _mm_unpacklo_epi8(c2, alpha);
        let px0 = _mm_unpacklo_epi16(c0g, c2a);
        let px1 = _mm_unpackhi_epi16(c0g, c2a);
        _mm_storeu_si128(dst as *mut __m128i, px0);
        _mm_storeu_si128(dst.add(16) as *mut __m128i, px1);
    }
}

#[allow(clippy::too_many_arguments)]
fn i420_to_packed_scalar_row<const SWAP_RB: bool>(
    y_row: &[u8],
    u_row: &[u8],
    v_row: &[u8],
    start_col: usize,
    width: usize,
    out_row: &mut [u8],
) {
    for (col, &y_byte) in y_row.iter().enumerate().take(width).skip(start_col) {
        let uv_col = col / 2;
        let y = y_byte as i32 - 16;
        let u = u_row[uv_col] as i32 - 128;
        let v = v_row[uv_col] as i32 - 128;
        let c = 298 * y;
        let r = ((c + 409 * v + 128) >> 8).clamp(0, 255) as u8;
        let g = ((c - 100 * u - 208 * v + 128) >> 8).clamp(0, 255) as u8;
        let b = ((c + 516 * u + 128) >> 8).clamp(0, 255) as u8;
        let idx = col * 4;
        if SWAP_RB {
            out_row[idx] = r;
            out_row[idx + 1] = g;
            out_row[idx + 2] = b;
        } else {
            out_row[idx] = b;
            out_row[idx + 1] = g;
            out_row[idx + 2] = r;
        }
        out_row[idx + 3] = 255;
    }
}

#[allow(clippy::too_many_arguments)]
fn i420_to_packed<const SWAP_RB: bool>(
    y_plane: &[u8],
    u_plane: &[u8],
    v_plane: &[u8],
    y_stride: usize,
    u_stride: usize,
    v_stride: usize,
    width: usize,
    height: usize,
    dst: &mut Vec<u8>,
) {
    dst.resize(width * height * 4, 255);
    for row in 0..height {
        let y_row = &y_plane[row * y_stride..row * y_stride + width];
        let uv_row = row / 2;
        let u_row = &u_plane[uv_row * u_stride..uv_row * u_stride + width.div_ceil(2)];
        let v_row = &v_plane[uv_row * v_stride..uv_row * v_stride + width.div_ceil(2)];
        let out_row = &mut dst[row * width * 4..(row + 1) * width * 4];
        let mut col = 0usize;
        #[cfg(target_arch = "x86_64")]
        {
            use std::arch::x86_64::*;
            let zero = unsafe { _mm_setzero_si128() };
            while col + 8 <= width {
                unsafe {
                    let y_raw = _mm_loadl_epi64(y_row.as_ptr().add(col) as *const __m128i);
                    let u4 = _mm_cvtsi32_si128(std::ptr::read_unaligned(
                        u_row.as_ptr().add(col / 2) as *const i32,
                    ));
                    let v4 = _mm_cvtsi32_si128(std::ptr::read_unaligned(
                        v_row.as_ptr().add(col / 2) as *const i32,
                    ));
                    let y8 = _mm_unpacklo_epi8(y_raw, zero);
                    let u8_vec = _mm_unpacklo_epi8(_mm_unpacklo_epi8(u4, u4), zero);
                    let v8_vec = _mm_unpacklo_epi8(_mm_unpacklo_epi8(v4, v4), zero);
                    sse2_store_8_yuv_pixels::<SWAP_RB>(
                        y8,
                        u8_vec,
                        v8_vec,
                        out_row.as_mut_ptr().add(col * 4),
                    );
                }
                col += 8;
            }
        }
        i420_to_packed_scalar_row::<SWAP_RB>(y_row, u_row, v_row, col, width, out_row);
    }
}

/// Converts planar I420 (with arbitrary strides) to packed 32-bit BGRA.
#[allow(clippy::too_many_arguments)]
pub fn i420_to_bgra(
    y_plane: &[u8],
    u_plane: &[u8],
    v_plane: &[u8],
    y_stride: usize,
    u_stride: usize,
    v_stride: usize,
    width: usize,
    height: usize,
    dst_bgra: &mut Vec<u8>,
) {
    i420_to_packed::<false>(
        y_plane, u_plane, v_plane, y_stride, u_stride, v_stride, width, height, dst_bgra,
    );
}

/// Converts planar I420 (with arbitrary strides) directly to packed 32-bit RGBA.
#[allow(clippy::too_many_arguments)]
pub fn i420_to_rgba(
    y_plane: &[u8],
    u_plane: &[u8],
    v_plane: &[u8],
    y_stride: usize,
    u_stride: usize,
    v_stride: usize,
    width: usize,
    height: usize,
    dst_rgba: &mut Vec<u8>,
) {
    i420_to_packed::<true>(
        y_plane, u_plane, v_plane, y_stride, u_stride, v_stride, width, height, dst_rgba,
    );
}

fn nv12_to_packed_scalar_row<const SWAP_RB: bool>(
    y_row: &[u8],
    uv_row: &[u8],
    start_col: usize,
    width: usize,
    out_row: &mut [u8],
) {
    for (col, &y_byte) in y_row.iter().enumerate().take(width).skip(start_col) {
        let y = y_byte as i32 - 16;
        let uv_idx = col & !1;
        let (u, v) = if uv_idx + 1 < uv_row.len() {
            (uv_row[uv_idx] as i32 - 128, uv_row[uv_idx + 1] as i32 - 128)
        } else {
            (0, 0)
        };
        let c = 298 * y;
        let r = ((c + 409 * v + 128) >> 8).clamp(0, 255) as u8;
        let g = ((c - 100 * u - 208 * v + 128) >> 8).clamp(0, 255) as u8;
        let b = ((c + 516 * u + 128) >> 8).clamp(0, 255) as u8;
        let out = col * 4;
        if SWAP_RB {
            out_row[out] = r;
            out_row[out + 1] = g;
            out_row[out + 2] = b;
        } else {
            out_row[out] = b;
            out_row[out + 1] = g;
            out_row[out + 2] = r;
        }
        out_row[out + 3] = 255;
    }
}

fn nv12_to_packed<const SWAP_RB: bool>(
    y_plane: &[u8],
    uv_plane: &[u8],
    y_stride: usize,
    uv_stride: usize,
    width: usize,
    height: usize,
    dst: &mut Vec<u8>,
) -> Result<(), CodecError> {
    if width == 0 || height == 0 {
        return Err(CodecError::InvalidDimensions(width as u32, height as u32));
    }
    let need_y = (height - 1) * y_stride + width;
    let uv_rows = height.div_ceil(2);
    let uv_cols = width & !1;
    let need_uv = if uv_rows > 0 && uv_cols >= 2 {
        (uv_rows - 1) * uv_stride + uv_cols
    } else {
        0
    };
    if y_plane.len() < need_y {
        return Err(CodecError::BufferTooSmall {
            got: y_plane.len(),
            expected: need_y,
        });
    }
    if uv_plane.len() < need_uv {
        return Err(CodecError::BufferTooSmall {
            got: uv_plane.len(),
            expected: need_uv,
        });
    }
    dst.resize(width * height * 4, 255);
    for row in 0..height {
        let y_row = &y_plane[row * y_stride..row * y_stride + width];
        let uv_start = (row / 2) * uv_stride;
        let uv_end = (uv_start + uv_cols).min(uv_plane.len());
        let uv_row = &uv_plane[uv_start..uv_end];
        let out_row = &mut dst[row * width * 4..(row + 1) * width * 4];
        let mut col = 0usize;
        #[cfg(target_arch = "x86_64")]
        {
            use std::arch::x86_64::*;
            let zero = unsafe { _mm_setzero_si128() };
            let mask_u = unsafe { _mm_set1_epi16(0x00FF) };
            // Require full 8 UV bytes (4 chroma pairs) for 8 pixels.
            while col + 8 <= width && col + 8 <= uv_row.len() {
                unsafe {
                    let y_raw = _mm_loadl_epi64(y_row.as_ptr().add(col) as *const __m128i);
                    let uv_raw = _mm_loadl_epi64(uv_row.as_ptr().add(col) as *const __m128i);
                    // uv_raw holds [u0, v0, u1, v1, u2, v2, u3, v3] -> 4x u16 pairs.
                    let u4 = _mm_and_si128(uv_raw, mask_u);
                    let v4 = _mm_srli_epi16(uv_raw, 8);
                    let y8 = _mm_unpacklo_epi8(y_raw, zero);
                    // Duplicate each chroma sample horizontally for the 2x1 pixel pair.
                    let u8_vec = _mm_unpacklo_epi16(u4, u4);
                    let v8_vec = _mm_unpacklo_epi16(v4, v4);
                    sse2_store_8_yuv_pixels::<SWAP_RB>(
                        y8,
                        u8_vec,
                        v8_vec,
                        out_row.as_mut_ptr().add(col * 4),
                    );
                }
                col += 8;
            }
        }
        nv12_to_packed_scalar_row::<SWAP_RB>(y_row, uv_row, col, width, out_row);
    }
    Ok(())
}

/// Converts semi-planar NV12 (`Y` plane + interleaved `UV` plane, arbitrary row
/// strides and padded coded height) into packed 32-bit BGRA for visible `width x height`.
pub fn nv12_to_bgra(
    y_plane: &[u8],
    uv_plane: &[u8],
    y_stride: usize,
    uv_stride: usize,
    width: usize,
    height: usize,
    dst_bgra: &mut Vec<u8>,
) -> Result<(), CodecError> {
    nv12_to_packed::<false>(
        y_plane, uv_plane, y_stride, uv_stride, width, height, dst_bgra,
    )
}

/// Converts semi-planar NV12 directly into packed 32-bit RGBA without a separate
/// BGRA->RGBA channel swap pass (used by `bvdkkh-bridge` for Flutter `ui.Image`).
pub fn nv12_to_rgba(
    y_plane: &[u8],
    uv_plane: &[u8],
    y_stride: usize,
    uv_stride: usize,
    width: usize,
    height: usize,
    dst_rgba: &mut Vec<u8>,
) -> Result<(), CodecError> {
    nv12_to_packed::<true>(
        y_plane, uv_plane, y_stride, uv_stride, width, height, dst_rgba,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scale_bgra_max_width_downscales_and_keeps_even_dims() {
        let src = vec![120u8; 1920 * 1080 * 4];
        let mut dst = Vec::new();
        assert_eq!(
            scale_bgra_max_width(&src, 1920, 1080, 0, &mut dst).unwrap(),
            None
        );
        assert_eq!(
            scale_bgra_max_width(&src, 1920, 1080, 1920, &mut dst).unwrap(),
            None
        );
        let scaled = scale_bgra_max_width(&src, 1920, 1080, 960, &mut dst).unwrap();
        assert_eq!(scaled, Some((960, 540)));
        assert_eq!(dst.len(), 960 * 540 * 4);
        assert_eq!(dst[0], 120);
        assert_eq!(dst[3], 255);
    }

    #[test]
    fn nv12_and_i420_simd_match_scalar_bit_exact_including_odd_padded_dims() {
        let w = 37usize;
        let h = 19usize;
        let y_stride = 64usize;
        let uv_stride = 64usize;
        let mut y = vec![0u8; y_stride * h];
        let mut uv = vec![0u8; uv_stride * h.div_ceil(2)];
        let mut u = vec![0u8; (uv_stride / 2) * h.div_ceil(2)];
        let mut v = vec![0u8; (uv_stride / 2) * h.div_ceil(2)];
        for r in 0..h {
            for c in 0..w {
                y[r * y_stride + c] = ((r * 13 + c * 7) & 0xFF) as u8;
            }
        }
        for r in 0..h.div_ceil(2) {
            for c in 0..w.div_ceil(2) {
                let uval = if c < (w & !1) / 2 {
                    ((r * 29 + c * 17 + 15) & 0xFF) as u8
                } else {
                    128
                };
                let vval = if c < (w & !1) / 2 {
                    ((r * 41 + c * 23 + 90) & 0xFF) as u8
                } else {
                    128
                };
                if c < (w & !1) / 2 {
                    uv[r * uv_stride + c * 2] = uval;
                    uv[r * uv_stride + c * 2 + 1] = vval;
                }
                u[r * (uv_stride / 2) + c] = uval;
                v[r * (uv_stride / 2) + c] = vval;
            }
        }

        let mut simd_bgra = Vec::new();
        let mut simd_rgba = Vec::new();
        nv12_to_bgra(&y, &uv, y_stride, uv_stride, w, h, &mut simd_bgra).unwrap();
        nv12_to_rgba(&y, &uv, y_stride, uv_stride, w, h, &mut simd_rgba).unwrap();

        let mut ref_bgra = vec![255u8; w * h * 4];
        let mut ref_rgba = vec![255u8; w * h * 4];
        for r in 0..h {
            let y_row = &y[r * y_stride..r * y_stride + w];
            let uv_s = (r / 2) * uv_stride;
            let uv_row = &uv[uv_s..uv_s + (w & !1)];
            nv12_to_packed_scalar_row::<false>(
                y_row,
                uv_row,
                0,
                w,
                &mut ref_bgra[r * w * 4..(r + 1) * w * 4],
            );
            nv12_to_packed_scalar_row::<true>(
                y_row,
                uv_row,
                0,
                w,
                &mut ref_rgba[r * w * 4..(r + 1) * w * 4],
            );
        }
        assert_eq!(
            simd_bgra, ref_bgra,
            "NV12->BGRA SSE2 must match scalar bit-for-bit"
        );
        assert_eq!(
            simd_rgba, ref_rgba,
            "NV12->RGBA SSE2 must match scalar bit-for-bit"
        );

        let mut i420_bgra = Vec::new();
        let mut i420_rgba = Vec::new();
        i420_to_bgra(
            &y,
            &u,
            &v,
            y_stride,
            uv_stride / 2,
            uv_stride / 2,
            w,
            h,
            &mut i420_bgra,
        );
        i420_to_rgba(
            &y,
            &u,
            &v,
            y_stride,
            uv_stride / 2,
            uv_stride / 2,
            w,
            h,
            &mut i420_rgba,
        );
        assert_eq!(
            i420_bgra, ref_bgra,
            "I420->BGRA SSE2 must match scalar bit-for-bit"
        );
        assert_eq!(
            i420_rgba, ref_rgba,
            "I420->RGBA SSE2 must match scalar bit-for-bit"
        );
    }

    #[test]
    fn bgra_to_nv12_and_i420_simd_match_scalar_bit_exact() {
        // Width 38 (clamped even) tests 4 full 8px SSE2 blocks + 6px scalar tail.
        let w = 39u32;
        let h = 19u32;
        let mut bgra = vec![0u8; (w * h * 4) as usize];
        for i in 0..bgra.len() / 4 {
            bgra[i * 4] = ((i * 5 + 3) & 0xFF) as u8;
            bgra[i * 4 + 1] = ((i * 9 + 77) & 0xFF) as u8;
            bgra[i * 4 + 2] = ((i * 13 + 211) & 0xFF) as u8;
            bgra[i * 4 + 3] = 255;
        }
        let mut nv12 = Vec::new();
        let mut i420 = Vec::new();
        let (ew, eh) = bgra_to_nv12(&bgra, w, h, &mut nv12).unwrap();
        assert_eq!((ew, eh), (38, 18));
        bgra_to_i420(&bgra, w, h, &mut i420).unwrap();

        let y_len = ew * eh;
        let uv_len = y_len / 4;
        let mut ref_nv12 = vec![0u8; y_len + y_len / 2];
        let (ref_y, ref_uv) = ref_nv12.split_at_mut(y_len);
        let src_stride = w as usize * 4;
        let mut row = 0usize;
        while row < eh {
            let src0 = &bgra[row * src_stride..row * src_stride + ew * 4];
            let src1 = &bgra[(row + 1) * src_stride..(row + 1) * src_stride + ew * 4];
            let (y0, y1) = ref_y[row * ew..(row + 2) * ew].split_at_mut(ew);
            let uv_row = &mut ref_uv[(row / 2) * ew..(row / 2 + 1) * ew];
            bgra_to_yuv_2x2_scalar::<true>(src0, src1, y0, y1, uv_row, None, 0, ew);
            row += 2;
        }
        assert_eq!(
            nv12, ref_nv12,
            "BGRA->NV12 SSE2 must match scalar bit-for-bit"
        );
        assert_eq!(&nv12[..y_len], &i420[..y_len]);
        for i in 0..uv_len {
            assert_eq!(nv12[y_len + i * 2], i420[y_len + i]);
            assert_eq!(nv12[y_len + i * 2 + 1], i420[y_len + uv_len + i]);
        }
    }

    #[test]
    #[ignore = "1080p color conversion microbenchmark"]
    fn bench_color_1080p() {
        use std::time::Instant;
        let w = 1920usize;
        let h = 1080usize;
        let y = vec![140u8; w * h];
        let uv = vec![120u8; w * h / 2];
        let bgra = vec![128u8; w * h * 4];
        let mut dst = Vec::new();
        let mut nv12 = Vec::new();
        const ITERS: u32 = 60;

        nv12_to_rgba(&y, &uv, w, w, w, h, &mut dst).unwrap();
        let t0 = Instant::now();
        for _ in 0..ITERS {
            nv12_to_rgba(&y, &uv, w, w, w, h, &mut dst).unwrap();
            std::hint::black_box(&dst[0]);
        }
        let sse_dec_ms = t0.elapsed().as_secs_f64() * 1000.0 / ITERS as f64;

        let t1 = Instant::now();
        for _ in 0..ITERS {
            for r in 0..h {
                let y_row = &y[r * w..(r + 1) * w];
                let uv_row = &uv[(r / 2) * w..(r / 2 + 1) * w];
                nv12_to_packed_scalar_row::<true>(
                    y_row,
                    uv_row,
                    0,
                    w,
                    &mut dst[r * w * 4..(r + 1) * w * 4],
                );
            }
            std::hint::black_box(&dst[0]);
        }
        let scalar_dec_ms = t1.elapsed().as_secs_f64() * 1000.0 / ITERS as f64;

        bgra_to_nv12(&bgra, w as u32, h as u32, &mut nv12).unwrap();
        let t2 = Instant::now();
        for _ in 0..ITERS {
            bgra_to_nv12(&bgra, w as u32, h as u32, &mut nv12).unwrap();
            std::hint::black_box(&nv12[0]);
        }
        let sse_enc_ms = t2.elapsed().as_secs_f64() * 1000.0 / ITERS as f64;

        let y_len = w * h;
        let t3 = Instant::now();
        for _ in 0..ITERS {
            let (ry, ruv) = nv12.split_at_mut(y_len);
            let mut row = 0usize;
            while row < h {
                let src0 = &bgra[row * w * 4..(row + 1) * w * 4];
                let src1 = &bgra[(row + 1) * w * 4..(row + 2) * w * 4];
                let (y0, y1) = ry[row * w..(row + 2) * w].split_at_mut(w);
                let uv_row = &mut ruv[(row / 2) * w..(row / 2 + 1) * w];
                bgra_to_yuv_2x2_scalar::<true>(src0, src1, y0, y1, uv_row, None, 0, w);
                row += 2;
            }
            std::hint::black_box(&nv12[0]);
        }
        let scalar_enc_ms = t3.elapsed().as_secs_f64() * 1000.0 / ITERS as f64;

        println!(
            "BENCH 1080p ({ITERS} frames): nv12_to_rgba scalar={scalar_dec_ms:.2}ms vs SSE2={sse_dec_ms:.2}ms ({:.2}x) | bgra_to_nv12 2x2_scalar={scalar_enc_ms:.2}ms vs SSE2={sse_enc_ms:.2}ms ({:.2}x)",
            scalar_dec_ms / sse_dec_ms,
            scalar_enc_ms / sse_enc_ms
        );
    }
}
