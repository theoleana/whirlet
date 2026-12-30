# SubtitlesToText

`.srt` subtitles to a `.txt` with only the words: numbers, times and styling are left out. Shares the Text option.

- A sentence spread over several subtitles becomes one line. A new line starts after a sentence, after a pause of 2 seconds, and for another
  speaker ("-", ">>"), a sound or a song. If hardly any subtitle ends a sentence, each subtitle gets its own line.
- Scrolling captions, where each subtitle repeats the last line of the one before, are written once. Only if most of the file does it.
- Subtitles are found by their time lines, so missing numbers or empty lines are fine. Anything above the first time line is ignored.
- Speaker names and sounds in brackets stay, because they are part of the text.

Known limits: only `.srt`. The way back isn't offered, because plain text has no times. Old files that aren't Unicode have their
encoding guessed by macOS, which can be wrong for short ones.

Open source used (name, version, licence, source URL): none.
