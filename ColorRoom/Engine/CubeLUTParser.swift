import Foundation
import Metal

public struct CubeLUT {
    public let title: String
    public let dimension: Int
    public let data: [Float] // RGBA float array: dimension^3 * 4

    public func makeMetalTexture(device: MTLDevice) -> MTLTexture? {
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba32Float
        desc.width = dimension
        desc.height = dimension
        desc.depth = dimension
        desc.usage = [.shaderRead]
        desc.storageMode = .shared

        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        let bytesPerRow = dimension * 4 * MemoryLayout<Float>.stride
        let bytesPerImage = bytesPerRow * dimension
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake3D(0, 0, 0, dimension, dimension, dimension),
                mipmapLevel: 0,
                slice: 0,
                withBytes: base,
                bytesPerRow: bytesPerRow,
                bytesPerImage: bytesPerImage
            )
        }
        return texture
    }
}

public enum CubeLUTParser {
    public static func parse(url: URL) throws -> CubeLUT {
        let content = try String(contentsOf: url, encoding: .utf8)
        return try parse(string: content, defaultTitle: url.deletingPathExtension().lastPathComponent)
    }

    public static func parse(string: String, defaultTitle: String = "LUT") throws -> CubeLUT {
        var title = defaultTitle
        var dimension = 0
        var values: [Float] = []

        for rawLine in string.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }

            if line.uppercased().hasPrefix("TITLE") {
                title = line.dropFirst(5)
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                continue
            }
            if line.uppercased().hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: { $0.isWhitespace })
                if parts.count >= 2, let dim = Int(parts[1]) {
                    dimension = dim
                    values.reserveCapacity(dim * dim * dim * 4)
                }
                continue
            }
            if line.uppercased().hasPrefix("DOMAIN_") || line.uppercased().hasPrefix("LUT_1D_SIZE") {
                continue
            }

            let parts = line.split(whereSeparator: { $0.isWhitespace })
            if parts.count >= 3,
               let r = Float(parts[0]),
               let g = Float(parts[1]),
               let b = Float(parts[2]) {
                values.append(r)
                values.append(g)
                values.append(b)
                values.append(1.0)
            }
        }

        let expectedCount = dimension * dimension * dimension * 4
        guard dimension >= 2 && values.count == expectedCount else {
            throw NSError(
                domain: "CubeLUTParser",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Tệp .cube không hợp lệ hoặc sai kích thước 3D LUT (dim=\(dimension), entries=\(values.count / 4))."]
            )
        }
        return CubeLUT(title: title, dimension: dimension, data: values)
    }
}
