//! Bounded PNG previews. Only the two source scanlines surrounding the destination
//! pixel centers are retained. Pixels are returned as unpremultiplied RGBA8.
use godot::prelude::*;
use png::{BitDepth, ColorType, Decoder, Limits};
use std::fs::File;
use std::io::{self, BufRead, BufReader, Read, Seek, SeekFrom};

#[derive(GodotClass)]
#[class(init, internal, singleton)]
struct GfPngPreviewBackend {}

#[godot_api]
impl GfPngPreviewBackend {
    #[func]
    fn protocol_version(&self) -> i64 {
        1
    }

    #[func]
    fn decode(&self, path: GString, edge: i64, file_limit: i64, pixel_limit: i64) -> VarArray {
        let result = (|| {
            let file = File::open(path.to_string()).map_err(|_| "io")?;
            let size = file.metadata().map_err(|_| "io")?.len();
            if !(1..=4096).contains(&edge) || size > file_limit.max(0) as u64 {
                return Err("budget");
            }
            decode_rows(
                BufReader::new(BoundedFile {
                    file,
                    size,
                    offset: 0,
                }),
                edge as usize,
                pixel_limit.max(0) as u64,
            )
        })();
        match result {
            Ok((source, target, bytes)) => varray![
                &"ok".to_variant(),
                &source.to_variant(),
                &target.to_variant(),
                &PackedByteArray::from(bytes.as_slice()).to_variant()
            ],
            Err(reason) => varray![&reason.to_variant()],
        }
    }
}

// The decoder may seek and skip ancillary chunks. Keep a growing file bounded to
// its admitted physical extent, including reads after a backwards seek.
struct BoundedFile {
    file: File,
    size: u64,
    offset: u64,
}

impl Read for BoundedFile {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let available = self.size.saturating_sub(self.offset).min(buf.len() as u64) as usize;
        let count = self.file.read(&mut buf[..available])?;
        self.offset += count as u64;
        Ok(count)
    }
}
impl Seek for BoundedFile {
    fn seek(&mut self, pos: SeekFrom) -> io::Result<u64> {
        let next = match pos {
            SeekFrom::Start(n) => Some(n),
            SeekFrom::End(n) => self.size.checked_add_signed(n),
            SeekFrom::Current(n) => self.offset.checked_add_signed(n),
        }
        .filter(|n| *n <= self.size)
        .ok_or(io::ErrorKind::InvalidInput)?;
        self.offset = self.file.seek(SeekFrom::Start(next))?;
        Ok(self.offset)
    }
}

fn axis(index: usize, source: usize, target: usize) -> (usize, usize, u32) {
    let center = (((2 * index + 1) as u64 * source as u64 * 128) / target as u64) as usize;
    let pos = center.saturating_sub(128);
    (
        pos / 256,
        (pos / 256 + 1).min(source - 1),
        (pos % 256) as u32,
    )
}

fn decode_rows<R: BufRead + Seek>(
    input: R,
    edge: usize,
    pixel_limit: u64,
) -> Result<(Vector2i, Vector2i, Vec<u8>), &'static str> {
    let mut decoder = Decoder::new_with_limits(input, Limits { bytes: 8 << 20 });
    decoder.set_ignore_text_chunk(true);
    decoder.set_ignore_iccp_chunk(true);
    let mut reader = decoder.read_info().map_err(|_| "invalid")?;
    let info = reader.info();
    let (w, h) = (info.width as usize, info.height as usize);
    if w == 0 || h == 0 || w > 65536 || h > 65536 || w as u64 * h as u64 > pixel_limit {
        return Err("budget");
    }
    if info.interlaced
        || info.bit_depth != BitDepth::Eight
        || info.trns.is_some()
        || info.animation_control.is_some()
    {
        return Err("unsupported");
    }
    let stride = match info.color_type {
        ColorType::Rgb => 3,
        ColorType::Rgba => 4,
        _ => return Err("unsupported"),
    };
    let major = w.max(h);
    let bounded = major.min(edge);
    let dimension = |n: usize| ((n * bounded + major / 2) / major).max(1);
    let (tw, th) = (dimension(w), dimension(h));
    let mut pixels = vec![0; tw * th * 4];
    let mut previous = Vec::with_capacity(w * stride);
    let mut y = 0;
    let columns: Vec<_> = (0..tw).map(|x| axis(x, w, tw)).collect();
    for row_index in 0..h {
        let row = reader.next_row().map_err(|_| "invalid")?.ok_or("invalid")?;
        let current = row.data();
        if current.len() != w * stride {
            return Err("invalid");
        }
        while y < th {
            let (up, down, fy) = axis(y, h, th);
            if down != row_index {
                break;
            }
            let top = if up == down {
                current
            } else {
                previous.as_slice()
            };
            for (x, &(left, right, fx)) in columns.iter().enumerate() {
                let dst = (y * tw + x) * 4;
                pixels[dst + 3] = 255;
                for channel in 0..stride {
                    let blend = |r: &[u8]| {
                        u32::from(r[left * stride + channel]) * (256 - fx)
                            + u32::from(r[right * stride + channel]) * fx
                    };
                    pixels[dst + channel] =
                        ((blend(top) * (256 - fy) + blend(current) * fy) >> 16) as u8;
                }
            }
            y += 1;
        }
        previous.clear();
        previous.extend_from_slice(current);
    }
    reader.finish().map_err(|_| "invalid")?;
    if y != th {
        return Err("invalid");
    }
    Ok((
        Vector2i::new(w as i32, h as i32),
        Vector2i::new(tw as i32, th as i32),
        pixels,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn matches_bilinear_gray_and_alpha_without_full_frame() {
        let mut file = Vec::new();
        {
            let mut encoder = png::Encoder::new(&mut file, 2, 2);
            encoder.set_color(ColorType::Rgba);
            encoder.set_depth(BitDepth::Eight);
            let mut writer = encoder.write_header().unwrap();
            writer
                .write_image_data(&[
                    0, 10, 20, 255, 100, 20, 30, 0, 80, 30, 40, 0, 40, 40, 50, 255,
                ])
                .unwrap();
        }
        let (source, size, pixels) = decode_rows(Cursor::new(&file), 1, 4).unwrap();
        assert_eq!(source, Vector2i::new(2, 2));
        assert_eq!(size, Vector2i::new(1, 1));
        assert_eq!(pixels, [55, 25, 35, 127]);
        assert_eq!(decode_rows(Cursor::new(&file), 1, 3).unwrap_err(), "budget");
        file.truncate(file.len() / 2);
        assert!(decode_rows(Cursor::new(&file), 1, 4).is_err());
    }
}
