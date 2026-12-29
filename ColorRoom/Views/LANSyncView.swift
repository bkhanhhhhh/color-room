import SwiftUI
import CoreImage.CIFilterBuiltins

public struct LANSyncView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var syncServer: LANSyncServer

    public var body: some View {
        NavigationStack {
            List {
                Section("Trạng thái Đồng bộ Wi-Fi LAN") {
                    HStack {
                        Circle()
                            .fill(syncServer.isRunning ? Color.green : Color.gray)
                            .frame(width: 10, height: 10)
                        Text(syncServer.statusMessage)
                            .font(.subheadline)
                    }

                    Button {
                        if syncServer.isRunning {
                            syncServer.stop()
                        } else {
                            syncServer.start(store: store)
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(syncServer.isRunning ? "Dừng đồng bộ LAN" : "Bật Đồng bộ LAN với Windows PC")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .tint(syncServer.isRunning ? .red : Color.accentColor)
                }

                if syncServer.isRunning {
                    Section("Kết nối từ trình duyệt Windows") {
                        LabeledContent("Địa chỉ mở trên PC", value: syncServer.serverURL)
                            .textSelection(.enabled)
                        HStack {
                            Text("Mã ghép đôi PIN")
                            Spacer()
                            Text(syncServer.pairingPIN)
                                .font(.title3.bold().monospaced())
                                .foregroundColor(Color.accentColor)
                        }

                        if let qr = makeQRCode(from: syncServer.serverURL) {
                            HStack {
                                Spacer()
                                Image(uiImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 150, height: 150)
                                    .padding(8)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }

                        Text("Mở Chrome/Edge trên máy tính Windows (cùng mạng Wi-Fi), nhập địa chỉ trên và gõ mã PIN để kéo thả ảnh RAW, tải ảnh về PC, hoặc gửi tệp 3D LUT (.cube).")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section("Nhật ký truyền tệp") {
                    if syncServer.transferLogs.isEmpty {
                        Text("Chưa có hoạt động truyền tệp nào.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(syncServer.transferLogs, id: \.self) { log in
                            Text(log)
                                .font(.caption.monospaced())
                        }
                    }
                }
            }
            .navigationTitle("Đồng bộ PC")
        }
    }

    private func makeQRCode(from string: String) -> UIImage? {
        let ctx = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        if let output = filter.outputImage,
           let cg = ctx.createCGImage(output, from: output.extent) {
            return UIImage(cgImage: cg)
        }
        return nil
    }
}
