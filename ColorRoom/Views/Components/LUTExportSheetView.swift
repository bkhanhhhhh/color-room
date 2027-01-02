import SwiftUI
import UIKit

public struct LUTExportSheetView: View {
    public let recipe: EditRecipe
    public let defaultTitle: String
    public let lutsDir: URL

    @Environment(\.dismiss) private var dismiss
    @State private var lutName: String
    @State private var exportedURL: URL? = nil
    @State private var isGenerating: Bool = false
    @State private var errorMsg: String? = nil

    public init(recipe: EditRecipe, defaultTitle: String, lutsDir: URL) {
        self.recipe = recipe
        self.defaultTitle = defaultTitle
        self.lutsDir = lutsDir
        self._lutName = State(initialValue: defaultTitle)
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                LiquidTheme.oledBlack.ignoresSafeArea()

                VStack(spacing: 18) {
                    VStack(spacing: 8) {
                        Image(systemName: "cube.transparent.fill")
                            .font(.system(size: 40))
                            .foregroundColor(LiquidTheme.crimsonSoft)

                        Text("Xuất 3D LUT (.cube 33×33×33)")
                            .font(.headline)
                            .foregroundColor(.white)

                        Text("Tương thích trực tiếp Premiere Pro, DaVinci Resolve, CapCut PC, Final Cut Pro và Lightroom.")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                    .padding(.top, 12)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Tên file LUT")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white.opacity(0.75))
                        TextField("vd: Velvet_Crimson_35mm", text: $lutName)
                            .textFieldStyle(.roundedBorder)
                    }
                    .padding(14)
                    .liquidGlassCard(cornerRadius: 18, fillOpacity: 0.08)

                    if let url = exportedURL {
                        VStack(spacing: 12) {
                            Label("Đã tạo xong file .cube chuẩn 33×33×33!", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.green)

                            ShareLink(item: url) {
                                Label("Lưu vào Files / AirDrop / Chia sẻ", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .liquidGlassCapsule(highlighted: true)
                            }
                            .buttonStyle(LiquidPressButtonStyle())
                        }
                    } else {
                        Button {
                            generateLUT()
                        } label: {
                            HStack(spacing: 8) {
                                if isGenerating { ProgressView().tint(.white) }
                                Text(isGenerating ? "Đang tính 35,937 điểm màu GPU..." : "Tạo file 3D LUT (.cube)")
                                    .font(.system(size: 14.5, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .liquidGlassCapsule(highlighted: true)
                        }
                        .buttonStyle(LiquidPressButtonStyle())
                        .disabled(isGenerating)
                    }

                    if let err = errorMsg {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(LiquidTheme.crimsonSoft)
                    }

                    Spacer()
                }
                .padding(18)
            }
            .navigationTitle("Export 3D LUT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func generateLUT() {
        isGenerating = true
        errorMsg = nil
        let targetRecipe = recipe
        let title = lutName
        let dir = lutsDir

        Task.detached(priority: .userInitiated) {
            let url = CubeLUTExporter.exportCubeLUT(recipe: targetRecipe, title: title, lutsDirectory: dir, size: 33)
            await MainActor.run {
                isGenerating = false
                if let url {
                    exportedURL = url
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                } else {
                    errorMsg = "Không thể xuất file .cube LUT."
                }
            }
        }
    }
}
