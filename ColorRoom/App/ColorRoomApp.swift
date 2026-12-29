import SwiftUI

@main
public struct ColorRoomApp: App {
    @StateObject private var libraryStore = LibraryStore()
    @StateObject private var lanSyncServer = LANSyncServer()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(libraryStore)
                .environmentObject(lanSyncServer)
                .preferredColorScheme(.dark)
        }
    }
}
