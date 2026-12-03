import SwiftUI

struct EqualizerSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var eq: EqualizerDSP

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Enable Equalizer", isOn: $eq.isEnabled)
                    Picker("Preset", selection: Binding(
                        get: { eq.preset },
                        set: { eq.applyPreset($0) }
                    )) {
                        ForEach(EqualizerPreset.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                }

                Section("7-Band EQ (±12 dB)") {
                    ForEach(Array(EqLayout.manualBandsHz.enumerated()), id: \.offset) { idx, hz in
                        VStack(alignment: .leading) {
                            HStack {
                                Text(hz >= 1000 ? "\(Int(hz / 1000)) kHz" : "\(Int(hz)) Hz")
                                Spacer()
                                Text(String(format: "%+.1f dB", eq.bandsDb[idx]))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(value: $eq.bandsDb[idx], in: -12...12, step: 0.5)
                        }
                    }
                }
            }
            .navigationTitle("Equalizer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
