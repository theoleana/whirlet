# Media

- **MP4** (H.264 and AAC, plays everywhere). H.264 videos are only repacked, without loss. Others are re-encoded, up to 4K.
- **GIF**: 12 pictures a second, 360 points on the shorter side, at most a minute of video.
- **Compress**: H.264 at up to 1080p. Saved as "name compressed".
- **MP3, M4A, WAV**: from sound files, or just the sound of a video. AAC sound goes into M4A unchanged. Titles and covers are kept.
- **Size limit**: two-pass encoding for a number of bytes; lowers the picture size when there is little room.
- **Mute**: H.264 and HEVC pictures are kept exactly; others are encoded again.
- **1.5x speed, 2x speed**: Settings changes them to 1.25x or 1.75x, and to 3x, 4x or 8x; the wheel then shows that speed (`wheelTitle`). Voices keep their pitch. At most 60 pictures a second.
- **Trim**: keeps one part, exact to the picture, so it is encoded again.
- **Join**: several sound files into one, in Finder's name order. All MP3 stays MP3, all WAV stays WAV, anything else becomes M4A.

Settings (the "…"): MP3 and M4A quality, MP4 size, GIF size and smoothness (8, 12 or 20 pictures a second), and how far Compress goes. AAC sound goes into M4A unchanged, except with
"Smaller" when it has more than 150 kbps. MP4 "Smaller" re-encodes H.264 too if it is over 1080p. Join keeps its own fixed quality.

Choices and limits:
- Edited videos are always MP4.
- HDR videos become normal colours. Subtitles and extra sound tracks are left out. The place where an iPhone video was taken isn't kept.
- .ts videos aren't accepted, because program code uses the same ending.
- A cut-off video is refused by comparing lengths. A cut-off MP3 can't be recognised, because MP3s don't state their length reliably.
- A video whose sound ends early isn't noticed when only the sound is saved.
- Only video and sound formats may be opened, and only local files: playlists could point at the internet.

Open source used: FFmpeg 9.1 (with x264, x265, LAME and others), GPL-3.0-or-later, built and notarized by Martin Riedl
(https://ffmpeg.martin-riedl.de). URL and checksum are in `Tools/ffmpeg.tool`.
