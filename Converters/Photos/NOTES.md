# Photos

- **JPG, PNG**: other picture types at full size (JPG quality 0.92). HEIC to JPG is the main use.
- **Small JPG, Small HEIC, Small WebP**: lower quality, and at most 4000 pixels on the longer side. Saved as "name compressed".
- **Size limit**: fits a photo under a number of bytes, first by quality, then by pixels. JPG, HEIC and WebP keep their type;
  others become JPG, or WebP if they are transparent.
- **Cut out**: the subject on a transparent background, as PNG at full size. macOS finds the subject (Vision); without a clear one it says so.
- **No location**: removes GPS and place names. JPG and HEIC keep exactly the same picture data; PNG and TIFF are written again without loss.
  A WebP also loses its date and camera. The result is read again and refused if any location is left. AVIF, BMP and GIF aren't offered.
- **Text**: the text in a photo or screenshot, line by line (Vision).

Choices and limits:
- macOS's own "leave out GPS" switch (`kCGImageMetadataShouldExcludeGPS`) must not be used: it does nothing for HEIC, PNG and TIFF, and
  removes a JPG's date and rotation too.
- Date, camera and place are kept. The picture is turned upright, so no program shows it sideways.
- JPG has no transparency: it becomes white. Animated pictures give their first frame, so GIFs aren't offered the small versions.
- Live Photos, depth and HDR brightness are lost; only the normal picture is kept. 10-bit colour becomes 8-bit.
- WebP uses normal (sRGB) colours, because many programs ignore anything else.
- `Completeness.swift` is a copy of the one in `Support/ImagePDF`, which isn't public. Use the shared one if that changes.

Open source used: cwebp from libwebp 1.6.0, BSD-3-Clause, Google's own build. URL and checksum are in `Tools/cwebp.tool`.
macOS reads WebP but can't write it.
