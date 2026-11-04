//! A perceptual fingerprint of a screen capture, and when a reading of an
//! earlier capture may be reused for a new one.
//!
//! Shared by macOS (`CaptureSignature.swift`) and Windows
//! (`CaptureSignature.cs`). The platforms reduce the image to a grey grid with
//! their own imaging APIs; everything after that lives here.
//!
//! # Why a difference hash
//!
//! Hashing the JPEG bytes hashed redraw noise: capturing an untouched window
//! twice gave two hashes and two billed vision requests, because the caret
//! blinks. Quantising before hashing flips on boundaries. A difference hash
//! compares each grid cell with its right-hand neighbour, so it encodes
//! gradients rather than levels, and two captures match when only a few bits
//! differ.
//!
//! # Why a reading also expires
//!
//! A hash cannot see one figure in a table changing; similarity alone would
//! show a reading of numbers no longer on screen. So a reading is reused only
//! within a short window, which covers a double-press or a re-capture.

/// Grid columns: 17 gives 16 comparisons per row. 9×8 was tried first, and two
/// documents with quite different line lengths hashed the same.
pub const GRID_WIDTH: u32 = 17;
/// Grid rows.
pub const GRID_HEIGHT: u32 = 16;
/// Intermediate size the capture is reduced to before the grid, so a 2560 px
/// capture is area-averaged rather than aliased.
pub const THUMBNAIL_MAX_PIXEL_SIZE: u32 = 128;
/// How many of the 256 bits may differ and still count as the same screen.
/// Picked from measurement; the platform tests pin both sides of the gap.
pub const MATCH_THRESHOLD: u32 = 4;
/// Longest a reading may be reused, in seconds.
pub const READING_MAX_AGE_S: f64 = 90.0;
/// Most readings a platform cache keeps.
pub const READING_LIMIT: u32 = 24;

/// The sizes a platform needs to draw the grey grid.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct CaptureGrid {
    pub width: u32,
    pub height: u32,
    pub thumbnail_max_pixel_size: u32,
}

/// The grid the hash is computed over.
#[uniffi::export]
pub fn capture_grid() -> CaptureGrid {
    CaptureGrid { width: GRID_WIDTH, height: GRID_HEIGHT, thumbnail_max_pixel_size: THUMBNAIL_MAX_PIXEL_SIZE }
}

/// How many of the 256 bits may differ and still count as the same screen.
#[uniffi::export]
pub fn capture_signature_match_threshold() -> u32 {
    MATCH_THRESHOLD
}

/// Most readings a platform cache keeps.
#[uniffi::export]
pub fn capture_reading_limit() -> u32 {
    READING_LIMIT
}

/// Longest a reading may be reused, in seconds.
#[uniffi::export]
pub fn capture_reading_max_age_s() -> f64 {
    READING_MAX_AGE_S
}

/// Difference-hash bits of a row-major grey grid, packed most significant bit
/// first into 64-bit words, or None when the grid is not
/// `GRID_WIDTH` × `GRID_HEIGHT` samples.
#[uniffi::export]
pub fn capture_signature_words(gray_grid: Vec<u8>) -> Option<Vec<u64>> {
    let (width, height) = (GRID_WIDTH as usize, GRID_HEIGHT as usize);
    if gray_grid.len() != width * height {
        return None;
    }
    let mut words = Vec::new();
    let (mut current, mut filled) = (0u64, 0u32);
    for row in gray_grid.chunks_exact(width) {
        for pair in row.windows(2) {
            current = (current << 1) | u64::from(pair[0] > pair[1]);
            filled += 1;
            if filled == 64 {
                words.push(current);
                (current, filled) = (0, 0);
            }
        }
    }
    if filled > 0 {
        words.push(current << (64 - filled));
    }
    Some(words)
}

/// Number of bits that differ between two fingerprints.
#[uniffi::export]
pub fn capture_signature_distance(lhs: Vec<u64>, rhs: Vec<u64>) -> u32 {
    lhs.iter().zip(&rhs).map(|(a, b)| (a ^ b).count_ones()).sum()
}

