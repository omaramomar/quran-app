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

/// The AirPods glyph from the reference. A real `AVRoutePickerView` sits on
/// top at 1% opacity, so tapping the glyph opens the system audio-route
/// picker (AirPods, Bluetooth, AirPlay) instead of being decoration.
struct AudioRouteButton: View {
    var body: some View {
        ZStack {
            Image(systemName: "airpodspro")
                .font(.system(size: Theme.nowPlayingRouteGlyphSize, weight: .medium))
                .foregroundStyle(Theme.nowPlayingRouteGlyph)
                .accessibilityHidden(true)
            RoutePickerView()
                .opacity(0.011)
        }
        .frame(width: Theme.nowPlayingControlHit, height: Theme.nowPlayingControlHit)
        .contentShape(Rectangle())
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
