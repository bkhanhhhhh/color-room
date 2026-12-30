import SwiftUI

@main
public struct ColorRoomApp: App {
    @StateObject private var libraryStore = LibraryStore()
    @StateObject private var lanSyncServer = LANSyncServer()
    @State private var showSplash = true

    public init() {}

    public var body: some Scene {
        WindowGroup {
            ZStack {
                MainTabView()
                    .environmentObject(libraryStore)
                    .environmentObject(lanSyncServer)

                if showSplash {
                    ColorRoomSplashOverlay(isPresented: $showSplash)
                        .transition(.opacity)
                        .zIndex(10)
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
