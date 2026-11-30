import SwiftUI

/// Kompakte Audio-Einstellungen (Musik, Effekte, Stumm) zum Einbetten in Pause-Menü, Hub oder Shop.
struct AudioSettingsView: View {
    @Bindable var audio: AudioManager = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Audio", systemImage: "speaker.wave.2.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Toggle(isOn: $audio.isMuted) {
                    Text("Stumm")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                .toggleStyle(.switch)
                .tint(Theme.alert)
                .fixedSize()
            }

            volumeRow(title: "Musik", symbol: "music.note", value: $audio.musicVolume)
            volumeRow(title: "Effekte", symbol: "waveform", value: $audio.sfxVolume) {
                audio.play(.uiTap)
            }
        }
        .padding(16)
        .panel()
        .opacity(audio.isMuted ? 0.75 : 1)
        .animation(.easeInOut(duration: 0.2), value: audio.isMuted)
    }

    private func volumeRow(title: String, symbol: String, value: Binding<Float>,
                           onRelease: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 64, alignment: .leading)
            Slider(value: value, in: 0...1) { editing in
                if !editing { onRelease() }
            }
            .tint(Theme.accent)
            .disabled(audio.isMuted)
            Text("\(Int((value.wrappedValue * 100).rounded())) %")
                .font(.hud(13))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 44, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)-Lautstärke")
        .accessibilityValue("\(Int((value.wrappedValue * 100).rounded())) Prozent")
    }
}

#Preview {
    AudioSettingsView()
        .padding()
        .background(Theme.void)
        .preferredColorScheme(.dark)
}
