import Foundation

enum FilterKind: Sendable {
    case bell, lowShelf, highShelf
}

struct FilterSlot: Sendable {
    let kind: FilterKind
    let frequencyHz: Float
}

enum EqLayout {
    static let manualBandsHz: [Float] = [60, 150, 400, 1000, 2500, 6000, 14000]
    static let manualQ: Float = 1.0
    static let manualRangeDb: Float = 12.0
    static let slots: [FilterSlot] = manualBandsHz.enumerated().map { idx, hz in
        let kind: FilterKind = idx == 0 ? .lowShelf : (idx == manualBandsHz.count - 1 ? .highShelf : .bell)
        return FilterSlot(kind: kind, frequencyHz: hz)
    }
}

enum EqualizerPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case flat = "Flat"
    case acoustic = "Acoustic"
    case bassBoost = "Bass Boost"
    case bassCut = "Bass Cut"
    case vocal = "Vocal"
    case trebleBoost = "Treble Boost"
    case trebleCut = "Treble Cut"
    case loudness = "Loudness"
    case spokenWord = "Spoken Word"
    case electronic = "Electronic"
    case rock = "Rock"
    case hipHop = "Hip-Hop"
    case jazz = "Jazz"
    case classical = "Classical"
    case smallSpeakers = "Small Speakers"
    case lateNight = "Late Night"
    case custom = "Custom"

    var id: String { rawValue }

    var bandsDb: [Float] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0]
        case .acoustic: return [3, 1.5, 0, 1.5, 2.5, 2, 1]
        case .bassBoost: return [6, 4, 1.5, 0, 0, 0, 0]
        case .bassCut: return [-6, -4, -1.5, 0, 0, 0, 0]
        case .vocal: return [-3, -1.5, 1, 3.5, 3, 1, -1]
        case .trebleBoost: return [0, 0, 0, 0, 1.5, 3.5, 5]
        case .trebleCut: return [0, 0, 0, 0, -1.5, -3.5, -5]
        case .loudness: return [6, 3.5, 0, -1.5, -1, 2, 5]
        case .spokenWord: return [-5, -2.5, 1.5, 4, 3.5, 1.5, -2]
        case .electronic: return [5, 3, -1, 0, 1, 3, 4]
        case .rock: return [4, 2.5, -1, -1.5, 1, 3, 3.5]
        case .hipHop: return [6, 4, 0.5, -1, 0.5, 2, 2.5]
        case .jazz: return [3, 1.5, 0, 1, 1.5, 2, 2.5]
        case .classical: return [3, 2, 0, 0, 1, 2.5, 3]
        case .smallSpeakers: return [5, 4, 2, 0.5, 0, -1, -2]
        case .lateNight: return [3, 1, 0, 1.5, 1, -1, -3]
        case .custom: return [0, 0, 0, 0, 0, 0, 0]
        }
    }

    static func matching(_ bands: [Float]) -> EqualizerPreset {
        for preset in allCases where preset != .custom {
            if preset.bandsDb.count == bands.count &&
                zip(preset.bandsDb, bands).allSatisfy({ abs($0 - $1) < 0.05 }) {
                return preset
            }
        }
        return .custom
    }
}
