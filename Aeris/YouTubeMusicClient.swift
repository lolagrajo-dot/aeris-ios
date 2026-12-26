import Foundation
import CryptoKit

final class YouTubeMusicClient {
    static let shared = YouTubeMusicClient()

    private let baseURL = "https://music.youtube.com/youtubei/v1"
    private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36"

    private let cookieKey = "aeris_ytm_cookie"

    var cookieHeader: String {
        get { UserDefaults.standard.string(forKey: cookieKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: cookieKey) }
    }

    var isSignedIn: Bool {
        extractCookieValue(named: "SAPISID") != nil || extractCookieValue(named: "__Secure-3PAPISID") != nil
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: cookieKey)
    }

    private func extractCookieValue(named name: String) -> String? {
        let parts = cookieHeader.split(separator: ";")
        for part in parts {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("\(name)=") {
                let value = String(trimmed.dropFirst(name.count + 1))
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    private func sapisidAuthHeader() -> String? {
        guard let sapisid = extractCookieValue(named: "SAPISID") ?? extractCookieValue(named: "__Secure-3PAPISID") else {
            return nil
        }
        let ts = Int(Date().timeIntervalSince1970)
        let origin = "https://music.youtube.com"
        let input = "\(ts) \(sapisid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(ts)_\(hex)"
    }

    private func buildRequest(endpoint: String, body: [String: Any], useIOSClient: Bool = false) -> URLRequest? {
        guard let url = URL(string: "\(baseURL)/\(endpoint)?prettyPrint=false") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")

        var context: [String: Any]
        if useIOSClient {
            req.setValue("com.google.ios.youtube/19.29.1 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X;)", forHTTPHeaderField: "User-Agent")
            context = [
                "client": [
                    "clientName": "IOS",
                    "clientVersion": "19.29.1",
                    "deviceMake": "Apple",
                    "deviceModel": "iPhone16,2",
                    "osName": "iPhone",
                    "osVersion": "17.5.1.21F90",
                    "hl": "es",
                    "gl": "US"
                ]
            ]
        } else {
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
            req.setValue("1.20240901.01.00", forHTTPHeaderField: "X-YouTube-Client-Version")
            context = [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": "1.20240901.01.00",
                    "hl": "es",
                    "gl": "US"
                ]
            ]
            if !cookieHeader.isEmpty {
                req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }
            if let auth = sapisidAuthHeader() {
                req.setValue(auth, forHTTPHeaderField: "Authorization")
            }
        }

        var payload = body
        payload["context"] = context
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        return req
    }

    func search(query: String) async -> [Track] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty,
              let req = buildRequest(endpoint: "search", body: [
                  "query": q,
                  "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"
              ]) else { return [] }
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            return parseTracksFromJSON(data)
        } catch {
            return []
        }
    }

    func fetchHome() async -> [Track] {
        guard let req = buildRequest(endpoint: "browse", body: ["browseId": "FEmusic_home"]) else {
            return []
        }
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let tracks = parseTracksFromJSON(data)
            return tracks.isEmpty ? await search(query: "top hits 2026") : tracks
        } catch {
            return []
        }
    }

    func fetchLibrary() async -> [Track] {
        guard isSignedIn,
              let req = buildRequest(endpoint: "browse", body: ["browseId": "FEmusic_liked_videos"]) else {
            return []
        }
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let liked = parseTracksFromJSON(data)
            if !liked.isEmpty { return liked }
        } catch {}

        guard let req2 = buildRequest(endpoint: "browse", body: ["browseId": "VLSE"]) else { return [] }
        do {
            let (data, _) = try await URLSession.shared.data(for: req2)
            return parseTracksFromJSON(data)
        } catch {
            return []
        }
    }

    func resolveStreamURL(videoId: String) async -> URL? {
        guard let req = buildRequest(
            endpoint: "player",
            body: ["videoId": videoId, "contentCheckOk": true, "racyCheckOk": true],
            useIOSClient: true
        ) else { return nil }

        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let streaming = json["streamingData"] as? [String: Any] else { return nil }

            if let hls = streaming["hlsManifestUrl"] as? String, let url = URL(string: hls) {
                return url
            }

            let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] ?? []
            let audioOnly = adaptive.filter {
                (($0["mimeType"] as? String) ?? "").hasPrefix("audio/") && ($0["url"] as? String) != nil
            }
            let bestAudio = audioOnly.max {
                ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0)
            }
            if let urlStr = bestAudio?["url"] as? String, let url = URL(string: urlStr) {
                return url
            }

            let formats = streaming["formats"] as? [[String: Any]] ?? []
            for f in formats {
                if let urlStr = f["url"] as? String, let url = URL(string: urlStr) {
                    return url
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    func fetchLyrics(for track: Track) async -> [LyricLine] {
        var components = URLComponents(string: "https://lrclib.net/api/get")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist),
        ]
        if let url = components?.url {
            if let lines = await loadLrc(from: url), !lines.isEmpty {
                return lines
            }
        }

        var searchComp = URLComponents(string: "https://lrclib.net/api/search")
        searchComp?.queryItems = [
            URLQueryItem(name: "q", value: "\(track.title) \(track.artist)")
        ]
        if let searchURL = searchComp?.url {
            do {
                let (data, _) = try await URLSession.shared.data(from: searchURL)
                if let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                   let first = arr.first {
                    if let synced = first["syncedLyrics"] as? String, !synced.isEmpty {
                        return parseLRC(synced)
                    }
                    if let plain = first["plainLyrics"] as? String, !plain.isEmpty {
                        return plain.split(separator: "\n").map { LyricLine(time: 0, text: String($0)) }
                    }
                }
            } catch {}
        }
        return []
    }

    private func loadLrc(from url: URL) async -> [LyricLine]? {
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            if let synced = obj["syncedLyrics"] as? String, !synced.isEmpty {
                return parseLRC(synced)
            }
            if let plain = obj["plainLyrics"] as? String, !plain.isEmpty {
                return plain.split(separator: "\n").map { LyricLine(time: 0, text: String($0)) }
            }
        } catch {}
        return nil
    }

    private func parseLRC(_ lrc: String) -> [LyricLine] {
        var result: [LyricLine] = []
        let regex = try? NSRegularExpression(pattern: "\\[(\\d+):(\\d+(?:\\.\\d+)?)\\]\\s*(.*)")
        for raw in lrc.components(separatedBy: .newlines) {
            let ns = raw as NSString
            guard let m = regex?.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges >= 4 else { continue }
            let mins = Double(ns.substring(with: m.range(at: 1))) ?? 0
            let secs = Double(ns.substring(with: m.range(at: 2))) ?? 0
            let text = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                result.append(LyricLine(time: mins * 60 + secs, text: text))
            }
        }
        return result
    }

    // Recursive extractor for musicResponsiveListItemRenderer & musicTwoRowItemRenderer
    private func parseTracksFromJSON(_ data: Data) -> [Track] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var seen = Set<String>()
        var tracks: [Track] = []
        collectTracks(from: root, seen: &seen, out: &tracks)
        return tracks
    }

    private func collectTracks(from node: Any, seen: inout Set<String>, out: inout [Track]) {
        if let dict = node as? [String: Any] {
            if let item = dict["musicResponsiveListItemRenderer"] as? [String: Any],
               let t = parseListItem(item), !seen.contains(t.id) {
                seen.insert(t.id)
                out.append(t)
                return
            }
            if let item = dict["musicTwoRowItemRenderer"] as? [String: Any],
               let t = parseTwoRowItem(item), !seen.contains(t.id) {
                seen.insert(t.id)
                out.append(t)
                return
            }
            for (_, v) in dict {
                collectTracks(from: v, seen: &seen, out: &tracks)
            }
        } else if let arr = node as? [Any] {
            for elem in arr {
                collectTracks(from: elem, seen: &seen, out: &tracks)
            }
        }
    }

    private func parseListItem(_ item: [String: Any]) -> Track? {
        guard let playlistItem = item["playlistItemData"] as? [String: Any],
              let videoId = playlistItem["videoId"] as? String, !videoId.isEmpty else {
            return nil
        }
        let flex = item["flexColumns"] as? [[String: Any]] ?? []
        let title = firstRunText(in: flex.first) ?? "Sin título"
        let subtitleRuns = runs(in: flex.count > 1 ? flex[1] : nil)
        let artist = subtitleRuns.first?.text ?? "Artista"
        let album = subtitleRuns.dropFirst().first(where: { $0.text != " • " && !$0.text.contains(":") })?.text ?? ""
        let durText = subtitleRuns.last?.text ?? ""
        let duration = parseDuration(durText)
        let cover = lastThumbnailURL(in: item["thumbnail"])
        return Track(id: videoId, title: title, artist: artist, album: album, coverURL: cover, durationSeconds: duration)
    }

    private func parseTwoRowItem(_ item: [String: Any]) -> Track? {
        guard let nav = item["navigationEndpoint"] as? [String: Any],
              let watch = nav["watchEndpoint"] as? [String: Any],
              let videoId = watch["videoId"] as? String, !videoId.isEmpty else {
            return nil
        }
        let title = textOf(item["title"]) ?? "Sin título"
        let artist = textOf(item["subtitle"]) ?? "Artista"
        let cover = lastThumbnailURL(in: item["thumbnailRenderer"])
        return Track(id: videoId, title: title, artist: artist, album: "", coverURL: cover, durationSeconds: 0)
    }

    private struct Run { let text: String }

    private func runs(in column: [String: Any]?) -> [Run] {
        guard let col = column,
              let renderer = col["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = renderer["text"] as? [String: Any],
              let list = text["runs"] as? [[String: Any]] else { return [] }
        return list.compactMap { ($0["text"] as? String).map(Run.init) }
    }

    private func firstRunText(in column: [String: Any]?) -> String? {
        runs(in: column).first?.text
    }

    private func textOf(_ obj: Any?) -> String? {
        guard let dict = obj as? [String: Any],
              let runs = dict["runs"] as? [[String: Any]] else { return nil }
        let joined = runs.compactMap { $0["text"] as? String }.joined()
        return joined.isEmpty ? nil : joined
    }

    private func lastThumbnailURL(in obj: Any?) -> String? {
        guard let dict = obj as? [String: Any] else { return nil }
        if let tr = dict["musicThumbnailRenderer"] as? [String: Any],
           let thumb = tr["thumbnail"] as? [String: Any],
           let list = thumb["thumbnails"] as? [[String: Any]],
           let url = list.last?["url"] as? String {
            return url
        }
        return nil
    }

    private func parseDuration(_ text: String) -> Double {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return 0
    }
}
