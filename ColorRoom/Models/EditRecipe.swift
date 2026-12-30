import Foundation
import CoreGraphics

// MARK: - HSL Channel
public enum HSLColorBand: Int, CaseIterable, Codable, Identifiable {
    case red = 0, orange, yellow, green, aqua, blue, purple, magenta

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .red: return "Đỏ"
        case .orange: return "Cam"
        case .yellow: return "Vàng"
        case .green: return "Lục"
        case .aqua: return "Cyan"
        case .blue: return "Lam"
        case .purple: return "Tím"
        case .magenta: return "Hồng"
        }
    }

    /// Approximate center hue in degrees [0, 360)
    public var centerHue: Float {
        switch self {
        case .red: return 0
        case .orange: return 30
        case .yellow: return 60
        case .green: return 120
        case .aqua: return 180
        case .blue: return 230
        case .purple: return 275
        case .magenta: return 320
        }
    }
}

public struct HSLAdjustment: Codable, Equatable {
    public var hue: Float = 0         // -1.0 ... +1.0
    public var saturation: Float = 0  // -1.0 ... +1.0
    public var luminance: Float = 0   // -1.0 ... +1.0

    public init(hue: Float = 0, saturation: Float = 0, luminance: Float = 0) {
        self.hue = hue
        self.saturation = saturation
        self.luminance = luminance
    }

    public var isIdentity: Bool {
        abs(hue) < 0.001 && abs(saturation) < 0.001 && abs(luminance) < 0.001
    }
}

// MARK: - Tone Curve
public struct CurvePoint: Codable, Equatable, Identifiable {
    public var id: UUID
    public var x: Float // 0 ... 1
    public var y: Float // 0 ... 1

    public init(id: UUID = UUID(), x: Float, y: Float) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public enum CurveChannel: String, CaseIterable, Codable, Identifiable {
    case rgb = "RGB"
    case red = "R"
    case green = "G"
    case blue = "B"

    public var id: String { rawValue }
}

public struct ToneCurveSettings: Codable, Equatable {
    public var rgb: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    public var red: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    public var green: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    public var blue: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]

    public init() {}

    public func points(for channel: CurveChannel) -> [CurvePoint] {
        switch channel {
        case .rgb: return rgb
        case .red: return red
        case .green: return green
        case .blue: return blue
        }
    }

    public mutating func setPoints(_ points: [CurvePoint], for channel: CurveChannel) {
        let sorted = points.sorted { $0.x < $1.x }
        switch channel {
        case .rgb: rgb = sorted
        case .red: red = sorted
        case .green: green = sorted
        case .blue: blue = sorted
        }
    }

    /// Evaluates a monotonic cubic / Catmull-Rom curve into a 256-entry LUT [0...1]
    public static func sampleLUT(points: [CurvePoint]) -> [Float] {
        let pts = points.sorted { $0.x < $1.x }
        guard pts.count >= 2 else {
            return (0..<256).map { Float($0) / 255.0 }
        }
        var lut = [Float](repeating: 0, count: 256)
        for i in 0..<256 {
            let x = Float(i) / 255.0
            if x <= pts.first!.x {
                lut[i] = max(0, min(1, pts.first!.y))
                continue
            }
            if x >= pts.last!.x {
                lut[i] = max(0, min(1, pts.last!.y))
                continue
            }
            // Find segment
            var seg = 0
            for j in 0..<(pts.count - 1) {
                if x >= pts[j].x && x <= pts[j + 1].x {
                    seg = j
                    break
                }
            }
            let p0 = pts[max(0, seg - 1)]
            let p1 = pts[seg]
            let p2 = pts[seg + 1]
            let p3 = pts[min(pts.count - 1, seg + 2)]

            let dx = max(0.0001, p2.x - p1.x)
            let t = (x - p1.x) / dx
            let t2 = t * t
            let t3 = t2 * t

            // Catmull-Rom spline
            let y = 0.5 * (
                (2.0 * p1.y) +
                (-p0.y + p2.y) * t +
                (2.0 * p0.y - 5.0 * p1.y + 4.0 * p2.y - p3.y) * t2 +
                (-p0.y + 3.0 * p1.y - 3.0 * p2.y + p3.y) * t3
            )
            lut[i] = max(0, min(1, y))
        }
        return lut
    }
}

// MARK: - 3-Way Color Grading Wheels
public struct ColorWheelValue: Codable, Equatable {
    public var hue: Float = 0        // 0 ... 1 (0..360 deg)
    public var saturation: Float = 0 // 0 ... 1
    public var luminance: Float = 0  // -1 ... +1

    public init(hue: Float = 0, saturation: Float = 0, luminance: Float = 0) {
        self.hue = hue
        self.saturation = saturation
        self.luminance = luminance
    }

