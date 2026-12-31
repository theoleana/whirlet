# Photos

- **JPG, PNG**: other picture types at full size (JPG quality 0.92, or 0.75 or 1 if chosen in Settings). HEIC to JPG is the main use.
- **Small JPG, Small HEIC, Small WebP**: lower quality, and at most 4000 pixels on the longer side (2000 or all, if chosen in Settings). Saved as "name compressed".
- **Size limit**: fits a photo under a number of bytes, first by quality, then by pixels. JPG, HEIC and WebP keep their type;
  others become JPG, or WebP if they are transparent.
- **Cut out**: the subject on a transparent background, as PNG at full size. Settings offers a white background, and trimming to the subject. macOS finds the subject (Vision); without a clear one it says so.
- **No location**: removes GPS and place names. JPG and HEIC keep exactly the same picture data; PNG and TIFF are written again without loss.
  A WebP also loses its date and camera. The result is read again and refused if any location is left. AVIF, BMP and GIF aren't offered.
- **Text**: the text in a photo or screenshot, line by line (Vision, through `Support/TextReading`).
- **Resize**: exactly the asked width and height, cropped to fill or with borders (white, or see-through if the photo is). With one side
  given, the shape stays. The type stays if it is JPG, PNG, HEIC or WebP. At most 100 megapixels. The social media sizes were compared
  across several guides in December 2026; they change now and then.
- **Enlarge**: 2x or 4x with Real-ESRGAN, which invents believable detail. It always works at 4x; for 2x the result is halved. The original
  may have up to 13 megapixels for 2x and 4.2 for 4x. It takes about 11 seconds per megapixel on an M4 Pro, and longer on older Macs.
- **Join photos**: below each other, side by side, or a grid, in the order of their names. Settings offers gaps between them. The first two crop nothing. A grid of photos with
  different shapes crops them to squares. PNG if all are PNG, otherwise JPG. Date and place are left out.
- **SVG to PNG**: the longest side is at least 2048 pixels, because icons are often only 24 wide, and at most 8192.
- **App icon**: a folder with an `.icns` for the Mac and square PNGs from 16 to 1024. Photos are cropped to a square; logos with a
  transparent background stay whole. The corners aren't rounded: Xcode and the App Store want full squares.

SVG files can name other files and web addresses. `SVG.swift` puts pictures from the drawing's own folder inside it and removes every other
link before resvg sees it. Links inside a linked SVG are ignored by resvg, and a test checks that. An SVG with a style sheet in a separate file loses that style.

Choices and limits:
- macOS's own "leave out GPS" switch (`kCGImageMetadataShouldExcludeGPS`) must not be used: it does nothing for HEIC, PNG and TIFF, and
  removes a JPG's date and rotation too.
- Date, camera and place are kept. The picture is turned upright, so no program shows it sideways.
- JPG has no transparency: it becomes white. Animated pictures give their first frame, so GIFs aren't offered the small versions.
- Live Photos, depth and HDR brightness are lost; only the normal picture is kept. 10-bit colour becomes 8-bit.
- WebP uses normal (sRGB) colours, because many programs ignore anything else.
- `Completeness.swift` is a copy of the one in `Support/ImagePDF`, which isn't public. Use the shared one if that changes.

Open source used, with addresses and checksums in `Tools/`:
- cwebp from libwebp 1.6.0, BSD-3-Clause, Google's own build. macOS reads WebP but can't write it.
- resvg 0.51.0, Apache-2.0 or MIT, the project's own build. macOS's own SVG drawing has no public interface that promises to stay offline.
- realesrgan-ncnn-vulkan 0.2.0 (MIT) and the model realesrgan-x4plus (BSD-3-Clause), the project's own build. The two model files come from
  the Upscayl repository, because the official download is one 52 MB archive with other models too; they are byte for byte the same.
  The program insists that the model's folder is called "models". Apple's upscaler was compared in December 2026: the version that needs no
  download is hardly better than plain scaling, and the better one must first download a model.
