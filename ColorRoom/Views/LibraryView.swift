import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

public struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var selectedPhoto: PhotoItem? = nil

    private let columns = [
        GridItem(.adaptive(minimum: 112), spacing: 8)
    ]

    public var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.06, green: 0.04, blue: 0.05), LiquidTheme.oledBlack],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                if store.photos.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(store.photos) { item in
                                photoCell(item)
                                    .onTapGesture {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        selectedPhoto = item
                                    }
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            withAnimation(LiquidTheme.springSnappy) {
                                                store.deletePhoto(item)
                                            }
                                        } label: {
                                            Label("Xóa ảnh", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .navigationTitle("ColorRoom")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    PhotosPicker(
                        selection: $pickerItems,
                        maxSelectionCount: 20,
                        matching: .images
                    ) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .liquidGlassCapsule()
                    }

                    Button {
                        showFileImporter = true
                    } label: {
                        Label("RAW", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .liquidGlassCapsule(highlighted: true)
                    }
                }
            }
            .onChange(of: pickerItems) { newItems in
                Task {
                    for item in newItems {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                            let name = "IMG_\(Int(Date().timeIntervalSince1970)).\(ext)"
                            store.importPhotoData(data, originalName: name)
                        }
                    }
                    pickerItems = []
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [
                    .image,
                    .rawImage,
                    UTType(filenameExtension: "dng") ?? .rawImage,
                    UTType(filenameExtension: "cr3") ?? .rawImage,
                    UTType(filenameExtension: "arw") ?? .rawImage,
                    UTType(filenameExtension: "nef") ?? .rawImage
                ],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    for url in urls {
                        store.importPhotoURL(url)
                    }
                }
            }
            .fullScreenCover(item: $selectedPhoto) { photo in
                EditorView(photo: photo)
                    .environmentObject(store)
            }
        }
    }

    private func photoCell(_ item: PhotoItem) -> some View {
        ZStack(alignment: .topLeading) {
            if let thumb = store.thumbnails[item.id] {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 122, maxHeight: 122)
                    .clipped()
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 122)
                    .overlay(ProgressView().tint(.gray))
            }

            HStack(spacing: 4) {
                if item.isRAW {
                    Text("RAW")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial)
                        .foregroundColor(LiquidTheme.crimsonSoft)
                        .clipShape(Capsule())
                }
                if let film = item.recipe.filmSimulationName {
                    Text(film)
                        .font(.system(size: 8.5, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial)
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
            }
            .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.7)
        )
        .shadow(color: Color.black.opacity(0.4), radius: 8, x: 0, y: 4)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(LiquidTheme.crimson.opacity(0.18))
                    .frame(width: 96, height: 96)
                    .blur(radius: 16)
                Image(systemName: "camera.aperture")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, LiquidTheme.crimsonSoft],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 82, height: 82)
                    .liquidGlassCard(cornerRadius: 24, fillOpacity: 0.12)
            }
            Text("ColorRoom Film Studio")
                .font(.title3.bold())
                .foregroundColor(.white)
            Text("Giả lập màu phim Fujifilm · Sony · Canon · Ricoh · Sigma, giải mã ảnh RAW 16-bit và AI trên iPhone 12 Pro Max.")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
        }
    }
}
