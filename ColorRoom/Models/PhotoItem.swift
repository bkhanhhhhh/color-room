import Foundation

public struct EXIFMetadata: Codable, Equatable {
    public var cameraMake: String?
    public var cameraModel: String?
    public var lensModel: String?
    public var focalLength: String?
    public var aperture: String?
    public var shutterSpeed: String?
    public var iso: String?
    public var dateTaken: String?
    public var pixelWidth: Int = 0
    public var pixelHeight: Int = 0
    public var colorSpace: String?
    public var fileSizeBytes: Int64 = 0
    public var fileExtension: String = ""

    public init() {}

    public var summaryLine: String {
        var parts: [String] = []
        if let f = focalLength { parts.append(f) }
        if let a = aperture { parts.append(a) }
        if let s = shutterSpeed { parts.append(s) }
        if let i = iso { parts.append("ISO \(i)") }
        return parts.isEmpty ? "\(pixelWidth)×\(pixelHeight)" : parts.joined(separator: " • ")
    }

    public var cameraDisplay: String {
        let joined = [cameraMake, cameraModel].compactMap { $0 }.joined(separator: " ")
        return joined.isEmpty ? "Camera không rõ" : joined
    }
}

public struct PhotoItem: Codable, Identifiable, Equatable {
    public var id: UUID
    public var fileName: String
    public var originalName: String
    public var isRAW: Bool
    public var createdAt: Date
    public var modifiedAt: Date
    public var metadata: EXIFMetadata
    public var recipe: EditRecipe

    public init(
        id: UUID = UUID(),
        fileName: String,
        originalName: String,
        isRAW: Bool,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        metadata: EXIFMetadata = EXIFMetadata(),
        recipe: EditRecipe = EditRecipe()
    ) {
        self.id = id
        self.fileName = fileName
        self.originalName = originalName
        self.isRAW = isRAW
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.metadata = metadata
        self.recipe = recipe
    }
}