    public var rgbTint: SIMD3<Float> {
        guard saturation > 0.001 else { return SIMD3<Float>(0, 0, 0) }
        let angle = hue * 2.0 * .pi
        let r = cos(angle)
        let g = cos(angle - 2.0 * .pi / 3.0)
        let b = cos(angle - 4.0 * .pi / 3.0)
        return SIMD3<Float>(r, g, b) * saturation * 0.35
    }
}

public struct ColorGradingSettings: Codable, Equatable {
    public var shadows = ColorWheelValue()
    public var midtones = ColorWheelValue()
    public var highlights = ColorWheelValue()
    public var balance: Float = 0 // -1 ... +1

    public init() {}
}

// MARK: - Crop & Geometry
public enum AspectRatioPreset: String, CaseIterable, Codable, Identifiable {
    case free = "Tự do"
    case original = "Gốc"
    case square = "1:1"
    case portrait4x5 = "4:5"
    case classic3x2 = "3:2"
    case cinema16x9 = "16:9"
    case story9x16 = "9:16"

    public var id: String { rawValue }

    public var ratio: CGFloat? {
        switch self {
        case .free, .original: return nil
        case .square: return 1.0
        case .portrait4x5: return 4.0 / 5.0
        case .classic3x2: return 3.0 / 2.0
        case .cinema16x9: return 16.0 / 9.0
        case .story9x16: return 9.0 / 16.0
        }
    }
}

public struct CropSettings: Codable, Equatable {
    public var straightenDegrees: Float = 0  // -45 ... +45
    public var quarterTurns: Int = 0         // 0, 1, 2, 3 (90 deg clockwise)
    public var flipHorizontal: Bool = false
    public var flipVertical: Bool = false
    public var aspectPreset: AspectRatioPreset = .original
    // Normalized crop rect in [0, 1]
    public var cropX: Float = 0
    public var cropY: Float = 0
    public var cropWidth: Float = 1
    public var cropHeight: Float = 1

    public init() {}

    public var isIdentity: Bool {
        abs(straightenDegrees) < 0.01 &&
        (quarterTurns % 4) == 0 &&
        !flipHorizontal && !flipVertical &&
        cropX == 0 && cropY == 0 && cropWidth == 1 && cropHeight == 1
    }
}

// MARK: - AI Portrait Retouch
public struct PortraitRetouchSettings: Codable, Equatable {
    public var enabled: Bool = false
    public var skinSmooth: Float = 0     // 0 ... 1
    public var eyeBrighten: Float = 0    // 0 ... 1
    public var teethWhiten: Float = 0    // 0 ... 1
    public var faceRelight: Float = 0    // -1 ... +1

    public init() {}

    public var hasEffect: Bool {
        enabled && (skinSmooth > 0.01 || eyeBrighten > 0.01 || teethWhiten > 0.01 || abs(faceRelight) > 0.01)
    }
}

// MARK: - AI Subject / Background Local Mask Adjustment
public enum LocalMaskKind: String, CaseIterable, Codable, Identifiable {
    case subject = "Chủ thể (AI)"
    case background = "Hậu cảnh (AI)"

    public var id: String { rawValue }
}

public struct LocalMaskAdjustment: Codable, Equatable, Identifiable {
    public var id: UUID = UUID()
    public var kind: LocalMaskKind = .subject
    public var enabled: Bool = false
    public var exposure: Float = 0       // -2 ... +2
    public var contrast: Float = 0       // -1 ... +1
    public var temperature: Float = 0    // -1 ... +1
    public var saturation: Float = 0     // -1 ... +1
    public var clarity: Float = 0        // -1 ... +1

    public init(kind: LocalMaskKind = .subject, enabled: Bool = false) {
        self.kind = kind
        self.enabled = enabled
    }
}

// MARK: - Linear Sky Gradient & Radial Spotlight Masks (Lightroom-style)
public struct LinearGradientMask: Codable, Equatable {
    public var enabled: Bool = false
    public var startY: Float = 0.05      // 0 ... 1 (top of sky)
    public var endY: Float = 0.48        // 0 ... 1 (horizon feather)
    public var invert: Bool = false
    public var exposure: Float = -0.55   // default gentle sky darken
    public var contrast: Float = 0.12
    public var temperature: Float = -0.10
    public var saturation: Float = 0.15

    public init() {}
}

public struct RadialMask: Codable, Equatable {
    public var enabled: Bool = false
    public var centerX: Float = 0.5      // 0 ... 1
    public var centerY: Float = 0.45     // 0 ... 1
    public var radius: Float = 0.36      // 0.08 ... 0.90
    public var feather: Float = 0.45     // 0.05 ... 0.95
    public var invert: Bool = false      // false = inside spotlight, true = outside darken
    public var exposure: Float = 0.35
    public var contrast: Float = 0.08
    public var temperature: Float = 0.05
    public var saturation: Float = 0.08

