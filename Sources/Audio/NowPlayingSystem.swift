import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI

/// System output volume as an observable value, plus the hidden `MPVolumeView`
/// that is the only public way to write it back.
///
/// `SystemVolumeHost` keeps the view in the hierarchy; the volume row drives
/// `set(_:)`, and hardware buttons update `volume` through the KVO observer.
final class SystemVolumeModel: ObservableObject {
    @Published private(set) var volume: Double
    let sliderHost: MPVolumeView
    private var observer: NSKeyValueObservation?

    init() {
        let session = AVAudioSession.sharedInstance()
        volume = Double(session.outputVolume)
        sliderHost = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        sliderHost.alpha = 0.01
        sliderHost.isUserInteractionEnabled = false
        observer = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            DispatchQueue.main.async {
                self?.volume = Double(value)
            }
        }
    }

    func set(_ newValue: Double) {
        let clamped = Float(min(max(newValue, 0), 1))
        volume = Double(clamped)
        guard let slider = Self.slider(in: sliderHost) else { return }
        slider.value = clamped
        slider.sendActions(for: .valueChanged)
        slider.sendActions(for: .touchUpInside)
    }

    private static func slider(in view: UIView) -> UISlider? {
        if let slider = view as? UISlider { return slider }
        for subview in view.subviews {
            if let found = slider(in: subview) { return found }
        }
        return nil
    }
}

/// Hosts the hidden system volume view. Invisible and non-interactive: it
/// only has to exist so `MPVolumeView` can forward slider changes.
struct SystemVolumeHost: UIViewRepresentable {
    let view: MPVolumeView

    func makeUIView(context: Context) -> MPVolumeView {
        view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// The current audio output route (AirPods, Bluetooth speaker, phone
/// speaker, CarPlay, AirPlay…), reduced to the glyph that names it.
///
/// Updated from `AVAudioSession.routeChangeNotification`, so plugging in or
/// disconnecting headphones, or switching AirPlay, changes the glyph while
/// Now Playing is open.
final class AudioRouteModel: NSObject, ObservableObject {
    @Published private(set) var symbol: String
    @Published private(set) var outputName: String

    override init() {
        let (symbol, name) = Self.route(for: AVAudioSession.sharedInstance().currentRoute.outputs)
        self.symbol = symbol
        self.outputName = name
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(routeChanged),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func routeChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let (symbol, name) = Self.route(for: AVAudioSession.sharedInstance().currentRoute.outputs)
            if symbol != self.symbol { self.symbol = symbol }
            if name != self.outputName { self.outputName = name }
        }
    }

    private static func route(
        for outputs: [AVAudioSessionPortDescription]
    ) -> (symbol: String, name: String) {
        // Prefer an external output when the session reports several; the
        // phone speaker is the fallback, not the headline.
        let output = outputs.first(where: {
            $0.portType != .builtInSpeaker && $0.portType != .builtInReceiver
        }) ?? outputs.first
        guard let output else { return ("iphone", "iPhone speaker") }
        return (symbol(portType: output.portType, name: output.portName), output.portName)
    }

    static func symbol(portType: AVAudioSession.Port, name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods") {
            if lower.contains("max") { return "airpodsmax" }
            if lower.contains("pro") { return "airpodspro" }
            return "airpods"
        }
        if lower.contains("beats") { return "beats.headphones" }
        switch portType {
        case .airPlay:
            return "airplayaudio"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
            // Bluetooth names are the only hint whether the device is a
            // speaker or headphones; anything unknown is drawn as headphones.
            let speakerHints = [
                "speaker", "soundbar", "soundlink", "sound link", "homepod",
                "sonos", "jbl", "boom", "party", "pill", "flip", "charge",
                "marshall", "marshal", "echo", "bose",
            ]
            return speakerHints.contains(where: { lower.contains($0) })
                ? "hifispeaker.fill"
                : "headphones"
        case .headphones, .headsetMic, .usbAudio:
            return "headphones"
        case .carAudio:
            return "car.fill"
        case .HDMI, .lineOut:
            return "hifispeaker.fill"
        case .builtInSpeaker, .builtInReceiver:
            return "iphone"
        default:
            return "airplayaudio"
        }
    }
}

/// The current-output glyph from the reference. A real `AVRoutePickerView`
/// sits on top at 1% opacity, so tapping the glyph opens the system
/// audio-route picker (AirPods, Bluetooth, AirPlay) instead of being
/// decoration.
struct AudioRouteButton: View {
    @StateObject private var route = AudioRouteModel()

    var body: some View {
        ZStack {
            Image(systemName: route.symbol)
                .font(.system(size: Theme.nowPlayingRouteGlyphSize, weight: .medium))
                .foregroundStyle(Theme.nowPlayingRouteGlyph)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            RoutePickerView()
                .opacity(0.011)
        }
        .frame(width: Theme.nowPlayingControlHit, height: Theme.nowPlayingControlHit)
        .contentShape(Rectangle())
        .accessibilityLabel("Audio output: \(route.outputName)")
    }
}

private struct RoutePickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .clear
        picker.activeTintColor = .clear
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
