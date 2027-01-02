import Foundation

public struct VideoItem: Codable, Identifiable, Equatable {
    public var id: UUID
    public var fileName: String
    public var phAssetLocalIdentifier: String?
    public var originalName: String
    public var duration: Double
    public var createdAt: Date
    public var modifiedAt: Date
    public var recipe: EditRecipe
    public var trimStart: Double
    public var trimEnd: Double
    public var muteAudio: Bool
    public var cinemaLetterbox: Bool
    public var exportQualityRaw: String

    public init(
        id: UUID = UUID(),
        fileName: String,
        phAssetLocalIdentifier: String? = nil,
        originalName: String,
        duration: Double,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        recipe: EditRecipe = EditRecipe(),
        trimStart: Double = 0,
        trimEnd: Double? = nil,
        muteAudio: Bool = false,
        cinemaLetterbox: Bool = false,
        exportQualityRaw: String = VideoExportQuality.original.rawValue
    ) {
        self.id = id
        self.fileName = fileName
        self.phAssetLocalIdentifier = phAssetLocalIdentifier
        self.originalName = originalName
        self.duration = duration
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.recipe = recipe
        self.trimStart = trimStart
        self.trimEnd = trimEnd ?? max(0.2, duration)
        self.muteAudio = muteAudio
        self.cinemaLetterbox = cinemaLetterbox
        self.exportQualityRaw = exportQualityRaw
    }

    public var formattedDuration: String {
        let sec = max(0, duration)
        let total = Int(sec.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
