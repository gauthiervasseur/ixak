// Camera + microphone recording to MP4 (H.264 1080p, AAC), with pause that leaves no gap.
import AppKit
import AVFoundation

final class Recorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    enum State { case idle, arming, recording, paused, saving }

    /// Main thread only.
    private(set) var state: State = .idle { didSet { onStateChange?() } }
    var onStateChange: (() -> Void)?
    /// The first frame is in the file: the take has really started.
    var onStarted: (() -> Void)?
    var onSaved: ((URL) -> Void)?
    var onError: ((String) -> Void)?
    /// One-shot, called when a save ends (used to quit cleanly while recording).
    var onFinish: (() -> Void)?

    let session = AVCaptureSession()
    var previewOpen = false
    private(set) var lastSaved: URL?
    private(set) var note: String?

    private let videoOut = AVCaptureVideoDataOutput()
    private let audioOut = AVCaptureAudioDataOutput()
    private let q = DispatchQueue(label: "ixak.capture")

    // Owned by the capture queue
    private var configured = false
    private var hasAudio = false
    private var writer: AVAssetWriter?
    private var videoIn: AVAssetWriterInput?
    private var audioIn: AVAssetWriterInput?
    private var url: URL?
    private var wantRecording = false
    private var pausedQ = false
    private var needsResync = false
    private var offset = CMTime.zero
    private var lastVideoPTS = CMTime.invalid
    private var startPTS = CMTime.invalid
    private var audioFormat: CMFormatDescription?
    private var startedNotified = false

    private let lock = NSLock()
    private var _seconds: Double = 0
    /// Length of the take so far (pauses excluded).
    var seconds: Double { lock.lock(); defer { lock.unlock() }; return _seconds }
    private func setSeconds(_ s: Double) { lock.lock(); _seconds = s; lock.unlock() }

    // MARK: Devices

    static func cameras() -> [AVCaptureDevice] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) { types += [.external, .continuityCamera] } else { types.append(.externalUnknown) }
        return unique(AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices)
    }

    static func microphones() -> [AVCaptureDevice] {
        var types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) { types = [.microphone, .external] } else { types = [.builtInMicrophone, .externalUnknown] }
        return unique(AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .audio, position: .unspecified).devices)
    }

    private static func unique(_ d: [AVCaptureDevice]) -> [AVCaptureDevice] {
        var seen = Set<String>()
        return d.filter { seen.insert($0.uniqueID).inserted }
    }

    /// The chosen camera, else the built-in one (not an iPhone that happens to be nearby).
    static func camera() -> AVCaptureDevice? {
        let all = cameras()
        if let id = Prefs.cameraID, let d = all.first(where: { $0.uniqueID == id }) { return d }
        return all.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? AVCaptureDevice.default(for: .video) ?? all.first
    }

    static func microphone() -> AVCaptureDevice? {
        let all = microphones()
        if let id = Prefs.micID, let d = all.first(where: { $0.uniqueID == id }) { return d }
        return AVCaptureDevice.default(for: .audio) ?? all.first
    }

    // MARK: Session

    /// Asks for camera/microphone access if needed, configures and starts the camera.
    func ensureSession(_ done: @escaping (_ ok: Bool, _ message: String?) -> Void) {
        Recorder.requestAccess(.video) { video in
            guard video else {
                done(false, "Їжак may not use the camera. Allow it in System Settings → Privacy & Security → Camera.")
                return
            }
            Recorder.requestAccess(.audio) { _ in
                self.q.async {
                    var result: (Bool, String?) = (true, self.note)
                    if !self.configured { result = self.configure() }
                    if result.0, !self.session.isRunning { self.session.startRunning() }
                    DispatchQueue.main.async {
                        self.note = result.1
                        done(result.0, result.1)
                    }
                }
            }
        }
    }

    private static func requestAccess(_ type: AVMediaType, _ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: type) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    /// Capture queue.
    private func configure() -> (Bool, String?) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach { session.removeInput($0) }

        guard let cam = Recorder.camera(), let vi = try? AVCaptureDeviceInput(device: cam), session.canAddInput(vi) else {
            return (false, "No camera found.")
        }
        session.addInput(vi)

        hasAudio = false
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = Recorder.microphone(), let ai = try? AVCaptureDeviceInput(device: mic), session.canAddInput(ai) {
            session.addInput(ai)
            hasAudio = true
        }

        var note: String?
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else {
            session.sessionPreset = .high
            note = "\(cam.localizedName) can't film in 1080p: recording at its best quality."
        }
        if !hasAudio { note = (note.map { $0 + " " } ?? "") + "No microphone: recording without sound." }

        if session.outputs.isEmpty {
            videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            videoOut.alwaysDiscardsLateVideoFrames = false
            videoOut.setSampleBufferDelegate(self, queue: q)
            audioOut.setSampleBufferDelegate(self, queue: q)
            if session.canAddOutput(videoOut) { session.addOutput(videoOut) }
            if session.canAddOutput(audioOut) { session.addOutput(audioOut) }
        }
        configured = true
        return (true, note)
    }

    /// After choosing another camera or microphone.
    func reconfigure() {
        q.async {
            guard self.configured else { return }
            let r = self.configure()
            DispatchQueue.main.async { self.note = r.1; if !r.0 { self.onError?(r.1 ?? "Camera error.") } }
        }
    }

    /// Turns the camera (and its green light) off when nothing needs it.
    func stopSessionIfIdle() {
        guard state == .idle, !previewOpen else { return }
        q.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    // MARK: Recording (main thread)

    func arm() { state = .arming }

    func cancelArm() {
        guard state == .arming else { return }
        state = .idle
        stopSessionIfIdle()
    }

    func start(to url: URL) {
        state = .recording
        q.async {
            self.url = url
            self.writer = nil; self.videoIn = nil; self.audioIn = nil
            self.offset = .zero
            self.lastVideoPTS = .invalid
            self.startPTS = .invalid
            self.pausedQ = false
            self.needsResync = false
            self.startedNotified = false
            self.setSeconds(0)
            self.wantRecording = true
        }
    }

    func pause() {
        guard state == .recording else { return }
        state = .paused
        q.async { self.pausedQ = true }
    }

    func resume() {
        guard state == .paused else { return }
        state = .recording
        q.async { self.pausedQ = false; self.needsResync = true }
    }

    func stop() {
        guard state == .recording || state == .paused else { return }
        state = .saving
        q.async {
            self.wantRecording = false
            guard let w = self.writer, w.status == .writing else {
                self.writer = nil
                DispatchQueue.main.async { self.finish(saved: nil, error: "Nothing was recorded.") }
                return
            }
            self.videoIn?.markAsFinished()
            self.audioIn?.markAsFinished()
            w.finishWriting {
                let ok = w.status == .completed
                let message = w.error?.localizedDescription ?? "unknown error"
                self.q.async { self.writer = nil; self.videoIn = nil; self.audioIn = nil }
                DispatchQueue.main.async {
                    self.finish(saved: ok ? w.outputURL : nil, error: ok ? nil : "The video could not be saved: \(message)")
                }
            }
        }
    }

    private func finish(saved: URL?, error: String?) {
        state = .idle
        if let saved { lastSaved = saved; onSaved?(saved) }
        if let error { onError?(error) }
        stopSessionIfIdle()
        let f = onFinish
        onFinish = nil
        f?()
    }

    // MARK: Samples (capture queue)

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        let isVideo = output === videoOut
        if !isVideo { audioFormat = CMSampleBufferGetFormatDescription(sb) }
        guard wantRecording, !pausedQ else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)

        if isVideo {
            if writer == nil {
                guard makeWriter(for: sb) else {
                    wantRecording = false
                    DispatchQueue.main.async { self.finish(saved: nil, error: "The recording could not start.") }
                    return
                }
                writer?.startSession(atSourceTime: pts)
                startPTS = pts
            }
            if needsResync {
                // Close the gap left by the pause, keeping one frame of spacing
                if lastVideoPTS.isValid {
                    let gap = pts - lastVideoPTS - CMTime(value: 1, timescale: 30)
                    if gap > .zero { offset = offset + gap }
                }
                needsResync = false
            }
            lastVideoPTS = pts
            guard let w = writer, w.status == .writing, let input = videoIn, input.isReadyForMoreMediaData,
                  let shifted = Recorder.shift(sb, by: offset) else { return }
            if input.append(shifted) {
                setSeconds((pts - offset - startPTS).seconds)
                if !startedNotified {
                    startedNotified = true
                    DispatchQueue.main.async { self.onStarted?() }
                }
            }
        } else {
            guard !needsResync, let w = writer, w.status == .writing, let input = audioIn, input.isReadyForMoreMediaData,
                  let shifted = Recorder.shift(sb, by: offset),
                  CMSampleBufferGetPresentationTimeStamp(shifted) >= startPTS else { return }
            input.append(shifted)
        }
    }

    private func makeWriter(for sb: CMSampleBuffer) -> Bool {
        guard let url, let fd = CMSampleBufferGetFormatDescription(sb) else { return false }
        let dims = CMVideoFormatDescriptionGetDimensions(fd)
        try? FileManager.default.removeItem(at: url)
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        w.shouldOptimizeForNetworkUse = true

        // About 16 Mbit/s at 1080p30: well above streaming quality
        let bitrate = Int(Double(dims.width) * Double(dims.height) * 30 * 0.26)
        var video: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(dims.width),
            AVVideoHeightKey: Int(dims.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoExpectedSourceFrameRateKey: 30,
            ],
        ]
        if !w.canApply(outputSettings: video, forMediaType: .video) {
            video.removeValue(forKey: AVVideoCompressionPropertiesKey)
        }
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: video)
        v.expectsMediaDataInRealTime = true
        guard w.canAdd(v) else { return false }
        w.add(v)

        audioIn = nil
        if hasAudio {
            var channels = 1
            var rate = 48_000.0
            if let af = audioFormat, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(af)?.pointee {
                channels = min(2, max(1, Int(asbd.mChannelsPerFrame)))
                rate = asbd.mSampleRate == 44_100 ? 44_100 : 48_000
            }
            let audio: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: channels,
                AVSampleRateKey: rate,
                AVEncoderBitRateKey: channels == 1 ? 128_000 : 192_000,
            ]
            if w.canApply(outputSettings: audio, forMediaType: .audio) {
                let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audio)
                a.expectsMediaDataInRealTime = true
                if w.canAdd(a) { w.add(a); audioIn = a }
            }
        }
        guard w.startWriting() else { return false }
        writer = w
        videoIn = v
        return true
    }

    private static func shift(_ sb: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        if offset == .zero { return sb }
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count)
        for i in 0..<count {
            timing[i].presentationTimeStamp = timing[i].presentationTimeStamp - offset
            if timing[i].decodeTimeStamp.isValid { timing[i].decodeTimeStamp = timing[i].decodeTimeStamp - offset }
        }
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sb, sampleTimingEntryCount: count,
                                              sampleTimingArray: &timing, sampleBufferOut: &out)
        return out
    }
}

