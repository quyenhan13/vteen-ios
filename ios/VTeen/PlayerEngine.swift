import AVFoundation
import AVKit
import Combine
import Foundation
import UIKit

/// Dedicated AVPlayer engine implementing Apple's `chaseTime` seek coalescing pattern
/// so rapid scrubbing or repeated ±10s taps never freeze HLS decoding.
@MainActor
final class PlayerEngine: NSObject, ObservableObject {
    let player = AVPlayer()

    @Published var isPlaying = false
    @Published var isBuffering = true
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var bufferedTime: Double = 0
    @Published var playbackRate: Float = 1.0
    @Published var errorMessage: String?
    @Published var isPiPActive = false
    @Published var isPiPPossible = false
    @Published var videoGravity: AVLayerVideoGravity = .resizeAspect

    var onItemFailed: (() -> Void)?
    var onDidFinishPlaying: (() -> Void)?

    private var pipController: AVPictureInPictureController?
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var bufferObserver: NSKeyValueObservation?
    private var durationObserver: NSKeyValueObservation?
    private var pipPossibleObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var stallObserver: NSObjectProtocol?

    // Coalesced smooth-seeking state
    private var isSeekInProgress = false
    private var chaseTime: CMTime = .invalid
    private var pendingResumeTime: Double = 0
    private var isScrubbing = false
    private var shouldPlay = true

