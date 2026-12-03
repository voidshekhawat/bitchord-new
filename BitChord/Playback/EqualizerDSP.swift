import AVFoundation
import Foundation

@MainActor
final class EqualizerDSP: ObservableObject {
    static let shared = EqualizerDSP()

    @Published var isEnabled: Bool = UserDefaults.standard.bool(forKey: "eq_enabled") {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "eq_enabled") }
    }

    @Published var bandsDb: [Float] = EqualizerPreset.flat.bandsDb {
        didSet {
            UserDefaults.standard.set(bandsDb, forKey: "eq_bands")
            preset = EqualizerPreset.matching(bandsDb)
        }
    }

    @Published var preset: EqualizerPreset = .flat

    init() {
        if let saved = UserDefaults.standard.array(forKey: "eq_bands") as? [Float], saved.count == 7 {
            self.bandsDb = saved
            self.preset = EqualizerPreset.matching(saved)
        }
    }

    func applyPreset(_ newPreset: EqualizerPreset) {
        preset = newPreset
        if newPreset != .custom {
            bandsDb = newPreset.bandsDb
        }
    }
}
