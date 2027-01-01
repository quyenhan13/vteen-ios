import AVFoundation
import AVKit
import SwiftUI
import UIKit
import WebKit

/// Unified custom cinema player (single control layer over bare AVPlayerLayer).
/// Features: smooth chaseTime scrubbing, double-tap ±10s, buffer bar, speed picker,
/// AirPlay, PiP, aspect Fill/Fit, quick episode drawer, server switcher, and rotation toggle.
struct PlayerView: View {
    let request: PlaybackRequest

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @StateObject private var engine = PlayerEngine()

    @State private var currentEpisode: Episode
    @State private var serverIndex: Int
    @State private var showControls = true
    @State private var hideWorkItem: DispatchWorkItem?
    @State private var isLandscapeLocked = false
    @State private var showEpisodeSheet = false

    // Double-tap seek feedback
    @State private var skipFeedbackSide: Int = 0 // -1 left, +1 right
    @State private var skipFeedbackAmount = 0
    @State private var skipFeedbackWorkItem: DispatchWorkItem?

    // Scrubbing UI state (kept local so AVPlayer never thrashes)
    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var lastPersistedTime: Double = 0
    @State private var autoFallbackUsed = false

    // Resolved stream URLs from /api/play (cached per episode+server to avoid 429)
    @State private var resolvedServer: StreamServer?
    @State private var resolvedCache: [String: StreamServer] = [:]
    @State private var isResolvingStream = false
    @State private var resolveError: String?

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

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

    private var serverOptions: [ServerOption] {
        currentEpisode.availableServerOptions
    }

    private var activeOption: ServerOption? {
        guard !serverOptions.isEmpty else { return nil }
        let idx = min(max(serverIndex, 0), serverOptions.count - 1)
        return serverOptions[idx]
    }

    private var activeServer: StreamServer? {
        resolvedServer
    }

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height

