import Foundation
import Network
import UIKit

@MainActor
public final class LANSyncServer: ObservableObject {
    @Published public var isRunning = false
    @Published public var pairingPIN: String = ""
    @Published public var serverURL: String = ""
    @Published public var statusMessage: String = "Chưa bật đồng bộ LAN"
    @Published public var transferLogs: [String] = []

    private var listener: NWListener?
    private let port: UInt16 = 8787
    private weak var store: LibraryStore?
    private let queue = DispatchQueue(label: "com.colorroom.lansync", qos: .userInitiated)

    public init() {
        regeneratePIN()
    }

    public func regeneratePIN() {
        pairingPIN = String(format: "%06d", Int.random(in: 100000...999999))
    }

    public func start(store: LibraryStore) {
        guard !isRunning else { return }
        self.store = store
        regeneratePIN()

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let nwPort = NWEndpoint.Port(rawValue: port)!
            let listener = try NWListener(using: params, on: nwPort)
            listener.service = NWListener.Service(name: "ColorRoom-\(UIDevice.current.name)", type: "_colorroom._tcp")

            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        let ip = Self.getWiFiIPAddress() ?? "localhost"
                        self.serverURL = "http://\(ip):\(self.port)"
                        self.statusMessage = "Đang chờ máy tính kết nối tại \(self.serverURL)"
                        self.appendLog("Server bật tại \(self.serverURL) (PIN: \(self.pairingPIN))")
                    case .failed(let err):
                        self.isRunning = false
                        self.statusMessage = "Lỗi khởi động: \(err.localizedDescription)"
                    case .cancelled:
                        self.isRunning = false
                        self.statusMessage = "Đã dừng đồng bộ LAN"
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }

