import SwiftUI

public struct MainTabView: View {
    public var body: some View {
        TabView {
            LibraryView()
                .tabItem {
                    Label("Thư viện", systemImage: "photo.stack")
                }

            LANSyncView()
                .tabItem {
                    Label("Đồng bộ PC", systemImage: "laptopcomputer.and.iphone")
                }
        }
        .tint(Color.accentColor)
    }
}