            ZStack {
                Color.black.ignoresSafeArea()

                if isResolvingStream {
                    VStack(spacing: 14) {
                        ProgressView()
                            .scaleEffect(1.3)
                            .tint(Theme.cyan)
                        Text("Đang lấy link phát...")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.secondaryText)
                    }
                } else if let server = activeServer {
                    if server.isDirectVideo {
                        directVideoLayer(geo: geo, isLandscape: isLandscape)
                    } else {
                        embedFallbackLayer(server: server, isLandscape: isLandscape)
                    }
                } else if let err = resolveError {
                    errorBanner(err)
                } else if serverOptions.isEmpty {
                    emptySourceState
                } else {
                    ProgressView()
                        .scaleEffect(1.3)
                        .tint(Theme.cyan)
                }
            }
        }
        .statusBar(hidden: true)
        .sheet(isPresented: $showEpisodeSheet) {
            episodeDrawer
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            AppDelegate.orientationLock = .allButUpsideDown
            configureEngineCallbacks()
            loadActiveServer(resumeAt: request.startTime)
            scheduleAutoHide()
        }
        .onDisappear {
            hideWorkItem?.cancel()
            skipFeedbackWorkItem?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
            saveProgressNow()
            engine.stop()
            OrientationManager.rotate(to: .portrait)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                AppDelegate.orientationLock = .allButUpsideDown
            }
        }
        .onReceive(engine.$currentTime) { time in
            guard !isScrubbing, engine.isPlaying else { return }
            // Throttle UserDefaults writes to once every 15s to prevent UI stutter
            if abs(time - lastPersistedTime) >= 15 {
                lastPersistedTime = time
                store.recordProgress(
                    series: request.series,
                    episode: currentEpisode,
                    position: time,
                    duration: engine.duration
                )
            }
        }
    }

    // MARK: - Direct HLS / MP4 Unified Layer

    private func directVideoLayer(geo: GeometryProxy, isLandscape: Bool) -> some View {
        ZStack {
            PlayerSurfaceView(engine: engine)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // Tap & Double-tap gesture surface
            HStack(spacing: 0) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { triggerDoubleTapSkip(delta: -10) }
                    .onTapGesture(count: 1) { toggleControls() }

                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { triggerDoubleTapSkip(delta: 10) }
                    .onTapGesture(count: 1) { toggleControls() }
            }
            .ignoresSafeArea()

            // Double-tap ripple indicator
            if skipFeedbackSide != 0 {
                HStack {
                    if skipFeedbackSide > 0 { Spacer() }
                    VStack(spacing: 6) {
                        Image(systemName: skipFeedbackSide < 0 ? "gobackward.10" : "goforward.10")
                            .font(.system(size: 32, weight: .bold))
                        Text("\(skipFeedbackSide < 0 ? "-" : "+")\(abs(skipFeedbackAmount))s")
                            .font(.system(size: 13, weight: .heavy))
                    }
                    .foregroundColor(.white)
                    .padding(22)
                    .background(Color.black.opacity(0.62), in: Circle())
                    .padding(.horizontal, 48)
                    if skipFeedbackSide < 0 { Spacer() }
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // Unified custom controls overlay
            if showControls || engine.errorMessage != nil {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                VStack(spacing: 0) {
                    topBar(isLandscape: isLandscape)
                    Spacer()
                    if let err = engine.errorMessage {
                        errorBanner(err)
                    } else {
                        centerTransport
                    }
                    Spacer()
                    bottomBar(isLandscape: isLandscape)
                }
                .transition(.opacity)
            } else if engine.isBuffering {
                ProgressView()
                    .scaleEffect(1.3)
                    .tint(Theme.cyan)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Top Bar

    private func topBar(isLandscape: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.black.opacity(0.5), in: Circle())
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(request.series.seriesName)
                    .font(.system(size: isLandscape ? 14 : 15, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text("Tập \(currentEpisode.episode)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Theme.cyan)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Server switcher
            if serverOptions.count > 1 {
                Menu {
                    ForEach(Array(serverOptions.enumerated()), id: \.offset) { idx, opt in
                        Button {
                            switchServer(to: idx)
                        } label: {
                            if idx == serverIndex {
                                Label(opt.label, systemImage: "checkmark")
                            } else {
                                Text(opt.label)
                            }
                        }
                    }
                } label: {
                    pillButton(icon: "server.rack", title: compactServerLabel(activeOption?.label ?? "SV"))
                }
            }

            // Playback speed
            Menu {
                ForEach(rates, id: \.self) { rate in
                    Button {
                        engine.setRate(rate)
                        scheduleAutoHide()
                    } label: {
                        if engine.playbackRate == rate {
                            Label(formatRate(rate), systemImage: "checkmark")
                        } else {
                            Text(formatRate(rate))
                        }
                    }
                }
            } label: {
                pillButton(icon: nil, title: formatRate(engine.playbackRate))
            }

            // Aspect Fill / Fit
            Button {
                engine.toggleVideoGravity()
                scheduleAutoHide()
            } label: {
                Image(systemName: engine.videoGravity == .resizeAspect ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.5), in: Circle())
            }

            // PiP button
            if engine.isPiPPossible {
                Button {
                    engine.togglePiP()
                } label: {
                    Image(systemName: engine.isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.5), in: Circle())
                }
            }

            // Native AirPlay picker
            AirPlayButtonView()
                .frame(width: 34, height: 34)
                .background(Color.black.opacity(0.5), in: Circle())
        }
        .padding(.horizontal, 16)
        .padding(.top, isLandscape ? 10 : 12)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.78), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Center Transport

    private var centerTransport: some View {
        HStack(spacing: 42) {
            Button {
                engine.skip(by: -10)
                scheduleAutoHide()
            } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 54, height: 54)
                    .background(Color.black.opacity(0.45), in: Circle())
            }

            Button {
                engine.togglePlayPause()
                scheduleAutoHide()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.black.opacity(0.55))
                        .frame(width: 74, height: 74)
                        .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))

                    if engine.isBuffering {
                        ProgressView()
                            .scaleEffect(1.3)
                            .tint(Theme.cyan)
                    } else {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(.white)
                            .offset(x: engine.isPlaying ? 0 : 2)
                    }
                }
            }

            Button {
                engine.skip(by: 10)
                scheduleAutoHide()
            } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 54, height: 54)
                    .background(Color.black.opacity(0.45), in: Circle())
            }
        }
    }

    // MARK: - Bottom Bar (Smooth Scrubber + Episode Controls + Fullscreen Rotate)

    private func bottomBar(isLandscape: Bool) -> some View {
        let displayTime = isScrubbing ? scrubPosition : engine.currentTime
        let total = max(engine.duration, 0)
        let remaining = max(total - displayTime, 0)

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(formatTime(displayTime))
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundColor(.white)
                    .frame(minWidth: 44, alignment: .leading)

                SmoothScrubber(
                    value: displayTime,
                    buffered: engine.bufferedTime,
                    duration: total,
                    onEditingChanged: { editing, newValue in
                        if editing {
                            if !isScrubbing {
                                isScrubbing = true
                                engine.beginScrubbing()
                                hideWorkItem?.cancel()
                            }
                            scrubPosition = newValue
                            engine.scrub(to: newValue)
                        } else {
                            isScrubbing = false
                            scrubPosition = newValue
                            engine.endScrubbing(at: newValue)
                            scheduleAutoHide()
                        }
                    }
                )
                .frame(height: 28)

                Text(total > 0 ? "-\(formatTime(remaining))" : "--:--")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white.opacity(0.75))
                    .frame(minWidth: 48, alignment: .trailing)
            }

            HStack(spacing: 14) {
                // Quick episode list drawer
                Button {
                    hideWorkItem?.cancel()
                    showEpisodeSheet = true
                } label: {
                    pillButton(icon: "list.bullet", title: "Tập (\(sortedEpisodes.count))")
                }

                Spacer(minLength: 0)

                if let idx = currentEpisodeIndex {
                    Button {
                        if idx > 0 { switchEpisode(to: sortedEpisodes[idx - 1]) }
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 15))
                            .foregroundColor(idx > 0 ? .white : .white.opacity(0.3))
                            .frame(width: 34, height: 34)
                    }
                    .disabled(idx <= 0)

                    Button {
                        if idx + 1 < sortedEpisodes.count { switchEpisode(to: sortedEpisodes[idx + 1]) }
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 15))
                            .foregroundColor(idx + 1 < sortedEpisodes.count ? .white : .white.opacity(0.3))
                            .frame(width: 34, height: 34)
                    }
                    .disabled(idx + 1 >= sortedEpisodes.count)
                }

                // Rotate landscape / portrait button (works even with Rotation Lock ON)
                Button {
                    toggleOrientation()
                    scheduleAutoHide()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                            .font(.system(size: 13, weight: .bold))
                        Text(isLandscape ? "Dọc" : "Xoay full")
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Theme.cyanGradient, in: Capsule())
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, isLandscape ? 12 : 20)
        .background(
            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.84)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Embed fallback (YouTube / third-party hosts only)

    private func embedFallbackLayer(server: StreamServer, isLandscape: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.series.seriesName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("Tập \(currentEpisode.episode) • \(server.label)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.cyan)
                }
                Spacer()
                if serverOptions.count > 1 {
                    Menu {
                        ForEach(Array(serverOptions.enumerated()), id: \.offset) { idx, opt in
                            Button { switchServer(to: idx) } label: {
                                if idx == serverIndex { Label(opt.label, systemImage: "checkmark") } else { Text(opt.label) }
                            }
                        }
                    } label: {
                        pillButton(icon: "server.rack", title: compactServerLabel(server.label))
                    }
                }
                Button { toggleOrientation() } label: {
                    Image(systemName: isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: 32, height: 32)
                        .background(Theme.cyanGradient, in: Circle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, isLandscape ? 6 : 10)
            .background(Color(red: 0.05, green: 0.05, blue: 0.08))

            EmbedPlayerWebView(server: server)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Episode Picker Drawer

    private var episodeDrawer: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 108), spacing: 10)], spacing: 10) {
                        ForEach(sortedEpisodes) { ep in
                            let active = ep.id == currentEpisode.id
                            Button {
                                showEpisodeSheet = false
                                if !active {
                                    switchEpisode(to: ep)
                                }
                            } label: {
                                Text("Tập \(ep.episode)")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(active ? .black : .white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(
                                        Group {
                                            if active {
                                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.cyanGradient)
                                            } else {
                                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface)
                                            }
                                        }
                                    )
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Chọn tập")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { showEpisodeSheet = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Helper UI

    private func pillButton(icon: String?, title: String) -> some View {
        HStack(spacing: 5) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .lineLimit(1)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.52), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
    }

    private var emptySourceState: some View {
        VStack(spacing: 14) {
            Text("Tập này chưa có nguồn phát.")
                .foregroundColor(.white)
            Button("Đóng") { dismiss() }
                .foregroundColor(Theme.cyan)
        }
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
                .padding(.horizontal, 24)

            HStack(spacing: 12) {
                if serverOptions.count > 1 {
                    Button {
                        switchServer(to: (serverIndex + 1) % serverOptions.count)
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
                    if let opt = activeOption {
                        resolvedCache.removeValue(forKey: "\(currentEpisode.episode)-\(opt.number)")
                    }
                    loadActiveServer(resumeAt: engine.currentTime)
                } label: {
                    Text("Thử lại")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                Button {
                    dismiss()
                } label: {
                    Text("Đóng")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.1), in: Capsule())
                }
            }
        }
        .padding(22)
        .background(Color.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Actions & lifecycle

    private func configureEngineCallbacks() {
        engine.onItemFailed = { [self] in
            if !autoFallbackUsed && serverOptions.count > 1 {
                autoFallbackUsed = true
                let nextIdx = (serverIndex + 1) % serverOptions.count
                serverIndex = nextIdx
                loadActiveServer(resumeAt: engine.currentTime)
            }
        }
        engine.onDidFinishPlaying = { [self] in
            if let idx = currentEpisodeIndex, idx + 1 < sortedEpisodes.count {
                switchEpisode(to: sortedEpisodes[idx + 1])
            } else {
                showControls = true
            }
        }
    }

    private func loadActiveServer(resumeAt: Double) {
        resolveError = nil
        guard let option = activeOption else {
            resolvedServer = nil
            engine.stop()
            return
        }

        let cacheKey = "\(currentEpisode.episode)-\(option.number)"
        if let cached = resolvedCache[cacheKey] {
            applyResolvedServer(cached, resumeAt: resumeAt)
            return
        }

        if let direct = option.directURL {
            let srv = StreamServer(id: option.number, label: option.label, url: direct)
            resolvedCache[cacheKey] = srv
            applyResolvedServer(srv, resumeAt: resumeAt)
            return
        }

        isResolvingStream = true
        let slug = request.series.slug
        let epNum = currentEpisode.episode
        let svNum = option.number
        let label = option.label

        Task {
            do {
                let url = try await VaultService.shared.fetchPlayURL(
                    slug: slug,
                    episode: epNum,
                    serverNumber: svNum
                )
                let srv = StreamServer(id: svNum, label: label, url: url)
                await MainActor.run {
                    self.resolvedCache[cacheKey] = srv
                    self.isResolvingStream = false
                    self.applyResolvedServer(srv, resumeAt: resumeAt)
                }
            } catch VaultError.unauthorized {
                await MainActor.run {
                    self.isResolvingStream = false
                    self.dismiss()
                    self.store.lockVault()
                }
            } catch {
                await MainActor.run {
                    self.isResolvingStream = false
                    self.resolvedServer = nil
                    self.resolveError = error.localizedDescription
                }
            }
        }
    }

    private func applyResolvedServer(_ server: StreamServer, resumeAt: Double) {
        resolvedServer = server
        if server.isDirectVideo {
            engine.load(url: server.url, resumeAt: resumeAt)
        } else {
            engine.stop()
            store.recordProgress(series: request.series, episode: currentEpisode, position: 0, duration: 0)
        }
    }

    private func switchEpisode(to episode: Episode) {
        saveProgressNow()
        currentEpisode = episode
        serverIndex = 0
        autoFallbackUsed = false
        lastPersistedTime = 0
        loadActiveServer(resumeAt: 0)
        scheduleAutoHide()
    }

    private func switchServer(to index: Int) {
        let resume = engine.currentTime
        serverIndex = index
        autoFallbackUsed = true
        loadActiveServer(resumeAt: resume)
        scheduleAutoHide()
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

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
        if showControls {
            scheduleAutoHide()
        } else {
            hideWorkItem?.cancel()
        }
    }

    private func scheduleAutoHide() {
        hideWorkItem?.cancel()
        let work = DispatchWorkItem {
            if engine.isPlaying && !isScrubbing && engine.errorMessage == nil {
                withAnimation(.easeOut(duration: 0.25)) {
                    showControls = false
                }
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: work)
    }

    private func triggerDoubleTapSkip(delta: Double) {
        engine.skip(by: delta)
        let side = delta < 0 ? -1 : 1
        if skipFeedbackSide == side {
            skipFeedbackAmount += Int(delta)
        } else {
            skipFeedbackSide = side
            skipFeedbackAmount = Int(delta)
        }
        skipFeedbackWorkItem?.cancel()
        let work = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.2)) {
                skipFeedbackSide = 0
                skipFeedbackAmount = 0
            }
        }
        skipFeedbackWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
    }

    private func saveProgressNow() {
        guard activeServer?.isDirectVideo == true, engine.currentTime > 1 else { return }
        store.recordProgress(
            series: request.series,
            episode: currentEpisode,
            position: engine.currentTime,
            duration: engine.duration
        )
    }

    private func compactServerLabel(_ raw: String) -> String {
        let upper = raw.uppercased()
        if upper.contains("THUY") { return "TM" }
        if upper.contains("VIET") { return "VS" }
        if upper.contains("LỒNG") || upper.contains("LONG") { return "LT" }
        return String(upper.prefix(6))
    }

    private func formatRate(_ rate: Float) -> String {
        rate == floor(rate) ? String(format: "%.0fx", rate) : String(format: "%.2gx", rate)
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(Int(seconds.isFinite ? seconds : 0), 0)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Smooth Scrubber with Buffer Track

private struct SmoothScrubber: View {
    let value: Double
    let buffered: Double
    let duration: Double
    let onEditingChanged: (Bool, Double) -> Void

    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let safeDur = max(duration, 1)
            let progress = duration > 0 ? min(max(value / safeDur, 0), 1) : 0
            let bufProgress = duration > 0 ? min(max(buffered / safeDur, 0), 1) : 0
            let knobSize: CGFloat = isDragging ? 18 : 13

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(height: 4)

                Capsule()
                    .fill(Color.white.opacity(0.42))
                    .frame(width: w * bufProgress, height: 4)

                Capsule()
                    .fill(Theme.cyanGradient)
                    .frame(width: w * progress, height: 4)

                Circle()
                    .fill(Color.white)
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: Theme.cyan.opacity(0.5), radius: isDragging ? 6 : 2)
                    .offset(x: max(min(w * progress - knobSize / 2, w - knobSize), 0))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let ratio = min(max(gesture.location.x / w, 0), 1)
                        let seconds = Double(ratio) * safeDur
                        isDragging = true
                        onEditingChanged(true, seconds)
                    }
                    .onEnded { gesture in
                        let ratio = min(max(gesture.location.x / w, 0), 1)
                        let seconds = Double(ratio) * safeDur
                        isDragging = false
                        onEditingChanged(false, seconds)
                    }
            )
        }
    }
}

// MARK: - Bare AVPlayerLayer host (zero Apple chrome overlap)

private struct PlayerSurfaceView: UIViewRepresentable {
    @ObservedObject var engine: PlayerEngine

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = engine.player
        view.playerLayer.videoGravity = engine.videoGravity
        // Defer PiP setup off the SwiftUI view-creation pass to avoid mutating @Published during update
        DispatchQueue.main.async {
            engine.attach(playerLayer: view.playerLayer)
        }
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== engine.player {
            uiView.playerLayer.player = engine.player
        }
        if uiView.playerLayer.videoGravity != engine.videoGravity {
            uiView.playerLayer.videoGravity = engine.videoGravity
        }
    }

    final class PlayerContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
}

// MARK: - Native AirPlay Route Picker

private struct AirPlayButtonView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(red: 0, green: 0.91, blue: 1, alpha: 1)
        picker.backgroundColor = .clear
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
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
