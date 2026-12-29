import Foundation

public struct ColorPreset: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var category: String
    public var isBuiltIn: Bool
    public var recipe: EditRecipe

    public init(
        id: UUID = UUID(),
        name: String,
        category: String = "Tùy chỉnh",
        isBuiltIn: Bool = false,
        recipe: EditRecipe
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.isBuiltIn = isBuiltIn
        self.recipe = recipe
    }

    public static let builtInPresets: [ColorPreset] = {
        var list: [ColorPreset] = []

        // 1. Portra 400
        var portra = EditRecipe()
        portra.exposure = 0.15
        portra.contrast = -0.08
        portra.highlights = -0.25
        portra.shadows = 0.20
        portra.temperature = 0.14
        portra.tint = 0.05
        portra.vibrance = 0.12
        portra.saturation = -0.06
        portra.fade = 0.12
        portra.grain = 0.18
        portra.colorGrading.shadows = ColorWheelValue(hue: 0.55, saturation: 0.12, luminance: 0.04)
        portra.colorGrading.highlights = ColorWheelValue(hue: 0.10, saturation: 0.16, luminance: 0.0)
        list.append(ColorPreset(name: "Portra 400", category: "Film", isBuiltIn: true, recipe: portra))

        // 2. Kodak Gold 200
        var gold = EditRecipe()
        gold.exposure = 0.10
        gold.contrast = 0.12
        gold.highlights = -0.15
        gold.shadows = 0.10
        gold.temperature = 0.28
        gold.tint = 0.04
        gold.vibrance = 0.18
        gold.grain = 0.22
        gold.fade = 0.08
        gold.colorGrading.midtones = ColorWheelValue(hue: 0.11, saturation: 0.18, luminance: 0.0)
        list.append(ColorPreset(name: "Kodak Gold", category: "Film", isBuiltIn: true, recipe: gold))

        // 3. Fuji Classic Chrome
        var fuji = EditRecipe()
        fuji.contrast = 0.18
        fuji.highlights = -0.20
        fuji.shadows = -0.12
        fuji.temperature = -0.05
        fuji.saturation = -0.18
        fuji.vibrance = 0.08
        fuji.clarity = 0.15
        fuji.hsl[HSLColorBand.blue.rawValue] = HSLAdjustment(hue: -0.15, saturation: -0.25, luminance: -0.10)
        fuji.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: 0.10, saturation: -0.30, luminance: -0.12)
        fuji.hsl[HSLColorBand.red.rawValue] = HSLAdjustment(hue: 0.05, saturation: 0.12, luminance: -0.05)
        list.append(ColorPreset(name: "Classic Chrome", category: "Fuji", isBuiltIn: true, recipe: fuji))

        // 4. CineStill 800T (Night / Tungsten)
        var cinestill = EditRecipe()
        cinestill.contrast = 0.22
        cinestill.highlights = 0.10
        cinestill.shadows = 0.15
        cinestill.temperature = -0.24
        cinestill.tint = 0.08
        cinestill.vibrance = 0.16
        cinestill.grain = 0.28
        cinestill.vignette = -0.25
        cinestill.colorGrading.shadows = ColorWheelValue(hue: 0.52, saturation: 0.30, luminance: -0.05)
        cinestill.colorGrading.highlights = ColorWheelValue(hue: 0.06, saturation: 0.24, luminance: 0.05)
        list.append(ColorPreset(name: "CineStill 800T", category: "Night", isBuiltIn: true, recipe: cinestill))

        // 5. Moody DarkRoom
        var moody = EditRecipe()
        moody.exposure = -0.25
        moody.contrast = 0.28
        moody.highlights = -0.35
        moody.shadows = -0.15
        moody.blacks = -0.18
        moody.saturation = -0.22
        moody.clarity = 0.25
        moody.vignette = -0.35
        moody.fade = 0.10
        moody.hsl[HSLColorBand.green.rawValue] = HSLAdjustment(hue: -0.20, saturation: -0.45, luminance: -0.20)
        list.append(ColorPreset(name: "Moody Dark", category: "DarkRoom", isBuiltIn: true, recipe: moody))

        // 6. Teal & Orange Cinema
        var tealOrange = EditRecipe()
        tealOrange.contrast = 0.20
        tealOrange.highlights = -0.15
        tealOrange.shadows = 0.10
        tealOrange.vibrance = 0.15
        tealOrange.clarity = 0.12
        tealOrange.colorGrading.shadows = ColorWheelValue(hue: 0.53, saturation: 0.34, luminance: -0.04)
        tealOrange.colorGrading.highlights = ColorWheelValue(hue: 0.08, saturation: 0.28, luminance: 0.02)
        list.append(ColorPreset(name: "Teal & Orange", category: "Cinema", isBuiltIn: true, recipe: tealOrange))

        // 7. Ilford HP5 B&W
        var bw = EditRecipe()
        bw.contrast = 0.34
        bw.highlights = 0.10
        bw.shadows = -0.12
        bw.blacks = -0.15
        bw.saturation = -1.0
        bw.clarity = 0.30
        bw.grain = 0.32
        bw.fade = 0.08
        list.append(ColorPreset(name: "Tri-X B&W", category: "B&W", isBuiltIn: true, recipe: bw))

        // 8. Clean Editorial
        var clean = EditRecipe()
        clean.exposure = 0.12
        clean.contrast = 0.08
        clean.highlights = -0.18
        clean.shadows = 0.22
        clean.whites = 0.08
        clean.vibrance = 0.10
        clean.sharpening = 0.25
        list.append(ColorPreset(name: "Clean Editorial", category: "Portrait", isBuiltIn: true, recipe: clean))

        return list
    }()
}
