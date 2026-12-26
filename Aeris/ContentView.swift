import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var player: PlayerStore
    @State private var query: String = ""
    @State private var selectedTab: Int = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                homeTab
                    .tabItem { Label("Inicio", systemImage: "house.fill") }
                    .tag(0)

                searchTab
                    .tabItem { Label("Buscar", systemImage: "magnifyingglass") }
                    .tag(1)

                libraryTab
                    .tabItem { Label("Biblioteca", systemImage: "music.note.list") }
                    .tag(2)
            }
            .tint(.white)

            if let track = player.currentTrack {
                MiniPlayerBar(track: track)
                    .padding(.bottom, 52)
            }
        }
        .background(Color(red: 0.04, green: 0.04, blue: 0.05).ignoresSafeArea())
        .sheet(isPresented: $player.showNowPlaying) {
            NowPlayingView()
                .environmentObject(player)
        }
        .sheet(isPresented: $player.showLogin) {
            LoginView { cookie in
                player.onSignedIn(cookie: cookie)
            }
        }
    }

    private var homeTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let err = player.errorMessage {
                        Text(err)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .padding(.horizontal)
                    }
                    if player.homeTracks.isEmpty {
                        ProgressView("Cargando música...")
                            .frame(maxWidth: .infinity, minHeight: 220)
                    } else {
                        LazyVStack(spacing: 4) {
                            ForEach(player.homeTracks) { track in
                                TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id) {
                                    player.play(track: track, in: player.homeTracks)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 84)
            }
            .background(Color(red: 0.04, green: 0.04, blue: 0.05))
            .navigationTitle("Aeris")
            .refreshable {
                await player.refreshHome()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(player.isSignedIn ? "Cuenta" : "Iniciar sesión") {
                        if player.isSignedIn {
                            selectedTab = 2
                        } else {
                            player.showLogin = true
                        }
                    }
                    .foregroundColor(.white)
                }
            }
        }
    }

    private var searchTab: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 4) {
                    if player.searchResults.isEmpty {
                        Text("Busca canciones, artistas o álbumes")
                            .foregroundColor(.secondary)
                            .padding(.top, 60)
                    } else {
                        ForEach(player.searchResults) { track in
                            TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id) {
                                player.play(track: track, in: player.searchResults)
                            }
                        }
                    }
                }
                .padding(.bottom, 84)
            }
            .background(Color(red: 0.04, green: 0.04, blue: 0.05))
            .navigationTitle("Buscar")
            .searchable(text: $query, prompt: "Canción o artista")
            .onSubmit(of: .search) {
                Task { await player.search(query) }
            }
        }
    }

    private var libraryTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !player.isSignedIn {
                        VStack(spacing: 12) {
                            Image(systemName: "person.crop.circle")
                                .font(.system(size: 48))
                                .foregroundColor(.secondary)
                            Text("Inicia sesión con tu cuenta de Google para sincronizar tu biblioteca de YouTube Music.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Iniciar sesión con Google") {
                                player.showLogin = true
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(32)
                    } else {
                        HStack {
                            Text("Me gusta (\(player.libraryTracks.count))")
                                .font(.headline)
                            Spacer()
                            Button("Cerrar sesión") {
                                player.signOut()
                            }
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        }
                        .padding(.horizontal)

                        LazyVStack(spacing: 4) {
                            ForEach(player.libraryTracks) { track in
                                TrackRow(track: track, isCurrent: player.currentTrack?.id == track.id) {
                                    player.play(track: track, in: player.libraryTracks)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 84)
            }
            .background(Color(red: 0.04, green: 0.04, blue: 0.05))
            .navigationTitle("Biblioteca")
            .refreshable {
                if player.isSignedIn {
                    await player.refreshLibrary()
                }
            }
        }
    }
}

private struct TrackRow: View {
    let track: Track
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AsyncImage(url: track.highResCoverURL) { phase in
                    if let img = phase.image {
                        img.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Color.white.opacity(0.08)
                            .overlay(Image(systemName: "music.note").foregroundColor(.secondary))
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.body)
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundColor(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct MiniPlayerBar: View {
    @EnvironmentObject private var player: PlayerStore
    let track: Track

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.highResCoverURL) { phase in
                if let img = phase.image {
                    img.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.1)
                }
            }
            .frame(width: 42, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
            }
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.body)
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 10)
        .onTapGesture {
            player.showNowPlaying = true
        }
    }
}

private struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Int = 0 // 0 = Portada, 1 = Letras

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.title3)
                        .foregroundColor(.white)
                        .padding(8)
                }
                Spacer()
                Picker("", selection: $tab) {
                    Text("Canción").tag(0)
                    Text("Letras").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
                Spacer()
                Color.clear.frame(width: 36, height: 36)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            if let track = player.currentTrack {
                if tab == 0 {
                    Spacer(minLength: 8)
                    AsyncImage(url: track.highResCoverURL) { phase in
                        if let img = phase.image {
                            img.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Color.white.opacity(0.08)
                                .overlay(Image(systemName: "music.note").font(.largeTitle).foregroundColor(.secondary))
                        }
                    }
                    .frame(maxWidth: 300, maxHeight: 300)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal, 28)
                    Spacer(minLength: 8)
                } else {
                    lyricsView
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)

                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { player.position },
                            set: { player.seek(to: $0) }
                        ),
                        in: 0...max(player.duration, 1)
                    )
                    .tint(.white)

                    HStack {
                        Text(formatTime(player.position))
                        Spacer()
                        Text(formatTime(player.duration))
                    }
                    .font(.caption2)
                    .foregroundColor(.secondary)
                }
                .padding(.horizontal, 24)

                // Neutral controls (no mute button per user preference)
                HStack(spacing: 28) {
                    Button {
                        player.cycleRepeat()
                    } label: {
                        Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                            .font(.body)
                            .foregroundColor(player.repeatMode == .off ? .secondary : .white)
                    }

                    Button {
                        player.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }

                    Button {
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 64))
                            .foregroundColor(.white)
                    }

                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }

                    Color.clear.frame(width: 22, height: 22)
                }
                .padding(.bottom, 28)
            }
        }
        .background(Color(red: 0.04, green: 0.04, blue: 0.05).ignoresSafeArea())
    }

    private var lyricsView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if player.lyrics.isEmpty {
                    Text("No hay letras disponibles para esta canción.")
                        .foregroundColor(.secondary)
                        .padding(.top, 80)
                } else {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { idx, line in
                            let isActive = isCurrentLyric(index: idx)
                            Text(line.text)
                                .font(isActive ? .title3.bold() : .body)
                                .foregroundColor(isActive ? .white : .secondary)
                                .id(idx)
                        }
                    }
                    .padding(24)
                }
            }
            .onChange(of: player.position) { _ in
                if let active = currentLyricIndex() {
                    withAnimation { proxy.scrollTo(active, anchor: .center) }
                }
            }
        }
    }

    private func currentLyricIndex() -> Int? {
        guard !player.lyrics.isEmpty else { return nil }
        var idx: Int? = nil
        for (i, line) in player.lyrics.enumerated() where line.time > 0 && line.time <= player.position {
            idx = i
        }
        return idx
    }

    private func isCurrentLyric(index: Int) -> Bool {
        currentLyricIndex() == index
    }

    private func formatTime(_ secs: Double) -> String {
        guard secs.isFinite && secs >= 0 else { return "0:00" }
        let s = Int(secs)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
