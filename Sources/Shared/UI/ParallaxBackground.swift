import CoreMotion
import SwiftUI
import UIKit

/// Device tilt, sampled slowly and smoothed heavily. The background drifts a
/// few points — it must never feel like the screen is sliding under the user's
/// finger while they scroll.
@MainActor
private final class TiltReader: ObservableObject {
    @Published private(set) var offset = CGSize.zero

    private let motion = CMMotionManager()
    private var smoothed = CGSize.zero

    func start() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 1.0 / 20.0
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let acceleration = data?.acceleration else { return }
            // Gravity is ±1 on each axis. Keep the travel small and ease into
            // it so a hand movement cannot jerk the page.
            let target = CGSize(
                width: max(-10, min(10, acceleration.x * 8)),
                height: max(-8, min(8, -acceleration.y * 6))
            )
            let next = CGSize(
                width: smoothed.width * 0.86 + target.width * 0.14,
                height: smoothed.height * 0.86 + target.height * 0.14
            )
            smoothed = next
            offset = next
        }
    }

    func stop() {
        motion.stopAccelerometerUpdates()
    }
}

/// A photograph behind the home screen that responds gently to tilt, the way
/// Apple's system wallpapers do. No shadow, no blur, no tint layer — just the
/// downloaded image, oversized enough to move without exposing an edge.
struct ParallaxBackground: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var tilt = TiltReader()

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    let width = proxy.size.width + 24
                    let height = proxy.size.height + 24
                    Group {
                        if let path = Bundle.main.path(
                            forResource: "home-bg", ofType: "jpg"
                        ), let image = UIImage(contentsOfFile: path) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: width, height: height)
                                .offset(
                                    x: reduceMotion ? 0 : tilt.offset.width,
                                    y: reduceMotion ? 0 : tilt.offset.height
                                )
                        } else {
                            Theme.bgPrimary
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                }
                .ignoresSafeArea()
            }
            .scrollContentBackground(.hidden)
            .onAppear { if !reduceMotion { tilt.start() } }
            .onDisappear { tilt.stop() }
    }
}

extension View {
    func parallaxBackground() -> some View { modifier(ParallaxBackground()) }
}
