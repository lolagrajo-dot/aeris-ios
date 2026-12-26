import Foundation

struct Track: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let coverURL: String?
    let durationSeconds: Double

    var watchURL: URL? {
        URL(string: "https://music.youtube.com/watch?v=\(id)")
    }

    var highResCoverURL: URL? {
        guard let raw = coverURL else { return nil }
        let upgraded = raw
            .replacingOccurrences(of: "=w60-h60", with: "=w544-h544")
            .replacingOccurrences(of: "=w120-h120", with: "=w544-h544")
            .replacingOccurrences(of: "=s60", with: "=s544")
            .replacingOccurrences(of: "=s120", with: "=s544")
        return URL(string: upgraded)
    }
}

struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    let time: Double
    let text: String
}

enum RepeatMode: String, CaseIterable {
    case off
    case all
    case one
}