            listener.start(queue: queue)
            self.listener = listener
        } catch {
            statusMessage = "Không thể mở cổng \(port): \(error.localizedDescription)"
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        statusMessage = "Đã dừng đồng bộ LAN"
    }

    private func appendLog(_ text: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        transferLogs.insert("[\(df.string(from: Date()))] \(text)", at: 0)
        if transferLogs.count > 40 { transferLogs.removeLast() }
    }

    // MARK: - HTTP Connection Handler
    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private nonisolated func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var acc = buffer
            if let data { acc.append(data) }

            let headerSep = Data("\r\n\r\n".utf8)
            if let range = acc.range(of: headerSep) {
                let headerData = acc[..<range.lowerBound]
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = Self.parseContentLength(from: headerStr)
                let bodyStart = range.upperBound
                let currentBodyCount = acc.count - bodyStart

                if currentBodyCount >= contentLength || isComplete {
                    let body = acc[bodyStart..<min(acc.count, bodyStart + contentLength)]
                    Task { @MainActor in
                        let response = await self.routeRequest(header: headerStr, body: Data(body))
                        connection.send(content: response, completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    }
                    return
                }
            }

            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.receiveHTTPRequest(on: connection, buffer: acc)
        }
    }

    private nonisolated static func parseContentLength(from header: String) -> Int {
        for line in header.components(separatedBy: "\r\n") {
            if line.lowercased().hasPrefix("content-length:") {
                let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(val) ?? 0
            }
        }
        return 0
    }

    // MARK: - HTTP Router
    private func routeRequest(header: String, body: Data) async -> Data {
        let lines = header.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else {
            return httpResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            return httpResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
        }
        let method = String(parts[0])
        let fullPath = String(parts[1])
        let comps = URLComponents(string: "http://localhost\(fullPath)")
        let path = comps?.path ?? "/"
        let queryItems = comps?.queryItems ?? []

        func query(_ name: String) -> String? {
            queryItems.first(where: { $0.name == name })?.value
        }

        // Dashboard HTML (no PIN required to load page; API calls require PIN)
        if method == "GET" && (path == "/" || path == "/index.html") {
            return httpResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(Self.dashboardHTML.utf8))
        }

        // Check PIN for all /api/* routes
        let headerPin = lines.first(where: { $0.lowercased().hasPrefix("x-pin:") })?
            .dropFirst(6).trimmingCharacters(in: .whitespaces)
        let providedPin = query("pin") ?? headerPin ?? ""
        if providedPin != pairingPIN {
            return httpResponse(
                status: "401 Unauthorized",
                contentType: "application/json",
                body: Data(#"{"error":"Sai mã ghép đôi PIN"}"#.utf8)
            )
        }

        guard let store else {
            return httpResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data("Store unavailable".utf8))
        }

        // GET /api/photos
        if method == "GET" && path == "/api/photos" {
            let items = store.photos.map { p -> [String: Any] in
                [
                    "id": p.id.uuidString,
                    "name": p.originalName,
                    "isRAW": p.isRAW,
                    "summary": p.metadata.summaryLine,
                    "camera": p.metadata.cameraDisplay
                ]
            }
            let json = (try? JSONSerialization.data(withJSONObject: ["photos": items, "luts": store.availableLUTs])) ?? Data("{}".utf8)
            return httpResponse(status: "200 OK", contentType: "application/json", body: json)
        }

        // POST /api/upload?name=photo.dng
        if method == "POST" && path == "/api/upload" {
            let fileName = query("name") ?? "upload_\(Int(Date().timeIntervalSince1970)).jpg"
            if let imported = store.importPhotoData(body, originalName: fileName) {
                appendLog("Đã nhận ảnh từ PC: \(fileName) (\(body.count / 1024) KB)")
                let resp = #"{"ok":true,"id":"\#(imported.id.uuidString)"}"#
                return httpResponse(status: "200 OK", contentType: "application/json", body: Data(resp.utf8))
            }
            return httpResponse(status: "400 Bad Request", contentType: "application/json", body: Data(#"{"error":"Import failed"}"#.utf8))
        }

        // POST /api/upload-lut?name=film.cube
        if method == "POST" && path == "/api/upload-lut" {
            let fileName = query("name") ?? "custom.cube"
            if store.importLUTData(body, fileName: fileName) {
                appendLog("Đã nhận 3D LUT từ PC: \(fileName)")
                return httpResponse(status: "200 OK", contentType: "application/json", body: Data(#"{"ok":true}"#.utf8))
            }
            return httpResponse(status: "400 Bad Request", contentType: "application/json", body: Data(#"{"error":"Invalid .cube LUT"}"#.utf8))
        }

        // GET /api/photo/<uuid>
        if method == "GET" && path.hasPrefix("/api/photo/") {
            let idStr = String(path.dropFirst("/api/photo/".count))
            if let uuid = UUID(uuidString: idStr),
               let item = store.photos.first(where: { $0.id == uuid }),
               let fileData = try? Data(contentsOf: store.photoURL(for: item)) {
                appendLog("PC đã tải về: \(item.originalName)")
                return httpResponse(
                    status: "200 OK",
                    contentType: "application/octet-stream",
                    extraHeaders: ["Content-Disposition": "attachment; filename=\"\(item.originalName)\""],
                    body: fileData
                )
            }
            return httpResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Not found".utf8))
        }

        // GET /api/presets
        if method == "GET" && path == "/api/presets" {
            let json = (try? JSONEncoder().encode(store.customPresets)) ?? Data("[]".utf8)
            return httpResponse(status: "200 OK", contentType: "application/json", body: json)
        }

        // POST /api/presets
        if method == "POST" && path == "/api/presets" {
            if let incoming = try? JSONDecoder().decode([ColorPreset].self, from: body) {
                for p in incoming where !store.customPresets.contains(where: { $0.id == p.id }) {
                    store.customPresets.append(p)
                }
                store.savePresets()
                appendLog("Đã đồng bộ \(incoming.count) Preset từ PC")
                return httpResponse(status: "200 OK", contentType: "application/json", body: Data(#"{"ok":true}"#.utf8))
            }
            return httpResponse(status: "400 Bad Request", contentType: "application/json", body: Data(#"{"error":"Invalid preset JSON"}"#.utf8))
        }

        return httpResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
    }

    private func httpResponse(
        status: String,
        contentType: String,
        extraHeaders: [String: String] = [:],
        body: Data
    ) -> Data {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n"
        for (k, v) in extraHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "\r\n"
        var data = Data(header.utf8)
        data.append(body)
        return data
    }

    // MARK: - Get Local Wi-Fi IP (en0)
    public static func getWiFiIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    address = String(cString: hostname)
                    break
                }
            }
        }
        return address
    }

    // MARK: - Embedded Dark-Mode PC Companion Web UI
    private static let dashboardHTML = """
    <!DOCTYPE html>
    <html lang="vi">
    <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width,initial-scale=1" />
    <title>ColorRoom LAN Sync</title>
    <style>
      :root { --bg:#0d0d0f; --card:#17171b; --accent:#f19e3e; --text:#f3f4f6; --muted:#9ca3af; }
      body { font-family:-apple-system,Segoe UI,sans-serif; background:var(--bg); color:var(--text); margin:0; padding:24px; }
      .wrap { max-width:860px; margin:0 auto; }
      h1 { color:var(--accent); margin:0 0 6px; font-size:24px; }
      p.sub { color:var(--muted); margin:0 0 20px; }
      .card { background:var(--card); border:1px solid #26262c; border-radius:14px; padding:18px; margin-bottom:16px; }
      input[type=text], input[type=file] { background:#101014; color:#fff; border:1px solid #2e2e36; border-radius:8px; padding:10px 12px; }
      button { background:var(--accent); color:#111; border:none; border-radius:8px; padding:10px 16px; font-weight:600; cursor:pointer; }
      button:hover { opacity:.9; }
      .row { display:flex; gap:10px; flex-wrap:wrap; align-items:center; }
      .item { display:flex; justify-content:space-between; align-items:center; padding:10px 0; border-bottom:1px solid #24242a; }
      .badge { background:#2a2215; color:var(--accent); padding:2px 8px; border-radius:6px; font-size:12px; margin-left:8px; }
      #status { color:#86efac; font-size:13px; margin-top:8px; }
    </style>
    </head>
    <body>
    <div class="wrap">
      <h1>ColorRoom — Đồng bộ LAN iPhone ↔ Windows</h1>
      <p class="sub">Chuyển ảnh RAW/DNG/JPG, 3D LUT (.cube) và Preset trực tiếp qua Wi-Fi, không qua đám mây.</p>
      <div class="card">
        <div class="row">
          <input id="pin" type="text" placeholder="Nhập mã PIN 6 số trên iPhone" maxlength="6" />
          <button onclick="loadPhotos()">Kết nối & Tải thư viện</button>
        </div>
        <div id="status"></div>
      </div>
      <div class="card">
        <h3>Gửi ảnh RAW / JPEG sang iPhone</h3>
        <div class="row">
          <input id="photoFile" type="file" multiple accept="image/*,.dng,.cr2,.cr3,.arw,.nef,.raf,.orf,.rw2" />
          <button onclick="uploadPhotos()">Gửi ảnh</button>
        </div>
      </div>
      <div class="card">
        <h3>Gửi 3D LUT (.cube) sang iPhone</h3>
        <div class="row">
          <input id="lutFile" type="file" accept=".cube" />
          <button onclick="uploadLUT()">Gửi LUT</button>
        </div>
      </div>
      <div class="card">
        <h3>Thư viện trên iPhone</h3>
        <div id="list">Nhập mã PIN để xem danh sách ảnh...</div>
      </div>
    </div>
    <script>
      const $ = id => document.getElementById(id);
      async function loadPhotos() {
        const pin = $('pin').value.trim();
        const r = await fetch('/api/photos?pin=' + encodeURIComponent(pin));
        if (!r.ok) { $('status').textContent = 'Sai mã PIN hoặc không kết nối được.'; return; }
        const data = await r.json();
        $('status').textContent = 'Đã kết nối! ' + data.photos.length + ' ảnh, ' + data.luts.length + ' LUT.';
        $('list').innerHTML = data.photos.map(p => `
          <div class="item">
            <div><strong>${p.name}</strong>${p.isRAW ? '<span class="badge">RAW</span>' : ''}<br/><small style="color:#9ca3af">${p.camera} • ${p.summary}</small></div>
            <a href="/api/photo/${p.id}?pin=${encodeURIComponent(pin)}"><button>Tải về PC</button></a>
          </div>
        `).join('') || 'Chưa có ảnh nào.';
      }
      async function uploadPhotos() {
        const pin = $('pin').value.trim();
        const files = $('photoFile').files;
        for (const f of files) {
          $('status').textContent = 'Đang gửi ' + f.name + '...';
          await fetch('/api/upload?name=' + encodeURIComponent(f.name) + '&pin=' + encodeURIComponent(pin), { method:'POST', body:f });
        }
        $('status').textContent = 'Đã gửi xong ' + files.length + ' ảnh!';
        loadPhotos();
      }
      async function uploadLUT() {
        const pin = $('pin').value.trim();
        const f = $('lutFile').files[0];
        if (!f) return;
        const r = await fetch('/api/upload-lut?name=' + encodeURIComponent(f.name) + '&pin=' + encodeURIComponent(pin), { method:'POST', body:f });
        $('status').textContent = r.ok ? 'Đã gửi LUT ' + f.name : 'Tệp .cube không hợp lệ';
        loadPhotos();
      }
    </script>
    </body>
    </html>
    """
}
