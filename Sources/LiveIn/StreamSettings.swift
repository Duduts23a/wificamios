import Foundation

enum Codec: String, Codable, CaseIterable, Identifiable {
    case h264
    case hevc

    var id: String { rawValue }

    var label: String {
        switch self {
        case .h264: return "H.264 (paling kompatibel)"
        case .hevc: return "HEVC / H.265 (lebih hemat)"
        }
    }

    var shortName: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        }
    }
}

enum Resolution: Int, Codable, CaseIterable, Identifiable {
    case hd720 = 720
    case hd1080 = 1080
    case uhd4k = 2160

    var id: Int { rawValue }

    /// Ukuran dalam orientasi landscape (sensor kamera).
    var width: Int {
        switch self {
        case .hd720: return 1280
        case .hd1080: return 1920
        case .uhd4k: return 3840
        }
    }

    var height: Int { rawValue }

    var label: String {
        switch self {
        case .hd720: return "720p (1280x720)"
        case .hd1080: return "1080p (1920x1080)"
        case .uhd4k: return "4K (3840x2160)"
        }
    }
}

struct StreamSettings: Codable, Equatable {
    var deviceName: String = "Cam 1"
    var useFrontCamera: Bool = false
    var resolution: Resolution = .hd1080
    var fps: Int = 30
    var bitrateKbps: Int = 6000
    var codec: Codec = .h264
    var port: Int = 8554
    var portrait: Bool = false

    private static let key = "wificam.settings.v1"

    static func load() -> StreamSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(StreamSettings.self, from: data) else {
            return StreamSettings()
        }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: StreamSettings.key)
        }
    }
}
