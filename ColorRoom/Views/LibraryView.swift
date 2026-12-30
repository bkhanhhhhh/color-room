import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

public struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var selectedPhoto: PhotoItem? = nil
    @State private var floatPhase = false

    private let columns = [
        GridItem(.adaptive(minimum: 112), spacing: 8)
    ]

    public var body: some View {
        NavigationStack {
            ZStack {
                DarkroomAmbientMotionView(intensity: store.photos.isEmpty ? 1.15 : 0.65)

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
                            .frame(width: 34, height: 34)
                            .liquidGlassCapsule()
                    }

                    Button {
                        showFileImporter = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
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
                .stroke(Color.white.opacity(0.16), lineWidth: 0.7)
        )
        .shadow(color: Color.black.opacity(0.42), radius: 8, x: 0, y: 4)
    }

    private var emptyState: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(LiquidTheme.crimson.opacity(0.32))
                    .frame(width: 136, height: 136)
                    .blur(radius: 26)
                    .scaleEffect(floatPhase ? 1.08 : 0.94)

                Image("BrandLogo")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [.white.opacity(0.42), .white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: Color.black.opacity(0.65), radius: 18, x: 0, y: 8)
                    .offset(y: floatPhase ? -4 : 4)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) {
                    floatPhase = true
                }
            }

            VStack(spacing: 6) {
                Text("ColorRoom")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundColor(.white)

                Text("Phòng tối phim 35mm & RAW.")
                    .font(.system(size: 14, weight: .regular))
                    .tracking(0.3)
                    .foregroundColor(.white.opacity(0.62))
            }

            HStack(spacing: 12) {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: 20,
                    matching: .images
                ) {
                    Label("Chọn từ Photos", systemImage: "photo.on.rectangle")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .liquidGlassCapsule(highlighted: true)
                }
                .buttonStyle(LiquidPressButtonStyle())

                Button {
                    showFileImporter = true
                } label: {
                    Label("Mở ảnh RAW", systemImage: "folder")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .liquidGlassCapsule()
                }
                .buttonStyle(LiquidPressButtonStyle())
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 28)
    }
}
