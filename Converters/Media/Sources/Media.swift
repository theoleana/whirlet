import ConverterCore

public let converters: [any Converter] = [
    VideoToMP4(), VideoToGIF(), CompressVideo(), LimitVideo(), TrimVideo(), MuteVideo(),
    SpeedUpVideo(1.5, title: "1.5x", id: "speed-1-5", order: 262), SpeedUpVideo(2, title: "2x", id: "speed-2", order: 264),
    ToAudio("mp3", order: 430), ToAudio("m4a", order: 440), ToAudio("wav", order: 450), JoinSounds(),
]
