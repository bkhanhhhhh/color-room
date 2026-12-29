import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

public struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var selectedPhoto: PhotoItem? = nil

    private let columns = [
        GridItem(.adaptive(minimum: 112), spacing: 6)
    ]

    public var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.05, green: 0.05, blue: 0.06).ignoresSafeArea()

                if store.photos.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(store.photos) { item in
                                photoCell(item)
                                    .onTapGesture {
                                        selectedPhoto = item
                                    }
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            store.deletePhoto(item)
                                        } label: {
                                            Label("Xóa ảnh", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                        .padding(8)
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
                        Label("Photos", systemImage: "photo.on.rectangle.angled")
                    }

                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Mở RAW", systemImage: "folder.badge.plus")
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
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 118, maxHeight: 118)
                    .clipped()
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 118)
                    .overlay(ProgressView().tint(.gray))
            }

            if item.isRAW {
                Text("RAW")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.75))
                    .foregroundColor(Color.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .padding(5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 52))
                .foregroundColor(Color.accentColor)
            Text("Phòng tối chỉnh màu RAW trên iPhone")
                .font(.headline)
                .foregroundColor(.white)
            Text("Chọn ảnh từ Thư viện Photos, mở tệp RAW/DNG từ Tệp (Files), hoặc gửi trực tiếp từ máy tính Windows qua tab Đồng bộ PC.")
                .font(.subheadline)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }
}
