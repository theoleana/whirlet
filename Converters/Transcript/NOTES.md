# Transcript

Writes down speech from recordings and videos, with Apple's SpeechAnalyzer (macOS 26 and later). About 10 minutes of speech take 8 seconds.

**Text** gives a transcript. **Subtitles** gives an .srt file for a video, with the video's own name so that players find it.
Subtitles have at most two lines of 42 letters and last at most 6 seconds.

- `Helpers/transcribe` is a separate program, because Xcode 16.3's SDK doesn't know SpeechAnalyzer yet. FFmpeg gives it the plain sound.
- It listens for the Mac's first language, and only if macOS already has the speech model for it. It never downloads one.
- Paragraphs start at pauses. Recordings of 2 minutes or more get the time at each paragraph.
- It doesn't say who is speaking.
- Compared with bundling a speech model (about 490 MB): not needed, since every word of the English sample was right.

In Settings: when a transcript gets times, and subtitle lines of 28 or 42 letters.

Open source used: FFmpeg 9.1, GPL-3.0-or-later, https://ffmpeg.martin-riedl.de.