// MARK: - Record bar (bottom-left of the prompter)

final class RecordBar: NSView {
    let recordButton = NSButton()
    let pauseButton = NSButton()
    let label = NSTextField(labelWithString: "")

    init(target: AnyObject, record: Selector, pause: Selector) {
        super.init(frame: NSRect(x: 10, y: 10, width: 40, height: 30))
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 0.9).cgColor
        layer?.cornerRadius = 8
        autoresizingMask = [.maxXMargin, .maxYMargin]
        for (b, sel) in [(recordButton, record), (pauseButton, pause)] {
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.target = target
            b.action = sel
            b.frame.size = NSSize(width: 24, height: 24)
            addSubview(b)
        }
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 17, weight: .medium))
    }

    func update(state: Recorder.State, countingDown: Bool, seconds: Double) {
        let red = NSColor(calibratedRed: 1, green: 0.27, blue: 0.27, alpha: 1)
        let t = Int(seconds)
        let time = String(format: "%d:%02d", t / 60, t % 60)
        var showPause = false
        switch state {
        case .idle:
            recordButton.image = symbol("record.circle"); recordButton.contentTintColor = red
            recordButton.toolTip = "Record (R)"
            label.stringValue = ""
        case .arming:
            recordButton.image = symbol("xmark.circle"); recordButton.contentTintColor = .lightGray
            recordButton.toolTip = "Cancel (Esc)"
            label.stringValue = countingDown ? "get ready" : "starting camera…"; label.textColor = .lightGray
        case .recording:
            recordButton.image = symbol("stop.circle.fill"); recordButton.contentTintColor = red
            recordButton.toolTip = "Stop and save (R)"
            pauseButton.image = symbol("pause.circle"); pauseButton.toolTip = "Pause (P)"; showPause = true
            label.stringValue = "● REC \(time)"; label.textColor = red
        case .paused:
            recordButton.image = symbol("stop.circle.fill"); recordButton.contentTintColor = red
            recordButton.toolTip = "Stop and save (R)"
            pauseButton.image = symbol("play.circle"); pauseButton.toolTip = "Resume (P)"; showPause = true
            label.stringValue = "❚❚ \(time)"; label.textColor = NSColor(calibratedRed: 1, green: 0.8, blue: 0.32, alpha: 1)
        case .saving:
            recordButton.image = symbol("arrow.down.circle"); recordButton.contentTintColor = .lightGray
            label.stringValue = "saving…"; label.textColor = .lightGray
        }
        recordButton.isEnabled = state != .saving
        pauseButton.contentTintColor = .white
        pauseButton.isHidden = !showPause

        // Layout
        var x: CGFloat = 4
        recordButton.frame.origin = NSPoint(x: x, y: 3); x += 26
        if showPause { pauseButton.frame.origin = NSPoint(x: x, y: 3); x += 26 }
        label.sizeToFit()
        if !label.stringValue.isEmpty {
            label.frame.origin = NSPoint(x: x + 2, y: (30 - label.frame.height) / 2)
            x += label.frame.width + 10
        } else {
            x += 4
        }
        setFrameSize(NSSize(width: x, height: 30))
    }
}

