import AppKit

@MainActor
enum NotificationChirp {
    // One rising sweep with soft edges, rendered once in memory. NSSound follows system mute.
    static let wave: Data = {
        let rate = 24_000
        let duration = 0.16
        let count = Int(Double(rate) * duration)
        let samples = (0..<count).map { index -> Float in
            let t = Double(index) / Double(rate)
            let phase = 2 * Double.pi * (740 * t + 320 * t * t / duration)
            let envelope = sin(Double.pi * t / duration) * exp(-2 * t / duration)
            return Float(sin(phase) * envelope)
        }
        return WAVWriter.data(samples: samples, sampleRate: rate)
    }()

    private static let sound = NSSound(data: wave)

    static func play(volume: Double) {
        guard volume > 0, let sound, !sound.isPlaying else { return }
        sound.volume = Float(min(volume, 1)) * 0.55
        sound.play()
    }
}
