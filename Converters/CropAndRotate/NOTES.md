# CropAndRotate

- **Crop** for photos: keeps one part, turned by quarters and straightened by up to 45 degrees. Without straightening every pixel stays exactly
  as it was; JPG, HEIC and WebP are only compressed again (0.92). The type stays if it is JPG, PNG, HEIC or WebP; others become JPG, or PNG if see-through.
- **Crop** for videos: the same frame for the whole video, always as MP4 (H.264, at most 4K). AAC sound is kept unchanged.
- Saved as "name cropped", or "name turned" if all of the picture is still there.

Choices and limits:
- One file at a time, because the frame is chosen by looking at it.
- `PictureCrop` and `CropGeometry` in Core describe the frame, and keep it inside a straightened picture, so there are never empty corners.
- A photo is drawn once for everything together, so it isn't softened twice. Date, camera and place are kept. GIFs aren't offered: they would lose their movement.
- Live Photos, depth and HDR brightness are lost; 10-bit colour becomes 8-bit.
- Video sizes are even, so a side may be one pixel shorter than shown, and at least 16 pixels. HDR becomes normal colours. Subtitles and extra
  sound tracks are left out. The place where an iPhone video was taken isn't kept.
- The size of a video comes from its first picture, because its description leaves out turning and pixels that aren't square.
- A video that is only turned is encoded again too: a note saying "turn me" would be quicker, but not every program follows it.
- Only video formats may be opened, and only local files: playlists could point at the internet. .ts isn't accepted, because program code uses it too.

Open source used, with addresses and checksums in `Tools/` (the same copies as in `Media` and `Photos`):
- FFmpeg 9.1, GPL-3.0-or-later, built and notarized by Martin Riedl (https://ffmpeg.martin-riedl.de).
- cwebp from libwebp 1.6.0, BSD-3-Clause, Google's own build.