// MARK: - Countdown

final class CountdownView: NSView {
    private let label = NSTextField(labelWithString: "")
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 110, height: 110))
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.88).cgColor
        layer?.cornerRadius = 22
        label.font = .systemFont(ofSize: 64, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        addSubview(label)
        isHidden = true
        autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ text: String) {
        label.stringValue = text
        label.sizeToFit()
        label.frame.origin = NSPoint(x: (bounds.width - label.frame.width) / 2, y: (bounds.height - label.frame.height) / 2)
        if let sv = superview { setFrameOrigin(NSPoint(x: (sv.bounds.width - 110) / 2, y: (sv.bounds.height - 110) / 2)) }
        isHidden = false
    }
    func hide() { isHidden = true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Camera preview window

final class PreviewPanel: NSPanel, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let previewLayer: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 384, height: 216),
                   styleMask: [.titled, .closable, .resizable, .utilityWindow],
                   backing: .buffered, defer: false)
        title = "Camera"
        level = .statusBar
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentAspectRatio = NSSize(width: 16, height: 9)
        sharingType = .none
        delegate = self
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.backgroundColor = NSColor.black.cgColor
        let v = NSView()
        v.layer = previewLayer
        v.wantsLayer = true
        contentView = v
    }

    /// Like a mirror, as in Photo Booth. The recorded file is not mirrored.
    func mirror() {
        if let c = previewLayer.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}
