import AVFoundation
import AVKit
import SwiftUI
import UIKit
import WebKit

struct PlayerView: View {
    let request: PlaybackRequest

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var currentEpisode: Episode
    @State private var serverIndex: Int
    @State private var player: AVPlayer?
    @State private var statusObserver: NSKeyValueObservation?
    @State private var isBuffering = true
    @State private var playbackError: String?
    @State private var timeObserver: Any?
    @State private var lastSavedAt: Double = 0
    @State private var isLandscapeLocked = false

    init(request: PlaybackRequest) {
        self.request = request
        _currentEpisode = State(initialValue: request.episode)
        _serverIndex = State(initialValue: request.initialServerIndex)
    }

    private var sortedEpisodes: [Episode] {
        request.series.sortedEpisodes
    }

    private var currentEpisodeIndex: Int? {
        sortedEpisodes.firstIndex { $0.id == currentEpisode.id }
    }

    private var servers: [StreamServer] {
        currentEpisode.servers
    }

    private var activeServer: StreamServer? {
        guard !servers.isEmpty else { return nil }
        let idx = min(max(serverIndex, 0), servers.count - 1)
        return servers[idx]
    }

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height

            VStack(spacing: 0) {
                headerBar(compact: isLandscape)

                ZStack {
                    Color.black

                    if let server = activeServer {
                        if server.isDirectVideo {
                            if let avPlayer = player {
                                NativeAVPlayerController(player: avPlayer)
                            } else {
                                Color.black
                            }
                        } else {
                            EmbedPlayerWebView(server: server)
                        }
                    } else {
                        Text("Tập này chưa có nguồn phát.")
                            .foregroundColor(.white)
                    }

                    if isBuffering && activeServer?.isDirectVideo == true {
                        ProgressView()
                            .scaleEffect(1.3)
                            .tint(Theme.cyan)
                            .allowsHitTesting(false)
                    }

                    if let err = playbackError {
                        errorBanner(err)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            .background(Color.black.ignoresSafeArea())
        }
        .statusBar(hidden: true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            AppDelegate.orientationLock = .allButUpsideDown
            startPlayback(seekTo: request.startTime)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            OrientationManager.rotate(to: .portrait)
            // Restore free rotation briefly after returning to portrait
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                AppDelegate.orientationLock = .allButUpsideDown
            }
            saveCurrentProgress()
            tearDownPlayer()
        }
    }

    // MARK: - Dedicated Header Bar (never overlaps AVPlayerViewController controls)