    public init() {}
}

// MARK: - Object Removal Brush Stroke
public struct NormalizedPoint: Codable, Equatable {
    public var x: Float
    public var y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

public struct HealStroke: Codable, Equatable, Identifiable {
    public var id: UUID = UUID()
    public var points: [NormalizedPoint]
    public var radius: Float // normalized width fraction, e.g. 0.03

    public init(id: UUID = UUID(), points: [NormalizedPoint], radius: Float = 0.03) {
        self.id = id
        self.points = points
        self.radius = radius
    }
}

// MARK: - RAW Decoding Parameters
public struct RAWSettings: Codable, Equatable {
    public var boostAmount: Float = 0.5          // 0 ... 1
    public var shadowBias: Float = 0.0           // -1 ... +1
    public var luminanceNoise: Float = 0.15      // 0 ... 1
    public var colorNoise: Float = 0.25          // 0 ... 1

    public init() {}
}

// MARK: - Film Frame / Border ("Khung ảnh")
public enum FrameStyle: String, CaseIterable, Codable, Identifiable {
    case none = "Không"
    case thinWhite = "Viền trắng mảnh"
    case creamPaper = "Giấy Film kem"
    case minimalEXIF = "Viền mảnh + EXIF"
    case polaroidEXIF = "Polaroid EXIF"
    case film35mm = "Cuộn phim 35mm"
    case blackBorder = "Viền đen"
    case cinemaLetterbox = "Cinema 2.39"

    public var id: String { rawValue }
}

public struct FrameSettings: Codable, Equatable {
    public var style: FrameStyle = .none
    public var borderThickness: Float = 0.032 // 0.008 ... 0.12 (slender default!)
    public var showEXIFCaption: Bool = true
    public var showDateStamp: Bool = false    // Analog '26 12 30 glowing orange date stamp

    public init() {}
}

// MARK: - Master EditRecipe
public struct EditRecipe: Codable, Equatable {
    // Film Simulation (Fujifilm / Sony / Canon / Ricoh / Sigma)
    public var filmSimulationName: String? = nil
    public var filmIntensity: Float = 1.0 // 0.0 ... 1.0

    // Frame ("Khung ảnh")
    public var frame = FrameSettings()

    // Light
    public var exposure: Float = 0        // -4.0 ... +4.0 EV
    public var contrast: Float = 0        // -1.0 ... +1.0
    public var highlights: Float = 0      // -1.0 ... +1.0
    public var shadows: Float = 0         // -1.0 ... +1.0
    public var whites: Float = 0          // -1.0 ... +1.0
    public var blacks: Float = 0          // -1.0 ... +1.0

    // Color
    public var temperature: Float = 0     // -1.0 (cool) ... +1.0 (warm)
    public var tint: Float = 0            // -1.0 (green) ... +1.0 (magenta)
    public var vibrance: Float = 0        // -1.0 ... +1.0
    public var saturation: Float = 0      // -1.0 ... +1.0

    // HSL (8 bands)
    public var hsl: [HSLAdjustment] = Array(repeating: HSLAdjustment(), count: 8)

    // Tone Curve
    public var toneCurve = ToneCurveSettings()

    // 3-Way Color Grading
    public var colorGrading = ColorGradingSettings()

    // Detail & AI Denoise
    public var clarity: Float = 0         // -1.0 ... +1.0
    public var sharpening: Float = 0      // 0.0 ... 1.0
    public var dehaze: Float = 0          // -1.0 ... +1.0
    public var aiDenoise: Float = 0       // 0.0 ... 1.0

    // Effects & Optical Film
    public var vignette: Float = 0        // -1.0 ... +1.0
    public var grain: Float = 0           // 0.0 ... 1.0
    public var fade: Float = 0            // 0.0 ... 1.0
    public var halation: Float = 0        // 0.0 ... 1.0 (35mm red highlight scatter)
    public var bloom: Float = 0           // 0.0 ... 1.0 (Black Pro-Mist highlight glow)

    // 3D LUT
    public var lutFileName: String? = nil
    public var lutIntensity: Float = 1.0  // 0.0 ... 1.0

    // Crop & Geometry
    public var crop = CropSettings()

    // RAW Decode
    public var raw = RAWSettings()

    // On-device AI & Geometric Masks
    public var subjectMask = LocalMaskAdjustment(kind: .subject, enabled: false)
    public var backgroundMask = LocalMaskAdjustment(kind: .background, enabled: false)
    public var linearMask = LinearGradientMask()
    public var radialMask = RadialMask()
    public var portraitRetouch = PortraitRetouchSettings()
    public var healStrokes: [HealStroke] = []

    public init() {}

    public mutating func reset() {
        self = EditRecipe()
    }
}
