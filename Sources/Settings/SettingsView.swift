import QuranCore
import SwiftUI

/// Settings (spec §4: "Shell only — reciter, text size, about").
///
/// Four sections render because each one does something today: choosing the
/// reciter, choosing the playback speed, choosing the Arabic reading size,
/// and stating what the app is and where its data came from. Spec §4 says
/// Activity is reached from this tab, so its row sits here rather than in
/// the tab bar.
struct SettingsView: View {
    @ObservedObject var env: AppEnvironment

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacingSection) {
                reciterSection

                speedSection

                textSizeSection

                activityRow

                aboutSection
            }
            .padding(.horizontal, Theme.spacingScreen)
            .padding(.top, Theme.spacingSm)
            .padding(.bottom, Theme.spacingSection)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .hideChromeOnScroll(env: env)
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

    // MARK: - Text size (spec §4, §7's `AA`)

    /// The same 18...44, step-2 scale Synced Text's `AA` control steps
    /// through, so the two can never disagree about the value — and the
    /// write goes through `env.update`, which is what sanitises, persists
    /// and applies it, rather than assigning the published setting directly.
    private var textSizeSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingSm) {
            SectionLabel(text: "Text size")
            GlassCard {
                VStack(alignment: .leading, spacing: Theme.spacingMd) {
                    HStack(spacing: Theme.spacingSm) {
                        Slider(value: textSizeBinding,
                               in: SettingsStore.minimumTextSize...SettingsStore.maximumTextSize,
                               step: 2)
                            .accessibilityLabel("Text size")
                        Text("\(Int(env.settings.textSize)) pt")
                            .font(Theme.surahMeta)
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.trailing)
                    }

                    if !previewAyah.isEmpty {
                        // The size only ever affects the reading view, so the
                        // preview is rendered exactly as it renders there —
                        // same font token, same line spacing token.
                        Text(previewAyah)
                            .font(Theme.syncedTextSize(env.settings.textSize))
                            .lineSpacing(Theme.syncedLineSpacing(env.settings.textSize))
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var textSizeBinding: Binding<Double> {
        Binding(
            get: { env.settings.textSize },
            set: { next in env.update { $0.textSize = next } }
        )
    }

    /// Surah 1, ayah 1: a real Uthmani line, short enough to wrap rather
    /// than dominate the card at 44pt. Empty only if the dataset is missing
    /// it, in which case the preview is dropped rather than faked.
    private var previewAyah: String {
        env.loader.ayahText(chapter: 1, ayah: 1)
    }

    // MARK: - Activity

    /// Spec §4: "Settings — shell only … Activity is reached from this tab."
    /// So the reference's row is a push inside the Settings stack (plan D2) —
    /// no fourth tab, and no GlassCard around it because a link has no state
    /// of its own to show. The pill face is the one Home already uses for
    /// "All surahs", which is what keeps the two entry rows one component.
    private var activityRow: some View {
        NavigationLink(value: Route.activity) {
            PillLabel(title: "Activity", systemImage: "chart.bar.fill")
        }
        .accessibilityHint("Opens your listening statistics")
    }

    // MARK: - About

    /// Factual only: what ships, who made the translation, where the audio
    /// comes from. No numbers the app cannot actually count yet.
    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingSm) {
            SectionLabel(text: "About")
            GlassCard {
                VStack(alignment: .leading, spacing: Theme.spacingMd) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(appName)
                            .font(Theme.cardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer(minLength: Theme.spacingSm)
                        Text(appVersion)
                            .font(Theme.surahMeta)
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)

                    Text("Offline Uthmani Mushaf with tajweed colouring. Audio and timings are bundled. Translation: M. Pickthall.")
                        .font(Theme.cardSubtitle)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var appName: String {
        (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.infoDictionary?["CFBundleName"] as? String)
            ?? "Quran"
    }

    /// The release number, e.g. V45. `VERSION` stamps the bundle at build
    /// time, so the settings row and the IPA name can never disagree.
    private var appVersion: String {
        let raw = Bundle.main.infoDictionary?["CFBundleShortVersionString"]
            as? String ?? "—"
        let parts = raw.split(separator: ".").map(String.init)
        let number = parts.last == "0" && parts.count > 1
            ? parts.dropLast().joined(separator: ".")
            : raw
        return "V\(number)"
    }
}
