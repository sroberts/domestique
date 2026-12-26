import AVFoundation
import DomestiqueCore
import Foundation

/// The rest-over chime: two short tones, like a team-car horn (the PWA's
/// chime). A phone propped on a bench can't be felt buzzing, so sound is
/// the cue. Off when the athlete turns the rest sound off in Settings.
@MainActor
final class RestChime {
    static let shared = RestChime()

    /// The rest-sound preference, on unless turned off: Settings'
    /// `AppPreferences.restSoundOn`, in the App Group's defaults.
    static let preferenceKey = "restSound"

    static var isOn: Bool {
        AppGroup.defaults.object(forKey: preferenceKey) as? Bool ?? true
    }

    private var player: AVAudioPlayer?

    /// Gets the player ready, so the first chime isn't late. Called on a tap.
    func prepare() {
        guard Self.isOn, player == nil else { return }
        #if os(iOS)
        // Ambient: mixes with the athlete's music and keeps to the silent switch.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        #endif
        player = try? AVAudioPlayer(data: Self.wav())
        player?.prepareToPlay()
    }

    func play() {
        guard Self.isOn else { return }
        prepare()
        player?.currentTime = 0
        player?.play()
    }

    /// 880 Hz then 1175 Hz, 0.2 s each with a quick swell and fade, as
    /// 16-bit mono PCM in a WAV.
    static func wav(rate: Int = 22_050) -> Data {
        var samples: [Int16] = []
        for (i, f) in [880.0, 1175.0].enumerated() {
            let start = Int(Double(rate) * (0.02 + Double(i) * 0.22))
            if samples.count < start { samples += Array(repeating: 0, count: start - samples.count) }
            let n = Int(Double(rate) * 0.2)
            for k in 0..<n {
                let t = Double(k) / Double(rate)
                // A triangle wave, like the PWA's oscillator.
                let phase = (t * f).truncatingRemainder(dividingBy: 1)
                let tri = 4 * abs(phase - 0.5) - 1
                let gain = t < 0.02 ? t / 0.02 : max(0, 1 - (t - 0.02) / 0.18)
                samples.append(Int16(tri * gain * 0.5 * Double(Int16.max)))
            }
        }
        samples += Array(repeating: 0, count: rate / 50)

        var d = Data()
        func tag(_ s: String) { d.append(contentsOf: Array(s.utf8)) }
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = samples.count * 2
        tag("RIFF")
        put(UInt32(36 + bytes))
        tag("WAVE")
        tag("fmt ")
        put(UInt32(16)) // the format chunk's size
        put(UInt16(1)) // PCM
        put(UInt16(1)) // mono
        put(UInt32(rate))
        put(UInt32(rate * 2)) // bytes a second
        put(UInt16(2)) // bytes a frame
        put(UInt16(16)) // bits a sample
        tag("data")
        put(UInt32(bytes))
        for s in samples { put(s) }
        return d
    }
}
