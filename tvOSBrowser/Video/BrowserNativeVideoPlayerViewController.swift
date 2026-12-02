import AVFoundation
import AVKit
import os
import UIKit

@MainActor
final class BrowserNativeVideoPlayerViewController: AVPlayerViewController, BrowserNativeVideoPlayerEventTarget {
    private static let logger = Logger(subsystem: "com.tvosbrowser.swift", category: "NativeVideoPlayer")

    private let videoURL: URL
    private let videoTitle: String
    private let requestHeaders: [String: String]
    private let requestCookies: [HTTPCookie]
    private var assetLoader: BrowserNativeVideoAssetLoader?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?

    init(
        url: URL,
        title: String? = nil,
        requestHeaders: [String: String] = [:],
        cookies: [HTTPCookie] = []
    ) {
        self.videoURL = url
        self.videoTitle = title ?? ""
        self.requestHeaders = requestHeaders
        self.requestCookies = cookies
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        showsPlaybackControls = true

        let playerItem: AVPlayerItem
        if !requestHeaders.isEmpty || !requestCookies.isEmpty {
            var options: [String: Any] = [:]
            if !requestHeaders.isEmpty {
                options["AVURLAssetHTTPHeaderFieldsKey"] = requestHeaders
                if let ua = requestHeaders["User-Agent"], !ua.isEmpty {
                    options["AVURLAssetHTTPUserAgentKey"] = ua
                }
            }
            if !requestCookies.isEmpty {
                options["AVURLAssetHTTPCookiesKey"] = requestCookies
            }
            let loader = BrowserNativeVideoAssetLoader(requestHeaders: requestHeaders, cookies: requestCookies)
            let assetURL = loader.assetURL(forPlaybackURL: videoURL)
            let asset = AVURLAsset(url: assetURL, options: options)
            loader.attach(to: asset)
            self.assetLoader = loader
            playerItem = AVPlayerItem(asset: asset)
        } else {
            playerItem = AVPlayerItem(url: videoURL)
        }

        let avPlayer = AVPlayer(playerItem: playerItem)
        self.player = avPlayer

        statusObservation = playerItem.observe(\.status, options: [.initial, .new]) { item, _ in
            if item.status == .failed, let error = item.error {
                Self.logger.error("Player item failed: \(error.localizedDescription)")
            }
        }
        timeControlObservation = avPlayer.observe(\.timeControlStatus, options: [.new]) { player, _ in
            Self.logger.debug("timeControlStatus changed: \(player.timeControlStatus.rawValue)")
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        player?.play()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        player?.pause()
    }

    // MARK: - BrowserNativeVideoPlayerEventTarget

    @objc(togglePlayback)
    func togglePlayback() {
        guard let player else { return }
        if player.rate > 0 {
            player.pause()
        } else {
            player.play()
        }
    }

    @objc(skipByInterval:)
    func skip(byInterval delta: TimeInterval) {
        guard let player, let item = player.currentItem else { return }
        var current = CMTimeGetSeconds(player.currentTime())
        if !current.isFinite { current = 0 }
        let duration = CMTimeGetSeconds(item.duration)
        var target = current + delta
        if duration.isFinite && duration > 0 {
            target = min(max(target, 0), max(duration - 0.05, 0))
        } else {
            target = max(target, 0)
        }
        let time = CMTimeMakeWithSeconds(target, preferredTimescale: Int32(NSEC_PER_SEC))
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    @objc(scrubByHorizontalDelta:)
    func scrub(byHorizontalDelta delta: CGFloat) {
        let secondsDelta = TimeInterval(delta) / 4.0
        guard abs(secondsDelta) >= 0.01 else { return }
        skip(byInterval: secondsDelta)
    }
}
