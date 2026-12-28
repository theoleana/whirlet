import ConverterCore

public let converters: [any Converter] = [
    VideoToMP4(), VideoToGIF(), CompressVideo(), LimitVideo(),
    ToAudio("mp3", order: 430), ToAudio("m4a", order: 440), ToAudio("wav", order: 450),
]
