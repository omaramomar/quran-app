import QuranCore
import SwiftUI

/// Settings (spec §4: "Shell only — reciter, text size, about").
///
/// Three sections render because each one does something today: choosing the
/// reciter, choosing the playback speed, and stating what the app is and
/// where its data came from. Two reference rows are deliberately absent and
/// commented in place — see the notes in `body`.
struct SettingsView: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacingSection) {
                reciterSection

                speedSection

                // Text size (`Settings.textSize`) gets its slider when
                // Synced Text ships: the size only affects the Arabic reading
                // view, and a control with nothing to change on screen today
                // would be a dead one.

                // The reference's Activity row is not drawn — Activity is a
                // later stage, and a row with no destination is a dead end.

                aboutSection
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSm)
            .padding(.bottom, Theme.spacingSection)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .screenBackground()
        .navigationTitle("Settings")
    }

    // MARK: - Reciter

    /// A picker rather than a push to the Reciters tab: changing the active
    /// reciter is a setting, and this way it is done without leaving the
    /// screen that owns it. The write goes through `env.update`, which is
    /// what sanitises, persists and notifies the engine in one place.
    private var reciterSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingSm) {
            SectionLabel(text: "Reciter")
            GlassCard {
                HStack(spacing: Theme.spacingMd) {
                    Text("Listening to")
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: Theme.spacingSm)
                    Picker("Reciter", selection: reciterBinding) {
                        ForEach(env.loader.reciters, id: \.id) { reciter in
                            Text(reciter.displayName).tag(reciter.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .accessibilityLabel("Reciter")
                }
            }
        }
    }

    private var reciterBinding: Binding<Int> {
        Binding(
            get: { env.settings.reciterID },
            set: { next in env.update { $0.reciterID = next } }
        )
    }

    // MARK: - Playback speed

    /// The engine reads the rate back from settings, so this picker and the
    /// transport can never show different speeds.
    private var speedSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingSm) {
            SectionLabel(text: "Playback speed")
            GlassCard {
                HStack(spacing: Theme.spacingMd) {
                    Text("Speed")
                        .font(Theme.cardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: Theme.spacingSm)
                    Picker("Playback speed", selection: rateBinding) {
                        ForEach(PlaybackRules.rates, id: \.self) { rate in
                            Text(PlaybackRules.rateLabel(rate)).tag(rate)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .accessibilityLabel("Playback speed")
                }
            }
        }
    }

    private var rateBinding: Binding<Double> {
        Binding(
            get: { env.settings.rate },
            set: { next in env.update { $0.rate = next } }
        )
    }

    // MARK: - About

    /// Factual only: what ships, who made the translation, where the audio
    /// comes from. No numbers the app cannot actually count yet.
    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingSm) {
            SectionLabel(text: "About")
            GlassCard {
                VStack(alignment: .leading, spacing: Theme.spacingMd) {
                    VStack(alignment: .leading, spacing: Theme.spacingXs) {
                        Text(appName)
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text("Version \(appVersion)")
                            .font(Theme.cardSubtitle)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)

                    sourceRow(label: "Translation", value: "M. Pickthall, bundled with the app")
                    sourceRow(label: "Audio and timings", value: "Bundled QuranData")
                }
            }
        }
    }

    private func sourceRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacingMd) {
            Text(label)
                .font(Theme.surahMeta)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: Theme.spacingSm)
            Text(value)
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
        }
    }

    private var appName: String {
        (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.infoDictionary?["CFBundleName"] as? String)
            ?? "Quran Player"
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }
}