    private func headerBar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.12), in: Circle())
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(request.series.seriesName)
                    .font(.system(size: compact ? 13 : 14, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text("Tập \(currentEpisode.episode)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Theme.cyan)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if servers.count > 1 {
                Menu {
                    ForEach(Array(servers.enumerated()), id: \.offset) { idx, srv in
                        Button {
                            switchServer(to: idx)
                        } label: {
                            if idx == serverIndex {
                                Label(srv.label, systemImage: "checkmark")
                            } else {
                                Text(srv.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 11))
                        Text(compactServerLabel(activeServer?.label ?? "SV"))
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.14), in: Capsule())
                }
            }

            if let idx = currentEpisodeIndex {
                Button {
                    if idx > 0 { switchEpisode(to: sortedEpisodes[idx - 1]) }
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 12))
                        .foregroundColor(idx > 0 ? .white : .white.opacity(0.28))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .disabled(idx <= 0)

                Button {
                    if idx + 1 < sortedEpisodes.count { switchEpisode(to: sortedEpisodes[idx + 1]) }
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 12))
                        .foregroundColor(idx + 1 < sortedEpisodes.count ? .white : .white.opacity(0.28))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .disabled(idx + 1 >= sortedEpisodes.count)
            }

            Button {
                toggleOrientation()
            } label: {
                Image(systemName: isLandscapeLocked ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 32, height: 32)
                    .background(Theme.cyanGradient, in: Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, compact ? 6 : 10)
        .background(Color(red: 0.05, green: 0.05, blue: 0.08))
    }

    private func toggleOrientation() {
        isLandscapeLocked.toggle()
        if isLandscapeLocked {
            OrientationManager.rotate(to: .landscapeRight)
        } else {
            OrientationManager.rotate(to: .portrait)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                AppDelegate.orientationLock = .allButUpsideDown
            }
        }
    }

    private func compactServerLabel(_ raw: String) -> String {
        let upper = raw.uppercased()
        if upper.contains("THUY") { return "TM" }
        if upper.contains("VIET") { return "VS" }
        if upper.contains("LỒNG") || upper.contains("LONG") { return "LT" }
        return String(upper.prefix(6))
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundColor(.yellow)
            Text(message)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            HStack(spacing: 12) {
                if servers.count > 1 {
                    Button {
                        switchServer(to: (serverIndex + 1) % servers.count)
                    } label: {
                        Text("Đổi Server")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 9)
                            .background(Theme.cyanGradient, in: Capsule())
                    }
                }
                Button {
                    startPlayback(seekTo: 0)
                } label: {
                    Text("Thử lại")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
            }
        }
        .padding(24)
        .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Player lifecycle

    private func switchEpisode(to episode: Episode) {
        saveCurrentProgress()
        currentEpisode = episode
        serverIndex = 0
        startPlayback(seekTo: 0)
    }

    private func switchServer(to index: Int) {
        let resume = player?.currentTime().seconds ?? 0
        serverIndex = index
        startPlayback(seekTo: resume.isFinite && resume > 0 ? resume : 0)
    }

    private func startPlayback(seekTo startTime: Double) {
        tearDownPlayer()
        playbackError = nil

        guard let server = activeServer else {
            isBuffering = false
            playbackError = "Không tìm thấy link phát cho tập này."
            return
        }

        if !server.isDirectVideo {
            isBuffering = false
            store.recordProgress(series: request.series, episode: currentEpisode, position: 0, duration: 0)
            return
        }

        isBuffering = true

        let headers = [
            "Referer": "https://vteen.shop/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
        ]
        let asset = AVURLAsset(url: server.url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.allowsExternalPlayback = true
        newPlayer.usesExternalPlaybackWhileExternalScreenIsActive = true

        statusObserver = item.observe(\.status, options: [.new]) { observedItem, _ in
            DispatchQueue.main.async {
                switch observedItem.status {
                case .readyToPlay:
                    self.isBuffering = false
                    if startTime > 1 {
                        let target = CMTime(seconds: startTime, preferredTimescale: 600)
                        newPlayer.seek(to: target)
                    }
                    newPlayer.play()
                case .failed:
                    self.isBuffering = false
                    if self.servers.count > 1 && self.serverIndex == 0 {
                        // Auto-fallback to backup server once
                        self.serverIndex = 1
                        self.startPlayback(seekTo: startTime)
                    } else {
                        self.playbackError = "Không phát được nguồn video này."
                    }
                default:
                    break
                }
            }
        }

        let interval = CMTime(seconds: 5, preferredTimescale: 600)
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak newPlayer] time in
            guard let p = newPlayer, let d = p.currentItem?.duration.seconds, d.isFinite, d > 1 else { return }
            let pos = time.seconds
            guard pos.isFinite, abs(pos - lastSavedAt) >= 4 else { return }
            lastSavedAt = pos
            store.recordProgress(series: request.series, episode: currentEpisode, position: pos, duration: d)
        }

        self.player = newPlayer
    }

    private func saveCurrentProgress() {
        guard let p = player else { return }
        let pos = p.currentTime().seconds
        let dur = p.currentItem?.duration.seconds ?? 0
        if pos.isFinite && pos > 1 {
            store.recordProgress(
                series: request.series,
                episode: currentEpisode,
                position: pos,
                duration: dur.isFinite ? dur : 0
            )
        }
    }

    private func tearDownPlayer() {
        if let obs = timeObserver, let p = player {
            p.removeTimeObserver(obs)
        }
        timeObserver = nil
        statusObserver?.invalidate()
        statusObserver = nil
        player?.pause()
        player = nil
    }
}

// MARK: - Native AVPlayerViewController bridge

private struct NativeAVPlayerController: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.showsPlaybackControls = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        controller.view.backgroundColor = .black
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}

// MARK: - Fallback embed player for YouTube / third-party iframes only

private struct EmbedPlayerWebView: UIViewRepresentable {
    let server: StreamServer

    final class Coordinator {
        var loadedURL: URL?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = true
        if #available(iOS 15.4, *) {
            config.preferences.isElementFullscreenEnabled = true
        }
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.backgroundColor = .black
        webView.isOpaque = false
        webView.scrollView.isScrollEnabled = false
        context.coordinator.loadedURL = server.url
        load(server, in: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.loadedURL != server.url {
            context.coordinator.loadedURL = server.url
            load(server, in: uiView)
        }
    }

    private func load(_ server: StreamServer, in webView: WKWebView) {
        if let ytId = server.youtubeID {
            let html = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>html,body,iframe{margin:0;padding:0;width:100%;height:100%;background:#000;border:0;}</style>
            </head><body>
            <iframe src="https://www.youtube.com/embed/\(ytId)?autoplay=1&playsinline=1&rel=0"
                    allow="autoplay; fullscreen; encrypted-media; picture-in-picture"
                    allowfullscreen></iframe>
            </body></html>
            """
            webView.loadHTMLString(html, baseURL: URL(string: "https://vteen.shop"))
        } else {
            var req = URLRequest(url: server.url)
            req.setValue("https://vteen.shop/", forHTTPHeaderField: "Referer")
            webView.load(req)
        }
    }
}