/// Whether both captures show the same screen, allowing for redraw noise.
#[uniffi::export]
pub fn capture_signatures_match(lhs: Vec<u64>, rhs: Vec<u64>) -> bool {
    capture_signature_distance(lhs, rhs) <= MATCH_THRESHOLD
}

/// A stored reading's fingerprint and when it was read (seconds on the
/// caller's clock).
#[derive(Debug, Clone, uniffi::Record)]
pub struct CaptureReadingStamp {
    pub words: Vec<u64>,
    pub read_at_s: f64,
}

/// Which stored reading to reuse for a new capture: the newest one that shows
/// the same screen and was read no more than `READING_MAX_AGE_S` ago (and not
/// in the future), or None. Newest first, so a screen that changed and changed
/// back reuses its latest reading.
#[uniffi::export]
pub fn capture_reading_index(stored: Vec<CaptureReadingStamp>, incoming: Vec<u64>, now_s: f64) -> Option<u32> {
    stored
        .iter()
        .rposition(|entry| {
            let age = now_s - entry.read_at_s;
            (0.0..=READING_MAX_AGE_S).contains(&age)
                && capture_signature_distance(entry.words.clone(), incoming.clone()) <= MATCH_THRESHOLD
        })
        .map(|index| index as u32)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn grid(cell: impl Fn(usize, usize) -> u8) -> Vec<u8> {
        (0..GRID_HEIGHT as usize)
            .flat_map(|row| (0..GRID_WIDTH as usize).map(move |column| (row, column)))
            .map(|(row, column)| cell(row, column))
            .collect()
    }

    #[test]
    fn a_grid_hashes_to_256_bits_in_four_words() {
        let words = capture_signature_words(grid(|_, c| c as u8)).unwrap();
        assert_eq!(words.len(), 4);
        // Ascending left to right: no cell is brighter than its right neighbour.
        assert!(words.iter().all(|w| *w == 0));
        let descending = capture_signature_words(grid(|_, c| 255 - c as u8)).unwrap();
        assert_eq!(descending.iter().map(|w| w.count_ones()).sum::<u32>(), 256);
        assert_eq!(capture_signature_distance(words, descending), 256);
    }

    #[test]
    fn bits_are_packed_most_significant_first() {
        // Only the very first comparison (row 0, columns 0/1) is a drop.
        let words = capture_signature_words(grid(|r, c| if r == 0 && c == 0 { 9 } else { 0 })).unwrap();
        assert_eq!(words[0], 1u64 << 63);
    }

    #[test]
    fn a_wrong_sized_grid_has_no_signature() {
        assert!(capture_signature_words(vec![0; 10]).is_none());
        assert!(capture_signature_words(vec![]).is_none());
    }

    #[test]
    fn match_allows_a_few_flipped_bits_and_no_more() {
        let base = vec![0u64; 4];
        let mut near = base.clone();
        near[2] = 0b1111;
        assert!(capture_signatures_match(base.clone(), near));
        let mut far = base.clone();
        far[2] = 0b11111;
        assert!(!capture_signatures_match(base, far));
    }

    #[test]
    fn reuses_the_newest_recent_matching_reading_only() {
        let a = vec![0u64; 4];
        let b = vec![u64::MAX; 4];
        let stamp = |words: &Vec<u64>, at| CaptureReadingStamp { words: words.clone(), read_at_s: at };
        let stored = vec![stamp(&a, 0.0), stamp(&b, 5.0), stamp(&a, 10.0)];
        assert_eq!(capture_reading_index(stored.clone(), a.clone(), 20.0), Some(2));
        assert_eq!(capture_reading_index(stored.clone(), b.clone(), 20.0), Some(1));
        // Inside and outside the freshness window, measured from the newest match.
        assert_eq!(capture_reading_index(stored.clone(), a.clone(), 10.0 + READING_MAX_AGE_S), Some(2));
        assert_eq!(capture_reading_index(stored.clone(), a.clone(), 10.0 + READING_MAX_AGE_S + 1.0), None);
        // A reading stamped after "now" (a clock change) is not trusted.
        assert_eq!(capture_reading_index(vec![stamp(&a, 30.0)], a, 20.0), None);
        assert_eq!(capture_reading_index(vec![], b, 0.0), None);
    }
}
