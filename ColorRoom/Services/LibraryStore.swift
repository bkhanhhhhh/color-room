import Foundation
import AVFoundation
import CoreImage
import Photos
import UIKit
import SwiftUI

@MainActor
public final class LibraryStore: ObservableObject {
    @Published public var photos: [PhotoItem] = []
    @Published public var videos: [VideoItem] = []
    @Published public var customPresets: [ColorPreset] = []
    @Published public var availableLUTs: [String] = []
    @Published public var thumbnails: [UUID: UIImage] = [:]
    @Published public var videoThumbnails: [UUID: UIImage] = [:]
    @Published public var copiedRecipe: EditRecipe? = nil

    public let rootDir: URL
    public let photosDir: URL
    public let videosDir: URL
    public let lutsDir: URL
    private let libraryFile: URL
    private let videosFile: URL
    private let presetsFile: URL
    private let thumbQueue = DispatchQueue(label: "com.colorroom.thumbnails", qos: .utility)
    private var thumbPipeline: ColorPipeline? = nil

    public init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.rootDir = docs.appendingPathComponent("ColorRoomLibrary", isDirectory: true)
        self.photosDir = rootDir.appendingPathComponent("photos", isDirectory: true)
        self.videosDir = rootDir.appendingPathComponent("videos", isDirectory: true)
        self.lutsDir = rootDir.appendingPathComponent("luts", isDirectory: true)
        self.libraryFile = rootDir.appendingPathComponent("library.json")
        self.videosFile = rootDir.appendingPathComponent("videos.json")
        self.presetsFile = rootDir.appendingPathComponent("presets.json")

