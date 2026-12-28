# Photos

- **JPG, PNG**: other picture types at full size (JPG quality 0.92). HEIC to JPG is the main use.
- **Small JPG, Small HEIC, Small WebP**: lower quality, and at most 4000 pixels on the longer side. Saved as "name compressed".
- `PhotoSizeLimit`: fits a photo under a number of bytes, first by quality, then by pixels. JPG, HEIC and WebP keep their type;
  others become JPG, or WebP if they are transparent. Not on the wheel until the app can ask for a limit.

Choices and limits:
- Date, camera and place are kept. The picture is turned upright, so no program shows it sideways.
- JPG has no transparency: it becomes white. Animated pictures give their first frame, so GIFs aren't offered the small versions.
- Live Photos, depth and HDR brightness are lost; only the normal picture is kept. 10-bit colour becomes 8-bit.
- WebP uses normal (sRGB) colours, because many programs ignore anything else.
- `Completeness.swift` is a copy of the one in `Support/ImagePDF`, which isn't public. Use the shared one if that changes.

Open source used: cwebp from libwebp 1.6.0, BSD-3-Clause, Google's own build. URL and checksum are in `Tools/cwebp.tool`.
macOS reads WebP but can't write it.
