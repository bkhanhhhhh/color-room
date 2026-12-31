import Foundation

public enum FilmBrand: String, CaseIterable, Codable, Identifiable {
    case artistic = "Signature"
    case kodak = "Kodak 35mm"
    case fujifilm = "Fujifilm"
    case sony = "Sony"
    case canon = "Canon"
    case ricoh = "Ricoh"
    case sigma = "Sigma"
    case mine = "My LUTs"

    public var id: String { rawValue }
}

public struct ColorPreset: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var brand: FilmBrand
    public var isBuiltIn: Bool
    public var recipe: EditRecipe

    public init(
        id: UUID = UUID(),
        name: String,
        brand: FilmBrand = .mine,
        isBuiltIn: Bool = false,
        recipe: EditRecipe
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.isBuiltIn = isBuiltIn
        self.recipe = recipe
    }

    public static func presets(for brand: FilmBrand, custom: [ColorPreset]) -> [ColorPreset] {
        if brand == .mine {
            return custom
        }
        return builtInPresets.filter { $0.brand == brand }
    }

    /// Blends a film simulation preset into a base recipe using intensity [0...1]
    public static func blend(base: EditRecipe, film: EditRecipe, intensity: Float) -> EditRecipe {
        let t = max(0, min(1, intensity))
        guard t > 0.001 else { return base }

        var out = base
        out.exposure += film.exposure * t
        out.contrast = clamp(out.contrast + film.contrast * t, -1, 1)
        out.highlights = clamp(out.highlights + film.highlights * t, -1, 1)
        out.shadows = clamp(out.shadows + film.shadows * t, -1, 1)
        out.whites = clamp(out.whites + film.whites * t, -1, 1)
        out.blacks = clamp(out.blacks + film.blacks * t, -1, 1)
        out.temperature = clamp(out.temperature + film.temperature * t, -1, 1)
        out.tint = clamp(out.tint + film.tint * t, -1, 1)
        out.vibrance = clamp(out.vibrance + film.vibrance * t, -1, 1)
        out.saturation = clamp(out.saturation + film.saturation * t, -1, 1)
        out.clarity = clamp(out.clarity + film.clarity * t, -1, 1)
        out.dehaze = clamp(out.dehaze + film.dehaze * t, -1, 1)
        out.vignette = clamp(out.vignette + film.vignette * t, -1, 1)
        out.grain = clamp(out.grain + film.grain * t, 0, 1)
        out.fade = clamp(out.fade + film.fade * t, 0, 1)
        out.halation = clamp(out.halation + film.halation * t, 0, 1)
        out.bloom = clamp(out.bloom + film.bloom * t, 0, 1)

        for i in 0..<min(out.hsl.count, film.hsl.count) {
            out.hsl[i].hue = clamp(out.hsl[i].hue + film.hsl[i].hue * t, -1, 1)
            out.hsl[i].saturation = clamp(out.hsl[i].saturation + film.hsl[i].saturation * t, -1, 1)
            out.hsl[i].luminance = clamp(out.hsl[i].luminance + film.hsl[i].luminance * t, -1, 1)
        }

        // Blend 3-way color grading wheels
        out.colorGrading.shadows = blendWheel(out.colorGrading.shadows, film.colorGrading.shadows, t)
        out.colorGrading.midtones = blendWheel(out.colorGrading.midtones, film.colorGrading.midtones, t)
        out.colorGrading.highlights = blendWheel(out.colorGrading.highlights, film.colorGrading.highlights, t)
        out.colorGrading.balance = clamp(out.colorGrading.balance + film.colorGrading.balance * t, -1, 1)
        return out
    }

    private static func blendWheel(_ a: ColorWheelValue, _ b: ColorWheelValue, _ t: Float) -> ColorWheelValue {
        if b.saturation < 0.001 && abs(b.luminance) < 0.001 { return a }
        if a.saturation < 0.001 {
            return ColorWheelValue(hue: b.hue, saturation: b.saturation * t, luminance: a.luminance + b.luminance * t)
        }
        return ColorWheelValue(
            hue: b.hue,
            saturation: min(1, a.saturation * (1 - t) + b.saturation * t),
            luminance: clamp(a.luminance + b.luminance * t, -1, 1)
        )
    }

    private static func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
        max(lo, min(hi, v))
    }

    private static func make(_ name: String, _ brand: FilmBrand, _ configure: (inout EditRecipe) -> Void) -> ColorPreset {
        var r = EditRecipe()
        configure(&r)
        return ColorPreset(name: name, brand: brand, isBuiltIn: true, recipe: r)
    }

    // MARK: - Complete Film Simulation Catalog
    public static let builtInPresets: [ColorPreset] = [
        // ==================== SIGNATURE (CURATED FILM MASTERPIECES) ====================
        make("Porcelain Blush", .artistic) { r in
            // Silky luminous porcelain skin, pastel blush-pink silk highlights, deep burgundy velvet backdrop, whisper-soft Pro-Mist glow
            r.exposure = 0.08; r.contrast = 0.08; r.highlights = -0.22; r.shadows = 0.16; r.blacks = 0.06
            r.temperature = 0.06; r.tint = 0.07; r.vibrance = 0.10; r.saturation = -0.06
            r.fade = 0.07; r.grain = 0.08; r.bloom = 0.18; r.halation = 0.08
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: -0.04, saturation: 0.16, luminance: -0.12)
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.03, saturation: -0.10, luminance: 0.12)
            r.hsl[HSLColorBand.magenta.rawValue] = HSLAdjustment(hue: -0.04, saturation: 0.08, luminance: 0.08)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.16, saturation: -0.24, luminance: -0.14)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.04, saturation: 0.06, luminance: 0.01)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.94, saturation: 0.09, luminance: 0.02)
        },
        make("Velvet Crimson", .artistic) { r in
            // Deep velvety crimson reds, porcelain rosy skin, dark emerald foliage, soft matte shadows
            r.exposure = 0.06; r.contrast = 0.16; r.highlights = -0.22; r.shadows = 0.14; r.blacks = -0.06
            r.temperature = 0.08; r.tint = 0.05; r.vibrance = 0.14; r.saturation = -0.06
            r.fade = 0.11; r.grain = 0.18; r.bloom = 0.18; r.halation = 0.14
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: -0.04, saturation: 0.24, luminance: -0.10)
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.03, saturation: -0.06, luminance: 0.10)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.22, saturation: -0.30, luminance: -0.22)
            r.hsl[HSLColorBand.yellow.rawValue] = HSLAdjustment(hue: -0.08, saturation: 0.10, luminance: -0.06)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.48, saturation: 0.14, luminance: -0.02)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.06, saturation: 0.12, luminance: 0.02)
        },
        make("Velvet Flash 35", .artistic) { r in
            // Nostalgic 35mm direct-flash film: creamy ivory highlights, glowing rosy-peach skin, deep mahogany-crimson drapes, soft matte fade
            r.exposure = 0.06; r.contrast = 0.12; r.highlights = -0.16; r.shadows = 0.18; r.whites = 0.06; r.blacks = 0.08
            r.temperature = 0.15; r.tint = 0.04; r.vibrance = 0.10; r.saturation = -0.08
            r.fade = 0.13; r.grain = 0.22; r.bloom = 0.16; r.halation = 0.22
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: -0.03, saturation: 0.18, luminance: -0.14)
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.02, saturation: -0.06, luminance: 0.10)
            r.hsl[HSLColorBand.yellow.rawValue] = HSLAdjustment(hue: -0.06, saturation: 0.12, luminance: 0.04)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.14, saturation: -0.22, luminance: -0.16)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.12, saturation: 0.10, luminance: 0.01)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.10, saturation: 0.14, luminance: 0.02)
        },
        make("Instax Soft", .artistic) { r in
            // Dreamy Fujifilm Instax Mini instant film: lifted cool-minty teal shadows, pastel pearl skin, muted pine greens, soft instant-print fade
            r.exposure = 0.08; r.contrast = 0.06; r.highlights = -0.24; r.shadows = 0.20; r.blacks = 0.12
            r.temperature = 0.04; r.tint = 0.03; r.vibrance = 0.06; r.saturation = -0.14
            r.fade = 0.17; r.grain = 0.15; r.bloom = 0.14
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.02, saturation: -0.08, luminance: 0.10)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.18, saturation: -0.26, luminance: -0.12)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.14, saturation: -0.16, luminance: -0.04)
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: -0.02, saturation: 0.10, luminance: -0.06)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.48, saturation: 0.16, luminance: 0.02)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.08, saturation: 0.10, luminance: 0.01)
        },
        make("Alpine Emerald", .artistic) { r in
            // Misty slate peaks, deep pine-emerald forest, turquoise-jade water, warm golden autumn pines
            r.contrast = 0.20; r.highlights = -0.20; r.shadows = -0.12; r.blacks = -0.08
            r.temperature = -0.06; r.tint = -0.04; r.vibrance = 0.16; r.saturation = -0.12
            r.clarity = 0.14; r.fade = 0.09; r.grain = 0.16; r.bloom = 0.10
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.18, saturation: 0.10, luminance: -0.20)
            r.hsl[HSLColorBand.aqua.rawValue] = HSLAdjustment(hue: -0.06, saturation: 0.24, luminance: -0.08)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.18, saturation: -0.18, luminance: -0.10)
            r.hsl[HSLColorBand.yellow.rawValue] = HSLAdjustment(hue: -0.12, saturation: 0.18, luminance: 0.04)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.46, saturation: 0.22, luminance: -0.03)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.11, saturation: 0.14, luminance: 0.01)
        },
        make("Twilight Bloom", .artistic) { r in
            // Deep Prussian-teal twilight sky + glowing amber fairy lights with dreamy Pro-Mist & Halation
            r.exposure = 0.04; r.contrast = 0.18; r.highlights = -0.12; r.shadows = 0.12
            r.temperature = 0.10; r.tint = 0.04; r.vibrance = 0.20; r.saturation = 0.04
            r.fade = 0.08; r.grain = 0.20; r.bloom = 0.44; r.halation = 0.38; r.vignette = -0.20
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.16, saturation: 0.18, luminance: -0.18)
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.04, saturation: 0.26, luminance: 0.06)
            r.hsl[HSLColorBand.yellow.rawValue] = HSLAdjustment(hue: -0.10, saturation: 0.22, luminance: 0.08)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.56, saturation: 0.32, luminance: -0.04)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.09, saturation: 0.30, luminance: 0.04)
        },
        make("Ektar 100 Slide", .artistic) { r in
            // Crisp high-altitude mountain sunlight, deep cobalt sky, vivid vermilion reds, punchy contrast
            r.contrast = 0.28; r.highlights = -0.08; r.shadows = -0.14; r.whites = 0.10; r.blacks = -0.10
            r.temperature = 0.04; r.vibrance = 0.28; r.saturation = 0.14; r.clarity = 0.22; r.grain = 0.14
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: 0.04, saturation: 0.26, luminance: -0.06)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.06, saturation: 0.26, luminance: -0.14)
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: 0.0, saturation: 0.14, luminance: 0.04)
        },
        make("Tokyo Street 400", .artistic) { r in
            // Sunlit everyday 35mm street film, warm creamy highlights, deep indigo denim, crisp charcoal
            r.exposure = 0.06; r.contrast = 0.16; r.highlights = -0.18; r.shadows = 0.10
            r.temperature = 0.16; r.tint = 0.02; r.vibrance = 0.08; r.saturation = -0.10
            r.fade = 0.09; r.grain = 0.20; r.bloom = 0.12
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.10, saturation: -0.12, luminance: -0.18)
            r.hsl[HSLColorBand.yellow.rawValue] = HSLAdjustment(hue: -0.06, saturation: 0.12, luminance: 0.06)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.11, saturation: 0.16, luminance: 0.01)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.54, saturation: 0.08, luminance: -0.02)
        },
        make("Wong Kar-wai 90s", .artistic) { r in
            // Iconic Hong Kong 90s cinema: emerald-jade shadows, amber neon midtones, heavy Halation
            r.contrast = 0.24; r.highlights = -0.14; r.shadows = 0.08; r.temperature = 0.10; r.tint = -0.12
            r.vibrance = 0.18; r.fade = 0.14; r.grain = 0.28; r.halation = 0.52; r.bloom = 0.36; r.vignette = -0.26
            r.colorGrading.shadows = ColorWheelValue(hue: 0.42, saturation: 0.34, luminance: -0.04)
            r.colorGrading.midtones = ColorWheelValue(hue: 0.10, saturation: 0.22, luminance: 0.0)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.06, saturation: 0.24, luminance: 0.02)
        },
        make("Leica Monochrom", .artistic) { r in
            // High-acutance silver-gelatin B&W with rich micro-contrast and luminous skin
            r.contrast = 0.38; r.highlights = 0.10; r.shadows = -0.16; r.blacks = -0.14
            r.saturation = -1.0; r.clarity = 0.30; r.grain = 0.18; r.vignette = -0.18
        },

        // ==================== KODAK & 35MM ANALOG ====================
        make("Kodak Gold 200", .kodak) { r in
            r.exposure = 0.12; r.contrast = 0.10; r.highlights = -0.18; r.shadows = 0.16
            r.temperature = 0.24; r.tint = 0.03; r.vibrance = 0.18; r.saturation = 0.04
            r.fade = 0.09; r.grain = 0.20; r.bloom = 0.16; r.halation = 0.10
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.16, saturation: 0.14, luminance: 0.04)
            r.hsl[HSLColorBand.aqua.rawValue] = HSLAdjustment(hue: -0.08, saturation: 0.16, luminance: 0.02)
            r.hsl[HSLColorBand.yellow.rawValue] = HSLAdjustment(hue: -0.08, saturation: 0.18, luminance: 0.06)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.11, saturation: 0.24, luminance: 0.02)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.50, saturation: 0.10, luminance: 0.02)
        },
        make("Kodak ColorPlus", .kodak) { r in
            r.exposure = 0.08; r.contrast = 0.18; r.highlights = -0.14; r.shadows = 0.06; r.blacks = -0.06
            r.temperature = 0.28; r.tint = 0.06; r.vibrance = 0.14; r.saturation = -0.04
            r.fade = 0.11; r.grain = 0.24; r.halation = 0.12; r.bloom = 0.12
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.05, saturation: 0.16, luminance: 0.06)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.12, saturation: -0.18, luminance: -0.10)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.10, saturation: -0.08, luminance: -0.06)
            r.colorGrading.midtones = ColorWheelValue(hue: 0.09, saturation: 0.20, luminance: 0.0)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.44, saturation: 0.12, luminance: -0.02)
        },
        make("Portra 400", .kodak) { r in
            r.exposure = 0.14; r.contrast = -0.06; r.highlights = -0.24; r.shadows = 0.22
            r.temperature = 0.14; r.tint = 0.06; r.vibrance = 0.12; r.saturation = -0.06
            r.fade = 0.12; r.grain = 0.16; r.bloom = 0.14
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: 0.0, saturation: -0.06, luminance: 0.10)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.08, saturation: -0.16, luminance: -0.04)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.54, saturation: 0.10, luminance: 0.03)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.10, saturation: 0.16, luminance: 0.0)
        },
        make("Portra 800", .kodak) { r in
            r.exposure = 0.10; r.contrast = 0.12; r.highlights = -0.18; r.shadows = 0.18
            r.temperature = 0.20; r.tint = 0.06; r.vibrance = 0.22; r.saturation = 0.08
            r.fade = 0.08; r.grain = 0.26; r.bloom = 0.22; r.halation = 0.16
            r.colorGrading.highlights = ColorWheelValue(hue: 0.09, saturation: 0.22, luminance: 0.02)
        },
        make("Ultramax 400", .kodak) { r in
            r.contrast = 0.22; r.highlights = -0.10; r.shadows = 0.08; r.temperature = 0.12
            r.vibrance = 0.24; r.saturation = 0.12; r.grain = 0.26; r.fade = 0.06
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.06, saturation: 0.22, luminance: -0.08)
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: 0.04, saturation: 0.20, luminance: -0.04)
        },
        make("CineStill 800T", .kodak) { r in
            r.contrast = 0.22; r.highlights = 0.08; r.shadows = 0.14; r.temperature = -0.26; r.tint = 0.06
            r.vibrance = 0.18; r.grain = 0.26; r.vignette = -0.20; r.halation = 0.62; r.bloom = 0.34
            r.colorGrading.shadows = ColorWheelValue(hue: 0.52, saturation: 0.30, luminance: -0.04)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.05, saturation: 0.24, luminance: 0.04)
        },
        make("Ilford HP5", .kodak) { r in
            r.contrast = 0.28; r.highlights = 0.06; r.shadows = -0.08; r.blacks = -0.12
            r.saturation = -1.0; r.clarity = 0.20; r.grain = 0.32; r.fade = 0.10
        },

        // ==================== FUJIFILM ====================
        make("Classic Chrome", .fujifilm) { r in
            r.contrast = 0.20; r.highlights = -0.22; r.shadows = -0.14; r.blacks = -0.06
            r.temperature = -0.04; r.saturation = -0.22; r.vibrance = 0.08; r.clarity = 0.14; r.fade = 0.06
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.18, saturation: -0.28, luminance: -0.12)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.12, saturation: -0.35, luminance: -0.14)
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: 0.05, saturation: 0.10, luminance: -0.06)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.56, saturation: 0.12, luminance: -0.02)
        },
        make("Classic Neg.", .fujifilm) { r in
            r.contrast = 0.28; r.highlights = -0.16; r.shadows = -0.18; r.temperature = 0.08; r.tint = 0.05
            r.saturation = -0.14; r.fade = 0.10; r.grain = 0.14
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: 0.08, saturation: 0.18, luminance: -0.10)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.22, saturation: -0.28, luminance: -0.18)
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.06, saturation: 0.10, luminance: 0.05)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.48, saturation: 0.18, luminance: -0.04)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.08, saturation: 0.16, luminance: 0.02)
        },
        make("Nostalgic Neg.", .fujifilm) { r in
            r.exposure = 0.08; r.contrast = 0.12; r.highlights = -0.24; r.shadows = 0.18
            r.temperature = 0.24; r.tint = 0.04; r.vibrance = 0.12; r.saturation = -0.08; r.fade = 0.10
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.04, saturation: 0.16, luminance: 0.06)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.14, saturation: -0.18, luminance: -0.06)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.10, saturation: 0.24, luminance: 0.02)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.52, saturation: 0.10, luminance: 0.02)
        },
        make("Reala Ace", .fujifilm) { r in
            r.contrast = 0.16; r.highlights = -0.14; r.shadows = 0.10; r.whites = 0.06
            r.temperature = 0.02; r.vibrance = 0.14; r.saturation = 0.04; r.clarity = 0.10
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.05, saturation: -0.08, luminance: -0.04)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.05, saturation: 0.08, luminance: -0.06)
        },
        make("Provia", .fujifilm) { r in
            r.contrast = 0.10; r.highlights = -0.08; r.shadows = 0.06
            r.vibrance = 0.12; r.saturation = 0.08
        },
        make("Velvia", .fujifilm) { r in
            r.contrast = 0.26; r.highlights = -0.10; r.shadows = -0.14; r.blacks = -0.08
            r.vibrance = 0.34; r.saturation = 0.28; r.clarity = 0.16
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.06, saturation: 0.24, luminance: -0.10)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.04, saturation: 0.26, luminance: -0.12)
            r.hsl[HSLColorBand.magenta.rawValue] = HSLAdjustment(hue: 0.0, saturation: 0.20, luminance: 0.0)
        },
        make("Astia", .fujifilm) { r in
            r.exposure = 0.08; r.contrast = -0.04; r.highlights = -0.16; r.shadows = 0.18
            r.temperature = 0.06; r.tint = 0.04; r.vibrance = 0.16; r.saturation = 0.04
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: 0.0, saturation: -0.06, luminance: 0.10)
        },
        make("Pro Neg. Hi", .fujifilm) { r in
            r.contrast = 0.22; r.highlights = -0.12; r.shadows = -0.10; r.saturation = -0.12
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: 0.02, saturation: -0.08, luminance: 0.08)
        },
        make("Pro Neg. Std", .fujifilm) { r in
            r.contrast = -0.12; r.highlights = -0.18; r.shadows = 0.20; r.saturation = -0.16; r.fade = 0.08
        },
        make("Eterna", .fujifilm) { r in
            r.contrast = -0.18; r.highlights = -0.30; r.shadows = 0.24; r.saturation = -0.32; r.fade = 0.16
            r.colorGrading.shadows = ColorWheelValue(hue: 0.54, saturation: 0.16, luminance: 0.03)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.12, saturation: 0.10, luminance: 0.0)
        },
        make("Bleach Bypass", .fujifilm) { r in
            r.contrast = 0.42; r.highlights = 0.10; r.shadows = -0.24; r.blacks = -0.14
            r.saturation = -0.55; r.clarity = 0.30; r.grain = 0.16
            r.colorGrading.shadows = ColorWheelValue(hue: 0.58, saturation: 0.12, luminance: -0.04)
        },
        make("Acros", .fujifilm) { r in
            r.contrast = 0.34; r.highlights = 0.08; r.shadows = -0.14; r.blacks = -0.12
            r.saturation = -1.0; r.clarity = 0.22; r.grain = 0.22
        },

        // ==================== SONY CREATIVE LOOK ====================
        make("FL (Film)", .sony) { r in
            r.contrast = 0.24; r.highlights = -0.18; r.shadows = -0.10; r.saturation = -0.20; r.vibrance = 0.10
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.12, saturation: 0.12, luminance: -0.16)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.14, saturation: -0.28, luminance: -0.12)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.58, saturation: 0.16, luminance: -0.02)
            r.fade = 0.06
        },
        make("IN (Instant)", .sony) { r in
            r.contrast = -0.10; r.highlights = -0.22; r.shadows = 0.18; r.saturation = -0.26; r.fade = 0.18; r.grain = 0.16
            r.colorGrading.shadows = ColorWheelValue(hue: 0.44, saturation: 0.18, luminance: 0.04)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.12, saturation: 0.14, luminance: 0.0)
        },
        make("VV2 (Vivid)", .sony) { r in
            r.exposure = 0.10; r.contrast = 0.18; r.highlights = -0.10; r.shadows = 0.12
            r.vibrance = 0.28; r.saturation = 0.18; r.clarity = 0.12
        },
        make("PT (Portrait)", .sony) { r in
            r.exposure = 0.10; r.contrast = -0.06; r.highlights = -0.16; r.shadows = 0.18
            r.temperature = 0.08; r.tint = 0.05; r.vibrance = 0.10
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: 0.0, saturation: -0.08, luminance: 0.12)
        },
        make("SH (Soft High)", .sony) { r in
            r.exposure = 0.26; r.contrast = -0.18; r.highlights = -0.12; r.shadows = 0.30
            r.temperature = -0.04; r.saturation = -0.16; r.fade = 0.12
        },
        make("S-Cinetone", .sony) { r in
            r.contrast = 0.06; r.highlights = -0.26; r.shadows = 0.14; r.temperature = 0.06
            r.saturation = -0.12; r.vibrance = 0.08; r.fade = 0.08
            r.colorGrading.midtones = ColorWheelValue(hue: 0.08, saturation: 0.10, luminance: 0.0)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.56, saturation: 0.12, luminance: 0.0)
        },
        make("BW (Mono)", .sony) { r in
            r.contrast = 0.28; r.shadows = -0.08; r.saturation = -1.0; r.clarity = 0.18
        },

        // ==================== CANON PICTURE STYLE ====================
        make("Canon Portrait", .canon) { r in
            r.exposure = 0.10; r.contrast = 0.04; r.highlights = -0.14; r.shadows = 0.16
            r.temperature = 0.10; r.tint = 0.08; r.vibrance = 0.12
            r.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: 0.04, saturation: 0.10, luminance: 0.06)
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.02, saturation: 0.04, luminance: 0.10)
        },
        make("Canon Landscape", .canon) { r in
            r.contrast = 0.18; r.highlights = -0.14; r.shadows = 0.08; r.vibrance = 0.26; r.clarity = 0.14
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.06, saturation: 0.24, luminance: -0.10)
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.04, saturation: 0.22, luminance: -0.06)
        },
        make("Canon Warm Film", .canon) { r in
            r.exposure = 0.08; r.contrast = 0.12; r.highlights = -0.20; r.shadows = 0.16
            r.temperature = 0.22; r.tint = 0.06; r.fade = 0.10; r.grain = 0.16
            r.colorGrading.highlights = ColorWheelValue(hue: 0.09, saturation: 0.18, luminance: 0.0)
        },
        make("Canon Neutral", .canon) { r in
            r.contrast = -0.08; r.highlights = -0.16; r.shadows = 0.14; r.saturation = -0.10
        },
        make("Canon CineLog", .canon) { r in
            r.contrast = 0.18; r.highlights = -0.28; r.shadows = 0.12; r.saturation = -0.18; r.fade = 0.12
            r.colorGrading.shadows = ColorWheelValue(hue: 0.54, saturation: 0.24, luminance: -0.03)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.08, saturation: 0.20, luminance: 0.02)
        },

        // ==================== RICOH GR ====================
        make("Positive Film", .ricoh) { r in
            r.contrast = 0.30; r.highlights = -0.12; r.shadows = -0.18; r.blacks = -0.10
            r.temperature = 0.08; r.vibrance = 0.18; r.saturation = 0.08; r.clarity = 0.18; r.vignette = -0.22
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.10, saturation: -0.12, luminance: -0.14)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.08, saturation: 0.14, luminance: -0.16)
        },
        make("Negative Film", .ricoh) { r in
            r.contrast = 0.14; r.highlights = -0.22; r.shadows = 0.16; r.temperature = 0.12; r.tint = 0.04
            r.saturation = -0.16; r.fade = 0.12; r.grain = 0.18
            r.colorGrading.shadows = ColorWheelValue(hue: 0.46, saturation: 0.16, luminance: 0.02)
        },
        make("GR Retro", .ricoh) { r in
            r.contrast = 0.10; r.temperature = 0.26; r.saturation = -0.28; r.fade = 0.18; r.vignette = -0.28; r.grain = 0.24
            r.colorGrading.midtones = ColorWheelValue(hue: 0.11, saturation: 0.20, luminance: 0.0)
        },
        make("Hi-Contrast B&W", .ricoh) { r in
            r.contrast = 0.52; r.highlights = 0.14; r.shadows = -0.30; r.blacks = -0.22
            r.saturation = -1.0; r.clarity = 0.36; r.grain = 0.32; r.vignette = -0.25
        },
        make("Cross Process", .ricoh) { r in
            r.contrast = 0.26; r.temperature = -0.12; r.tint = 0.14; r.vibrance = 0.20
            r.colorGrading.shadows = ColorWheelValue(hue: 0.48, saturation: 0.30, luminance: -0.04)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.14, saturation: 0.26, luminance: 0.04)
        },

        // ==================== SIGMA fp ====================
        make("Teal & Orange", .sigma) { r in
            r.contrast = 0.22; r.highlights = -0.16; r.shadows = 0.08; r.vibrance = 0.16; r.clarity = 0.14
            r.colorGrading.shadows = ColorWheelValue(hue: 0.53, saturation: 0.38, luminance: -0.04)
            r.colorGrading.highlights = ColorWheelValue(hue: 0.08, saturation: 0.32, luminance: 0.02)
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.20, saturation: 0.15, luminance: -0.10)
            r.hsl[HSLColorBand.orange.rawValue] = HSLAdjustment(hue: -0.05, saturation: 0.22, luminance: 0.04)
        },
        make("Powder Blue", .sigma) { r in
            r.exposure = 0.14; r.contrast = -0.08; r.highlights = -0.16; r.shadows = 0.20
            r.temperature = -0.22; r.saturation = -0.18; r.fade = 0.10
            r.colorGrading.highlights = ColorWheelValue(hue: 0.56, saturation: 0.20, luminance: 0.04)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.58, saturation: 0.14, luminance: 0.02)
        },
        make("Forest Green", .sigma) { r in
            r.contrast = 0.18; r.highlights = -0.18; r.shadows = -0.08; r.temperature = -0.06; r.tint = -0.10
            r.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.14, saturation: 0.18, luminance: -0.16)
            r.colorGrading.shadows = ColorWheelValue(hue: 0.42, saturation: 0.22, luminance: -0.03)
        },
        make("FOV Classic Blue", .sigma) { r in
            r.contrast = 0.24; r.temperature = -0.14; r.vibrance = 0.22; r.clarity = 0.20
            r.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.08, saturation: 0.32, luminance: -0.16)
        },
        make("Warm Gold", .sigma) { r in
            r.contrast = 0.16; r.temperature = 0.30; r.vibrance = 0.18; r.fade = 0.08
            r.colorGrading.midtones = ColorWheelValue(hue: 0.11, saturation: 0.24, luminance: 0.02)
        }
    ]
}
