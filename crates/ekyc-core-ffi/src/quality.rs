//! Pure-Rust local frame quality metrics matching `ekyc-imaging` and `@ekyc/web-sdk`.

use crate::types::{FfiQualityError, FfiQualityMetrics};

/// Threshold above which Rec. 601 luminance is considered saturated glare.
const GLARE_LUMA_THRESHOLD: f32 = 250.0;

/// Compute blur (3x3 Laplacian variance), glare ratio, and mean Rec. 601 luminance.
///
/// Supports RGB (`channels == 3`) and RGBA (`channels == 4`, alpha ignored) row-major buffers.
pub fn compute_quality_metrics_slice(
    pixels: &[u8],
    width: u32,
    height: u32,
    channels: u8,
) -> Result<FfiQualityMetrics, FfiQualityError> {
    if width == 0 || height == 0 {
        return Err(FfiQualityError::InvalidDimensions { width, height });
    }
    if channels != 3 && channels != 4 {
        return Err(FfiQualityError::InvalidChannels { channels });
    }

    let w = width as usize;
    let h = height as usize;
    let ch = usize::from(channels);
    let total_pixels = w
        .checked_mul(h)
        .ok_or(FfiQualityError::InvalidDimensions { width, height })?;
    let expected_len = total_pixels
        .checked_mul(ch)
        .ok_or(FfiQualityError::BufferTooSmall {
            expected: u64::MAX,
            actual: pixels.len() as u64,
        })?;
    if pixels.len() < expected_len {
        return Err(FfiQualityError::BufferTooSmall {
            expected: expected_len as u64,
            actual: pixels.len() as u64,
        });
    }

    let mut luma = Vec::with_capacity(total_pixels);
    let mut luma_sum = 0.0_f64;
    let mut glare_count = 0_usize;

    for px in pixels[..expected_len].chunks_exact(ch) {
        let y = 0.299_f32 * f32::from(px[0])
            + 0.587_f32 * f32::from(px[1])
            + 0.114_f32 * f32::from(px[2]);
        luma.push(y);
        luma_sum += f64::from(y);
        if y >= GLARE_LUMA_THRESHOLD {
            glare_count += 1;
        }
    }

    let mean_luminance = (luma_sum / total_pixels as f64) as f32;
    let glare_ratio = (glare_count as f64 / total_pixels as f64) as f32;

    if w < 3 || h < 3 {
        return Ok(FfiQualityMetrics {
            blur_laplacian_var: 0.0,
            glare_ratio,
            mean_luminance,
        });
    }

    let interior_count = (w - 2) * (h - 2);
    let mut lap_responses = Vec::with_capacity(interior_count);
    let mut lap_sum = 0.0_f64;

    for row in 1..(h - 1) {
        let row_above = (row - 1) * w;
        let row_cur = row * w;
        let row_below = (row + 1) * w;
        for col in 1..(w - 1) {
            let center = f64::from(luma[row_cur + col]);
            let up = f64::from(luma[row_above + col]);
            let down = f64::from(luma[row_below + col]);
            let left = f64::from(luma[row_cur + col - 1]);
            let right = f64::from(luma[row_cur + col + 1]);
            let resp = up + down + left + right - 4.0 * center;
            lap_responses.push(resp);
            lap_sum += resp;
        }
    }

    let lap_mean = lap_sum / interior_count as f64;
    let lap_var = lap_responses
        .iter()
        .map(|&v| {
            let d = v - lap_mean;
            d * d
        })
        .sum::<f64>()
        / interior_count as f64;

    Ok(FfiQualityMetrics {
        blur_laplacian_var: lap_var as f32,
        glare_ratio,
        mean_luminance,
    })
}