    override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        installTimeObserver()
        observePlayerState()
    }

    deinit {
        if let obs = timeObserver {
            player.removeTimeObserver(obs)
        }
        statusObserver?.invalidate()
        timeControlObserver?.invalidate()
        bufferObserver?.invalidate()
        durationObserver?.invalidate()
        pipPossibleObserver?.invalidate()
        if let obs = endObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = stallObserver { NotificationCenter.default.removeObserver(obs) }
    }

    // MARK: - Media loading

    func load(url: URL, resumeAt: Double = 0) {
        clearCurrentItemObservers()
        errorMessage = nil
        isBuffering = true
        shouldPlay = true
        currentTime = max(0, resumeAt)
        duration = 0
        bufferedTime = 0
        pendingResumeTime = resumeAt > 1 ? resumeAt : 0
        isSeekInProgress = false
        chaseTime = .invalid

        let headers = [
            "Referer": "https://vteen.shop/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)

        // Optimized HLS buffering to prevent stalls and speed up seek recovery
        item.preferredForwardBufferDuration = 12
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = false

        observeItem(item)
        player.replaceCurrentItem(with: item)
        startPlayingRespectingBuffer()
    }

    func stop() {
        shouldPlay = false
        clearCurrentItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        isBuffering = false
    }

    // MARK: - Transport controls

    func togglePlayPause() {
        if player.timeControlStatus == .playing || player.rate > 0 {
            shouldPlay = false
            player.pause()
            isPlaying = false
        } else {
            shouldPlay = true
            // If finished at end, restart cleanly
            if duration > 1 && currentTime >= duration - 0.5 {
                seek(to: 0, exact: true)
            }
            startPlayingRespectingBuffer()
            isPlaying = true
        }
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        if shouldPlay && isPlaying {
            player.rate = rate
        }
    }

    private func startPlayingRespectingBuffer() {
        guard shouldPlay else { return }
        // Let AVPlayer buffer cleanly before starting (unlike playImmediately)
        player.play()
        if playbackRate != 1.0 {
            player.rate = playbackRate
        }
    }

    func toggleVideoGravity() {
        videoGravity = (videoGravity == .resizeAspect) ? .resizeAspectFill : .resizeAspect
    }

    func skip(by delta: Double) {
        let base = chaseTime.isValid ? chaseTime.seconds : currentTime
        let upper = duration > 0 ? duration : base + max(delta, 0)
        let target = min(max(base + delta, 0), upper)
        currentTime = target
        seek(to: target, exact: false)
    }

    func beginScrubbing() {
        isScrubbing = true
    }

    func scrub(to seconds: Double) {
        let clamped = min(max(seconds, 0), max(duration, 0))
        currentTime = clamped
        seek(to: clamped, exact: false)
    }

    func endScrubbing(at seconds: Double) {
        let clamped = min(max(seconds, 0), max(duration, 0))
        currentTime = clamped
        isScrubbing = false
        seek(to: clamped, exact: true)
    }

    /// Coalesced smooth seek (prevents decoder thrashing when scrubbing fast on HLS).
    func seek(to seconds: Double, exact: Bool) {
        guard player.currentItem != nil, seconds.isFinite else { return }
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        chaseTime = target
        if !isSeekInProgress {
            performNextSeek(exact: exact)
        }
    }

    private func performNextSeek(exact: Bool) {
        guard chaseTime.isValid, let item = player.currentItem, item.status == .readyToPlay else {
            isSeekInProgress = false
            return
        }

        let target = chaseTime
        chaseTime = .invalid
        isSeekInProgress = true

        // Use keyframe tolerance while scrubbing for instant, non-freezing seeks
        let tol = exact
            ? CMTime(seconds: 0.25, preferredTimescale: 600)
            : CMTime(seconds: 1.5, preferredTimescale: 600)

        player.seek(to: target, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isSeekInProgress = false
                if self.chaseTime.isValid {
                    self.performNextSeek(exact: !self.isScrubbing)
                }
            }
        }
    }

    // MARK: - Picture in Picture

    func attach(playerLayer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPiPPossible = false
            return
        }
        if let existing = pipController, existing.playerLayer === playerLayer { return }
        let controller = AVPictureInPictureController(playerLayer: playerLayer)
        controller?.delegate = self
        pipController = controller
        pipPossibleObserver = controller?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            let possible = ctrl.isPictureInPicturePossible
            Task { @MainActor [weak self] in
                self?.isPiPPossible = possible
            }
        }
    }

    func togglePiP() {
        guard let pip = pipController else { return }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else if pip.isPictureInPicturePossible {
            pip.startPictureInPicture()
        }
    }

    // MARK: - Observers

    private func installTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            guard !self.isScrubbing, !self.isSeekInProgress, !self.chaseTime.isValid else { return }
            let seconds = time.seconds
            if seconds.isFinite && seconds >= 0 {
                self.currentTime = seconds
            }
        }
    }

    private func observePlayerState() {
        timeControlObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                switch status {
                case .playing:
                    self.isPlaying = true
                    self.isBuffering = false
                case .paused:
                    self.isPlaying = false
                    self.isBuffering = false
                case .waitingToPlayAtSpecifiedRate:
                    self.isBuffering = true
                @unknown default:
                    break
                }
            }
        }
    }

    private func observeItem(_ item: AVPlayerItem) {
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            let status = observed.status
            let errText = observed.error?.localizedDescription
            let errCode = (observed.error as NSError?)?.code
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                switch status {
                case .readyToPlay:
                    let dur = observed.duration.seconds
                    if dur.isFinite && dur > 0 { self.duration = dur }
                    self.isBuffering = false
                    if self.pendingResumeTime > 1 {
                        let t = self.pendingResumeTime
                        self.pendingResumeTime = 0
                        self.seek(to: t, exact: true)
                    } else if self.chaseTime.isValid && !self.isSeekInProgress {
                        self.performNextSeek(exact: true)
                    }
                    self.startPlayingRespectingBuffer()
                case .failed:
                    self.isBuffering = false
                    if let code = errCode {
                        self.errorMessage = "\(errText ?? "Lỗi phát video") (mã \(code))"
                    } else {
                        self.errorMessage = errText ?? "Không phát được nguồn video này."
                    }
                    self.onItemFailed?()
                default:
                    break
                }
            }
        }

        durationObserver = item.observe(\.duration, options: [.new]) { [weak self] observed, _ in
            let dur = observed.duration.seconds
            guard dur.isFinite && dur > 0 else { return }
            Task { @MainActor [weak self] in
                self?.duration = dur
            }
        }

        bufferObserver = item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] observed, _ in
            guard let range = observed.loadedTimeRanges.first?.timeRangeValue else { return }
            let end = range.start.seconds + range.duration.seconds
            guard end.isFinite && end >= 0 else { return }
            Task { @MainActor [weak self] in
                self?.bufferedTime = end
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onDidFinishPlaying?()
            }
        }

        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isBuffering = true
                if self.shouldPlay {
                    self.startPlayingRespectingBuffer()
                }
            }
        }
    }

    private func clearCurrentItemObservers() {
        statusObserver?.invalidate()
        statusObserver = nil
        bufferObserver?.invalidate()
        bufferObserver = nil
        durationObserver?.invalidate()
        durationObserver = nil
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
            endObserver = nil
        }
        if let obs = stallObserver {
            NotificationCenter.default.removeObserver(obs)
            stallObserver = nil
        }
    }
}

extension PlayerEngine: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in self.isPiPActive = true }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in self.isPiPActive = false }
    }
}
