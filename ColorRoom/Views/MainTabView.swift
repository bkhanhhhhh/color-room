import SwiftUI

public struct MainTabView: View {
    public var body: some View {
        TabView {
            LibraryView()
                .tabItem {
                    Label("Thư viện", systemImage: "photo.stack")
                }

            CameraView()
                .tabItem {
                    Label("Máy ảnh", systemImage: "camera.aperture")
                }

            LANSyncView()
                .tabItem {
                    Label("Đồng bộ PC", systemImage: "laptopcomputer.and.iphone")
                }
        }
        .tint(LiquidTheme.crimson)
    }
}