        try? FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: videosDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: lutsDir, withIntermediateDirectories: true)

        loadAll()
    }

    public var allPresets: [ColorPreset] {
        ColorPreset.builtInPresets + customPresets
    }

    public func photoURL(for item: PhotoItem) -> URL {
        photosDir.appendingPathComponent(item.fileName)
    }

    public func videoURL(for item: VideoItem) -> URL {
        videosDir.appendingPathComponent(item.fileName)
    }

    public func loadAll() {
        if let data = try? Data(contentsOf: libraryFile),
           let decoded = try? JSONDecoder().decode([PhotoItem].self, from: data) {
            self.photos = decoded.sorted { $0.createdAt > $1.createdAt }
        }
        if let data = try? Data(contentsOf: videosFile),
           let decoded = try? JSONDecoder().decode([VideoItem].self, from: data) {
            self.videos = decoded.sorted { $0.modifiedAt > $1.modifiedAt }
        }
        if let data = try? Data(contentsOf: presetsFile),
           let decoded = try? JSONDecoder().decode([ColorPreset].self, from: data) {
            self.customPresets = decoded
        }
        refreshLUTList()
        for item in photos {
            loadThumbnailAsync(for: item)
        }
        for v in videos {
            loadVideoThumbnailAsync(for: v)
        }
    }

    public func saveLibrary() {
        if let data = try? JSONEncoder().encode(photos) {
            try? data.write(to: libraryFile, options: .atomic)
        }
    }

    public func saveVideos() {
        if let data = try? JSONEncoder().encode(videos) {
            try? data.write(to: videosFile, options: .atomic)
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
    public func updateRecipe(_ recipe: EditRecipe, for photoID: UUID, refreshThumbnail: Bool = true) {
        guard let idx = photos.firstIndex(where: { $0.id == photoID }) else { return }
        photos[idx].recipe = recipe
        photos[idx].modifiedAt = Date()
        saveLibrary()
        if refreshThumbnail {
            loadThumbnailAsync(for: photos[idx], forceRefresh: true)
        }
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

    // MARK: - Video Project Library (Zero-Copy Photos + Auto-Save)
    @discardableResult
    public func importVideoFromPhotos(localIdentifier: String) -> VideoItem? {
        // Reuse existing project if user picked the same Photos video again
        if let existing = videos.first(where: { $0.phAssetLocalIdentifier == localIdentifier }) {
            return existing
        }
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let phAsset = fetch.firstObject else { return nil }
        let dur = max(0.2, phAsset.duration)
        let item = VideoItem(
            fileName: "",
            phAssetLocalIdentifier: localIdentifier,
            originalName: "Photos_\(Int(Date().timeIntervalSince1970)).mov",
            duration: dur
        )
        videos.insert(item, at: 0)
        saveVideos()
        loadVideoThumbnailAsync(for: item, forceRefresh: true)
        return item
    }

    @discardableResult
    public func importVideoURL(_ sourceURL: URL, originalName: String? = nil, moveInsteadOfCopy: Bool = false) async -> VideoItem? {
        let ext = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension.lowercased()
        let id = UUID()
        let fileName = "\(id.uuidString).\(ext)"
        let dest = videosDir.appendingPathComponent(fileName)

        do {
            try? FileManager.default.removeItem(at: dest)
            if moveInsteadOfCopy {
                try FileManager.default.moveItem(at: sourceURL, to: dest)
            } else {
                try FileManager.default.copyItem(at: sourceURL, to: dest)
            }
        } catch {
            print("Failed to store video: \(error)")
            return nil
        }

        let asset = AVURLAsset(url: dest)
        let dur = await VideoGradingEngine.loadDuration(of: asset)
        let displayName = originalName ?? sourceURL.lastPathComponent
        let item = VideoItem(
            id: id,
            fileName: fileName,
            phAssetLocalIdentifier: nil,
            originalName: displayName,
            duration: max(0.2, dur)
        )
        videos.insert(item, at: 0)
        saveVideos()
        loadVideoThumbnailAsync(for: item, forceRefresh: true)
        return item
    }

    public func resolveVideoAsset(for item: VideoItem) async -> AVAsset? {
        if let localID = item.phAssetLocalIdentifier, !localID.isEmpty {
            if let phAV = await VideoGradingEngine.resolveAVAsset(forPHAssetID: localID) {
                return phAV
            }
        }
        guard !item.fileName.isEmpty else { return nil }
        let url = videoURL(for: item)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return AVURLAsset(url: url)
    }

    public func updateVideo(_ updated: VideoItem, refreshThumbnail: Bool = true) {
        guard let idx = videos.firstIndex(where: { $0.id == updated.id }) else { return }
        var item = updated
        item.modifiedAt = Date()
        videos[idx] = item
        saveVideos()
        if refreshThumbnail {
            loadVideoThumbnailAsync(for: item, forceRefresh: true)
        }
    }

    public func deleteVideo(_ item: VideoItem) {
        if !item.fileName.isEmpty {
            let url = videoURL(for: item)
            try? FileManager.default.removeItem(at: url)
        }
        videos.removeAll { $0.id == item.id }
        videoThumbnails.removeValue(forKey: item.id)
        saveVideos()
    }

    public func loadVideoThumbnailAsync(for item: VideoItem, forceRefresh: Bool = false) {
        if !forceRefresh && videoThumbnails[item.id] != nil { return }
        let recipe = item.recipe
        let cinemaLetterbox = item.cinemaLetterbox
        let lutsDirectory = lutsDir
        let itemID = item.id
        let sampleSec = max(0.05, item.trimStart)
        let localID = item.phAssetLocalIdentifier
        let localFileURL = item.fileName.isEmpty ? nil : videoURL(for: item)

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let asset: AVAsset?
            if let localID, !localID.isEmpty {
                asset = await VideoGradingEngine.resolveAVAsset(forPHAssetID: localID)
            } else if let url = localFileURL {
                asset = AVURLAsset(url: url)
            } else {
                asset = nil
            }
            guard let resolvedAsset = asset else { return }

            let gen = AVAssetImageGenerator(asset: resolvedAsset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 480)
            let cmTime = CMTime(seconds: sampleSec, preferredTimescale: 600)
            guard let rawCG = try? gen.copyCGImage(at: cmTime, actualTime: nil) else { return }

            self.thumbQueue.async { [weak self] in
                guard let self else { return }
                if self.thumbPipeline == nil {
                    self.thumbPipeline = ColorPipeline()
                }

                let outUI: UIImage
                if let pipe = self.thumbPipeline {
                    let rawCI = CIImage(cgImage: rawCG)
                    let gradedCI = VideoGradingEngine.gradeFrame(
                        rawCI,
                        recipe: recipe,
                        isComparingBefore: false,
                        cinemaLetterbox: cinemaLetterbox,
                        lutsDirectory: lutsDirectory,
                        using: pipe
                    )
                    if let finalCG = pipe.ciContext.createCGImage(gradedCI, from: gradedCI.extent) {
                        outUI = UIImage(cgImage: finalCG)
                    } else {
                        outUI = UIImage(cgImage: rawCG)
                    }
                } else {
                    outUI = UIImage(cgImage: rawCG)
                }

                Task { @MainActor in
                    self.videoThumbnails[itemID] = outUI
                }
            }
        }
    }
}
