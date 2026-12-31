import Foundation
import UIKit
import SwiftUI

@MainActor
public final class LibraryStore: ObservableObject {
    @Published public var photos: [PhotoItem] = []
    @Published public var customPresets: [ColorPreset] = []
    @Published public var availableLUTs: [String] = []
    @Published public var thumbnails: [UUID: UIImage] = [:]
    @Published public var copiedRecipe: EditRecipe? = nil

    public let rootDir: URL
    public let photosDir: URL
    public let lutsDir: URL
    private let libraryFile: URL
    private let presetsFile: URL
    private let thumbQueue = DispatchQueue(label: "com.colorroom.thumbnails", qos: .utility)
    private var thumbPipeline: ColorPipeline? = nil

    public init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.rootDir = docs.appendingPathComponent("ColorRoomLibrary", isDirectory: true)
        self.photosDir = rootDir.appendingPathComponent("photos", isDirectory: true)
        self.lutsDir = rootDir.appendingPathComponent("luts", isDirectory: true)
        self.libraryFile = rootDir.appendingPathComponent("library.json")
        self.presetsFile = rootDir.appendingPathComponent("presets.json")

        try? FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: lutsDir, withIntermediateDirectories: true)

        loadAll()
    }

    public var allPresets: [ColorPreset] {
        ColorPreset.builtInPresets + customPresets
    }

    public func photoURL(for item: PhotoItem) -> URL {
        photosDir.appendingPathComponent(item.fileName)
    }

    public func loadAll() {
        if let data = try? Data(contentsOf: libraryFile),
           let decoded = try? JSONDecoder().decode([PhotoItem].self, from: data) {
            self.photos = decoded.sorted { $0.createdAt > $1.createdAt }
        }
        if let data = try? Data(contentsOf: presetsFile),
           let decoded = try? JSONDecoder().decode([ColorPreset].self, from: data) {
            self.customPresets = decoded
        }
        refreshLUTList()
        for item in photos {
            loadThumbnailAsync(for: item)
        }
    }

    public func saveLibrary() {
        if let data = try? JSONEncoder().encode(photos) {
            try? data.write(to: libraryFile, options: .atomic)
        }
    }

    public func savePresets() {
        if let data = try? JSONEncoder().encode(customPresets) {
            try? data.write(to: presetsFile, options: .atomic)
        }
    }

    public func refreshLUTList() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: lutsDir.path)) ?? []
        self.availableLUTs = files.filter { $0.lowercased().hasSuffix(".cube") }.sorted()
    }

    // MARK: - Import Photo Data (PhotosPicker / LAN Sync)
    @discardableResult
    public func importPhotoData(_ data: Data, originalName: String) -> PhotoItem? {
        let ext = (originalName as NSString).pathExtension.lowercased()
        let safeExt = ext.isEmpty ? "jpg" : ext
        let id = UUID()
        let fileName = "\(id.uuidString).\(safeExt)"
        let dest = photosDir.appendingPathComponent(fileName)

        do {
            try data.write(to: dest, options: .atomic)
        } catch {
            print("Failed to write photo: \(error)")
            return nil
        }

        let isRAW = RAWLoader.isRAW(url: dest)
        let meta = RAWLoader.extractMetadata(from: dest)
        let item = PhotoItem(
            id: id,
            fileName: fileName,
            originalName: originalName,
            isRAW: isRAW,
            metadata: meta
        )
        photos.insert(item, at: 0)
        saveLibrary()
        loadThumbnailAsync(for: item)
        return item
    }

    // MARK: - Import Photo File URL (Files app / RAW / DNG)
    @discardableResult
    public func importPhotoURL(_ url: URL) -> PhotoItem? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return importPhotoData(data, originalName: url.lastPathComponent)
    }

    // MARK: - Import .cube LUT
    public func importLUT(from url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return false }
        return importLUTData(data, fileName: url.lastPathComponent)
    }

    public func importLUTData(_ data: Data, fileName: String) -> Bool {
        let cleanName = fileName.lowercased().hasSuffix(".cube") ? fileName : "\(fileName).cube"
        let dest = lutsDir.appendingPathComponent(cleanName)
        do {
            try data.write(to: dest, options: .atomic)
            // Verify valid cube
            _ = try CubeLUTParser.parse(url: dest)
            refreshLUTList()
            return true
        } catch {
            try? FileManager.default.removeItem(at: dest)
            return false
        }
    }

    // MARK: - Update / Delete
    public func updateRecipe(_ recipe: EditRecipe, for photoID: UUID) {
        guard let idx = photos.firstIndex(where: { $0.id == photoID }) else { return }
        photos[idx].recipe = recipe
        photos[idx].modifiedAt = Date()
        saveLibrary()
        loadThumbnailAsync(for: photos[idx], forceRefresh: true)
    }

    public func deletePhoto(_ item: PhotoItem) {
        let url = photoURL(for: item)
        try? FileManager.default.removeItem(at: url)
        photos.removeAll { $0.id == item.id }
        thumbnails.removeValue(forKey: item.id)
        saveLibrary()
    }

    public func addCustomPreset(name: String, recipe: EditRecipe) {
        let preset = ColorPreset(name: name, brand: .mine, isBuiltIn: false, recipe: recipe)
        customPresets.insert(preset, at: 0)
        savePresets()
    }

    public func deleteCustomPreset(_ preset: ColorPreset) {
        customPresets.removeAll { $0.id == preset.id }
        savePresets()
    }

    // MARK: - Graded Thumbnail Loader
    public func loadThumbnailAsync(for item: PhotoItem, forceRefresh: Bool = false) {
        if !forceRefresh && thumbnails[item.id] != nil { return }
        let url = photoURL(for: item)
        let recipe = item.recipe
        let lutsDirectory = lutsDir
        let itemID = item.id

        thumbQueue.async { [weak self] in
            guard let self else { return }
            guard let ci = RAWLoader.loadCIImage(from: url, rawSettings: recipe.raw, maxDimension: 360) else { return }

            if self.thumbPipeline == nil {
                self.thumbPipeline = ColorPipeline()
            }

            let cgImage: CGImage?
            if let pipe = self.thumbPipeline,
               let srcTex = pipe.makeTexture(from: ci),
               let outTex = pipe.render(sourceTexture: srcTex, recipe: recipe, lutsDirectory: lutsDirectory) {
                cgImage = pipe.makeCGImage(from: outTex, crop: recipe.crop)
            } else {
                let ctx = CIContext(options: [.useSoftwareRenderer: false])
                cgImage = ctx.createCGImage(ci, from: ci.extent)
            }

            if let cg = cgImage {
                let uiImg = UIImage(cgImage: cg)
                Task { @MainActor in
                    self.thumbnails[itemID] = uiImg
                }
            }
        }
    }
}
