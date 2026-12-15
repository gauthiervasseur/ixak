// Їжак (the hedgehog) — a teleprompter that sits right under the Mac's camera.
// Loads a Markdown file, scrolls it with the trackpad or automatically,
// Space starts/stops the automatic scrolling.

import AppKit
import AVFoundation
import Carbon.HIToolbox
import QuartzCore
import UniformTypeIdentifiers

// MARK: - Preferences

enum Prefs {
    private static let d = UserDefaults.standard

    static var speed: Double {
        get { d.object(forKey: "speed") as? Double ?? 40 }
        set { d.set(newValue, forKey: "speed") }
    }
    static var fontSize: Double {
        get { d.object(forKey: "fontSize") as? Double ?? 32 }
        set { d.set(newValue, forKey: "fontSize") }
    }
    static var centered: Bool {
        get { d.bool(forKey: "centered") }
        set { d.set(newValue, forKey: "centered") }
    }
    static var hiddenFromCapture: Bool {
        get { d.object(forKey: "hiddenFromCapture") as? Bool ?? true }
        set { d.set(newValue, forKey: "hiddenFromCapture") }
    }
    static var opacity: Double {
        get { d.object(forKey: "opacity") as? Double ?? 0.92 }
        set { d.set(newValue, forKey: "opacity") }
    }
    static var cameraID: String? {
        get { d.string(forKey: "cameraID") }
        set { d.set(newValue, forKey: "cameraID") }
    }
    static var micID: String? {
        get { d.string(forKey: "micID") }
        set { d.set(newValue, forKey: "micID") }
    }
    static var countdown: Bool {
        get { d.object(forKey: "countdown") as? Bool ?? true }
        set { d.set(newValue, forKey: "countdown") }
    }
    static var scrollWithRecording: Bool {
        get { d.object(forKey: "scrollWithRecording") as? Bool ?? true }
        set { d.set(newValue, forKey: "scrollWithRecording") }
    }
    static var lastFile: String? {
        get { d.string(forKey: "lastFile") }
        set { d.set(newValue, forKey: "lastFile") }
    }
}

// MARK: - Markdown → attributed text

struct MarkdownRenderer {
    let size: CGFloat
    let centered: Bool

    let textColor = NSColor(white: 0.97, alpha: 1)
    let dimColor = NSColor(white: 0.62, alpha: 1)
    let accentColor = NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.32, alpha: 1)

    func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false, mono: Bool = false) -> NSFont {
        var f = mono
            ? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
            : NSFont.systemFont(ofSize: size, weight: bold ? .bold : .medium)
        if italic {
            let desc = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.italic))
            f = NSFont(descriptor: desc, size: size) ?? f
        }
        return f
    }

    func paragraph(indent: CGFloat = 0, before: CGFloat = 0, align: NSTextAlignment? = nil) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = align ?? (centered ? .center : .natural)
        p.lineHeightMultiple = 1.12
        p.paragraphSpacingBefore = before
        p.headIndent = indent
        return p
    }

    func render(_ source: String) -> NSAttributedString {
        var src = source.replacingOccurrences(of: "\r\n", with: "\n")
        src = src.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        var lines = src.components(separatedBy: "\n")

        // YAML front matter
        if lines.count > 2, lines[0].trimmingCharacters(in: .whitespaces) == "---", lines[1].contains(":"),
           let end = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "---" }) {
            lines.removeSubrange(0...end)
        }

        let out = NSMutableAttributedString()
        var inCode = false
        var blankBefore = false

        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)

            if t.hasPrefix("```") || t.hasPrefix("~~~") { inCode.toggle(); continue }
            if inCode {
                out.append(NSAttributedString(string: line + "\n", attributes: [
                    .font: font(size * 0.8, mono: true), .foregroundColor: dimColor,
                    .paragraphStyle: paragraph(align: .natural)]))
                continue
            }
            if t.isEmpty { blankBefore = out.length > 0; continue }

            let gap: CGFloat = blankBefore ? size * 0.7 : 0
            blankBefore = false

            // Heading
            if let m = t.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                let level = t[m].filter { $0 == "#" }.count
                let scale: [CGFloat] = [1.45, 1.25, 1.12, 1.05, 1, 1]
                out.append(inline(String(t[m.upperBound...]), size: size * scale[level - 1],
                                  color: accentColor, bold: true,
                                  para: paragraph(before: gap + size * 0.3)))
                continue
            }
            // Horizontal rule
            if t.range(of: "^((\\*\\s*){3,}|(-\\s*){3,}|(_\\s*){3,})$", options: .regularExpression) != nil {
                out.append(NSAttributedString(string: "·  ·  ·\n", attributes: [
                    .font: font(size * 0.8), .foregroundColor: dimColor,
                    .paragraphStyle: paragraph(before: gap + size * 0.3, align: .center)]))
                continue
            }
            // Block quote: shown dimmed and italic (handy for stage directions)
            if t.hasPrefix(">") {
                let body = String(t.drop(while: { $0 == ">" || $0 == " " }))
                out.append(inline(body, size: size * 0.85, color: dimColor, italic: true,
                                  para: paragraph(before: gap)))
                continue
            }
            // Bulleted / numbered list
            var marker: String?
            var body = t
            if let m = t.range(of: "^[-*+]\\s+", options: .regularExpression) {
                marker = "•  "; body = String(t[m.upperBound...])
            } else if let m = t.range(of: "^\\d+[.)]\\s+", options: .regularExpression) {
                marker = t[m].trimmingCharacters(in: .whitespaces) + "  "; body = String(t[m.upperBound...])
            }
            if let marker {
                let markerAttrs: [NSAttributedString.Key: Any] = [.font: font(size), .foregroundColor: accentColor]
                let indent = (marker as NSString).size(withAttributes: markerAttrs).width
                let p = paragraph(indent: indent, before: gap)
                let s = NSMutableAttributedString(string: marker, attributes: markerAttrs.merging([.paragraphStyle: p]) { $1 })
                s.append(inline(body, size: size, color: textColor, para: p))
                out.append(s)
                continue
            }
            out.append(inline(t, size: size, color: textColor, para: paragraph(before: gap)))
        }
        return out
    }

    /// One line of text with inline Markdown (bold, italic, code, strikethrough, links).
    func inline(_ s: String, size: CGFloat, color: NSColor, bold: Bool = false, italic: Bool = false,
                para: NSParagraphStyle) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let a = try? AttributedString(markdown: s, options: opts) {
            for run in a.runs {
                let piece = String(a[run.range].characters)
                let intent = run.inlinePresentationIntent ?? []
                let isCode = intent.contains(.code)
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: font(isCode ? size * 0.9 : size,
                                bold: bold || intent.contains(.stronglyEmphasized),
                                italic: italic || intent.contains(.emphasized),
                                mono: isCode),
                    .foregroundColor: color,
                    .paragraphStyle: para,
                ]
                if intent.contains(.strikethrough) {
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                    attrs[.foregroundColor] = dimColor
                }
                out.append(NSAttributedString(string: piece, attributes: attrs))
            }
        } else {
            out.append(NSAttributedString(string: s, attributes: [
                .font: font(size, bold: bold, italic: italic), .foregroundColor: color, .paragraphStyle: para]))
        }
        out.append(NSAttributedString(string: "\n", attributes: [.font: font(size), .paragraphStyle: para]))
        return out
    }
}

// MARK: - Views

final class PrompterWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    // Allow the window to sit right at the top of the screen, next to the notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class PromptTextView: NSTextView {
    var onFileDrop: ((URL) -> Void)?

    // Dragging anywhere on the text moves the window.
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }

    private func droppedFile(_ info: NSDraggingInfo) -> URL? {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                            options: [.urlReadingFileURLsOnly: true])?.first as? URL
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { droppedFile(sender) != nil ? .copy : [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { droppedFile(sender) != nil ? .copy : [] }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { droppedFile(sender) != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedFile(sender) else { return false }
        onFileDrop?(url)
        return true
    }
}

/// Gradient that fades the text out at the top or bottom edge. Lets clicks through.
final class FadeView: NSView {
    private let gradient = CAGradientLayer()
    init(atTop: Bool) {
        super.init(frame: .zero)
        layer = gradient
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0.5, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        self.atTop = atTop
        setOpacity(Prefs.opacity)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var atTop = true
    func setOpacity(_ a: Double) {
        let solid = NSColor(white: 0, alpha: a).cgColor
        let clear = NSColor(white: 0, alpha: 0).cgColor
        gradient.colors = atTop ? [solid, clear] : [clear, solid]
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Small status badge (speed, play/pause, text size).
final class HUDView: NSView {
    private let label = NSTextField(labelWithString: "")
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.18, alpha: 0.9).cgColor
        layer?.cornerRadius = 7
        label.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        label.textColor = NSColor(white: 0.88, alpha: 1)
        addSubview(label)
        alphaValue = 0
    }
    required init?(coder: NSCoder) { fatalError() }
    func setText(_ s: String) {
        label.stringValue = s
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 16, height: label.frame.height + 8)
        label.setFrameOrigin(NSPoint(x: 8, y: 4))
        guard let sv = superview else { return }
        frame = NSRect(x: sv.bounds.width - size.width - 10, y: 10, width: size.width, height: size.height)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Controller

final class PrompterController: NSObject, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate {
    let window: PrompterWindow
    let scrollView = NSScrollView()
    let textView = PromptTextView(usingTextLayoutManager: false)
    let topFade = FadeView(atTop: true)
    let bottomFade = FadeView(atTop: false)
    let hud = HUDView()
    let recorder = Recorder()
    private(set) lazy var recordBar = RecordBar(target: self, record: #selector(toggleRecording(_:)),
                                                pause: #selector(togglePauseRecording(_:)))
    let countdown = CountdownView()
    private var previewPanel: PreviewPanel?
    private var countdownTimer: Timer?
    private var recordClock: Timer?

    private var timer: Timer?
    private var watchTimer: Timer?
    private var keyMonitor: Any?
    private var exactY: CGFloat = 0
    private var lastTick: CFTimeInterval = 0
    private var hudHide: DispatchWorkItem?

    private(set) var fileURL: URL?
    private var fileDate: Date?
    private var source = ""

    var playing: Bool { timer != nil }

    override init() {
        window = PrompterWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 210),
                                styleMask: [.titled, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        super.init()
        configureWindow()
        configureViews()
        installKeyMonitor()
        configureRecorder()
        watchTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkFileChanged() }
    }

    // MARK: Setup

    private func configureWindow() {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(b)?.isHidden = true
        }
        window.isMovableByWindowBackground = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = NSColor(white: 0, alpha: Prefs.opacity)
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 260, height: 100)
        window.hasShadow = true
        window.delegate = self
        window.sharingType = Prefs.hiddenFromCapture ? .none : .readOnly
        window.title = "Їжак"
        if !window.setFrameUsingName("IxakWindow") { snapBelowCamera(nil) }
        window.setFrameAutosaveName("IxakWindow")
    }

    private func configureViews() {
        guard let content = window.contentView else { return }

        scrollView.frame = content.bounds
        scrollView.autoresizingMask = [.width, .height]
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        content.addSubview(scrollView)

        textView.frame = NSRect(origin: .zero, size: scrollView.contentSize)
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 26, height: 12)
        textView.registerForDraggedTypes([.fileURL])
        textView.onFileDrop = { [weak self] url in self?.load(url) }
        scrollView.documentView = textView

        let b = content.bounds
        topFade.frame = NSRect(x: 0, y: b.height - 16, width: b.width, height: 16)
        topFade.autoresizingMask = [.width, .minYMargin]
        bottomFade.frame = NSRect(x: 0, y: 0, width: b.width, height: 64)
        bottomFade.autoresizingMask = [.width, .maxYMargin]
        content.addSubview(topFade)
        content.addSubview(bottomFade)
        content.addSubview(hud)
        content.addSubview(recordBar)
        content.addSubview(countdown)
        updateRecordBar()
        updateInsets()
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            if !e.modifierFlags.intersection([.command, .control, .option]).isEmpty { return e }
            let shift = e.modifierFlags.contains(.shift)
            switch e.keyCode {
            case 49: self.togglePlay(nil)                         // Space
            case 126: self.adjustSpeed(shift ? 1 : 5)             // ↑
            case 125: self.adjustSpeed(shift ? -1 : -5)           // ↓
            case 115: self.backToTop(nil)                         // Home
            case 121, 124: self.nudge(pages: 0.6)                 // Page Down, → (presentation clickers)
            case 116, 123: self.nudge(pages: -0.6)                // Page Up, ←
            case 15: self.toggleRecording(nil)                     // R (same key on any layout)
            case 35: self.togglePauseRecording(nil)                // P
            case 53:                                               // Esc cancels the countdown
                guard self.recorder.state == .arming else { return e }
                self.cancelCountdown()
            default:
                switch e.charactersIgnoringModifiers {
                case "=", "+": self.biggerText(nil)
                case "-", "_": self.smallerText(nil)
                default: return e
                }
            }
            return nil
        }
    }

    func show() { window.makeKeyAndOrderFront(nil) }

    // MARK: Loading

    func load(_ url: URL) {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else {
            let a = NSAlert()
            a.messageText = "Could not open \(url.lastPathComponent)"
            a.informativeText = "The file must be a UTF-8 text or Markdown file."
            a.runModal()
            return
        }
        pause()
        fileURL = url
        fileDate = modificationDate(url)
        source = s
        Prefs.lastFile = url.path
        window.title = url.lastPathComponent
        render(keepPosition: false)
        flashHUD("\(url.lastPathComponent)")
    }

    func showWelcome() {
        source = """
        # Їжак

        Drop a **Markdown file** here, or press **⌘O** to open one.

        - **Space** starts and stops the scrolling
        - **↑ / ↓** change the speed (hold Shift for fine steps)
        - **Two fingers** on the trackpad scroll by hand
        - **+ / −** change the text size
        - **Home** goes back to the top
        - **Page Down / Page Up** jump (works with presentation clickers)
        - **⌘0** puts the prompter back under the camera
        - **R** records your camera in 1080p, **P** pauses, **R** again stops and saves
        - From any app: **⌃⌥R** record / stop, **⌃⌥P** pause, **⌃⌥S** scroll

        > Drag the text to move the window, drag its edges to resize it.

        The file reloads by itself when you save it in your editor.
        """
        render(keepPosition: false)
    }

    private func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func checkFileChanged() {
        guard let url = fileURL, let d = modificationDate(url), d != fileDate,
              let s = try? String(contentsOf: url, encoding: .utf8) else { return }
        fileDate = d
        source = s
        render(keepPosition: true)
        flashHUD("Reloaded")
    }

    private func render(keepPosition: Bool) {
        let clip = scrollView.contentView
        let fraction = clip.bounds.origin.y / max(textView.frame.height, 1)
        let r = MarkdownRenderer(size: CGFloat(Prefs.fontSize), centered: Prefs.centered)
        textView.textStorage?.setAttributedString(r.render(source))
        if let lm = textView.layoutManager, let tc = textView.textContainer { lm.ensureLayout(for: tc) }
        textView.sizeToFit()
        updateInsets()
        let y = keepPosition ? min(fraction * textView.frame.height, maxScrollY()) : 0
        scroll(to: y)
    }

    // MARK: Scrolling

    /// Lets the last line scroll all the way up to the top of the window.
    private func updateInsets() {
        let bottom = max(0, scrollView.bounds.height - CGFloat(Prefs.fontSize) * 2.2)
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0)
    }

    private func maxScrollY() -> CGFloat {
        max(0, textView.frame.height - scrollView.contentView.bounds.height + scrollView.contentInsets.bottom)
    }

    private func scroll(to y: CGFloat) {
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clip)
        exactY = y
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTick, 0.1)
        lastTick = now
        let current = scrollView.contentView.bounds.origin.y
        if abs(current - exactY) > 1.5 { exactY = current }   // the trackpad moved the text: follow it
        var y = exactY + CGFloat(Prefs.speed * dt)
        let maxY = maxScrollY()
        if y >= maxY { y = maxY; scroll(to: y); pause(); return }
        scroll(to: y)
    }

    func play() {
        guard timer == nil else { return }
        exactY = scrollView.contentView.bounds.origin.y
        if exactY >= maxScrollY() - 1 { scroll(to: 0) }       // at the end: start over
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        flashHUD(status)
    }

    func pause() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        flashHUD(status)
    }

    private func nudge(pages: CGFloat) {
        let clip = scrollView.contentView
        let y = min(max(0, clip.bounds.origin.y + clip.bounds.height * pages), maxScrollY())
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: y))
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.scrollView.reflectScrolledClipView(clip)
            self.exactY = clip.bounds.origin.y
        })
    }

    private func adjustSpeed(_ delta: Double) {
        Prefs.speed = min(400, max(2, Prefs.speed + delta))
        flashHUD(status)
    }

    // MARK: HUD

    private var status: String {
        "\(playing ? "▶︎" : "❚❚")  speed \(Int(Prefs.speed))"
    }

    private func flashHUD(_ text: String, for seconds: Double = 1.6) {
        hud.setText(text)
        hudHide?.cancel()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; hud.animator().alphaValue = 1 }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.6; self.hud.animator().alphaValue = 0 }
        }
        hudHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: Recording

    private func configureRecorder() {
        recorder.onStateChange = { [weak self] in self?.recordingStateChanged() }
        recorder.onStarted = { [weak self] in
            if Prefs.scrollWithRecording { self?.play() }
        }
        recorder.onSaved = { [weak self] url in self?.flashHUD("saved  \(url.lastPathComponent)", for: 4) }
        recorder.onError = { [weak self] message in self?.showRecordingProblem(message) }
    }

    private func recordingStateChanged() {
        updateRecordBar()
        let live = recorder.state == .recording || recorder.state == .paused
        if live, recordClock == nil {
            let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateRecordBar() }
            RunLoop.main.add(t, forMode: .common)
            recordClock = t
        } else if !live {
            recordClock?.invalidate()
            recordClock = nil
        }
    }

    private func updateRecordBar() {
        recordBar.update(state: recorder.state, countingDown: countdownTimer != nil, seconds: recorder.seconds)
    }

    @objc func toggleRecording(_ sender: Any?) {
        switch recorder.state {
        case .idle: beginRecording()
        case .arming: cancelCountdown()
        case .recording, .paused:
            recorder.stop()
            pause()
        case .saving: break
        }
    }

    @objc func togglePauseRecording(_ sender: Any?) {
        switch recorder.state {
        case .recording:
            recorder.pause()
            pause()
        case .paused:
            recorder.resume()
            if Prefs.scrollWithRecording { play() }
        default: break
        }
    }

    private func beginRecording() {
        recorder.arm()
        recorder.ensureSession { [weak self] ok, message in
            guard let self, self.recorder.state == .arming else { return }
            guard ok else {
                self.recorder.cancelArm()
                self.showRecordingProblem(message ?? "The camera could not start.")
                return
            }
            if let message { self.flashHUD(message, for: 4) }
            self.runCountdown(Prefs.countdown ? 3 : 0) { [weak self] in
                guard let self, self.recorder.state == .arming else { return }
                self.recorder.start(to: self.nextRecordingURL())
            }
        }
    }

    private func runCountdown(_ from: Int, then: @escaping () -> Void) {
        guard from > 0 else { then(); return }
        var n = from
        countdown.show("\(n)")
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            n -= 1
            if n > 0 { self.countdown.show("\(n)"); return }
            t.invalidate()
            self.countdownTimer = nil
            self.countdown.hide()
            then()
        }
        RunLoop.main.add(t, forMode: .common)
        countdownTimer = t
        updateRecordBar()
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdown.hide()
        recorder.cancelArm()
        flashHUD("recording cancelled")
    }

    private func nextRecordingURL() -> URL {
        let dir = recordingsFolder()
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = fileURL?.deletingPathExtension().lastPathComponent ?? "Їжак"
        return dir.appendingPathComponent("\(base) \(f.string(from: Date())).mp4")
    }

    private func recordingsFolder() -> URL {
        let dir = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Їжак", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func showRecordingProblem(_ message: String) {
        let a = NSAlert()
        a.messageText = "Recording"
        a.informativeText = message
        a.addButton(withTitle: "OK")
        let privacy = message.contains("Privacy")
        if privacy { a.addButton(withTitle: "Open Privacy Settings") }
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertSecondButtonReturn, privacy,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func toggleCameraPreview(_ sender: Any?) {
        if let p = previewPanel, p.isVisible { p.close(); return }
        recorder.ensureSession { [weak self] ok, message in
            guard let self else { return }
            guard ok else { self.showRecordingProblem(message ?? "The camera could not start."); return }
            self.recorder.previewOpen = true
            let p = self.previewPanel ?? PreviewPanel(session: self.recorder.session)
            p.onClose = { [weak self] in
                self?.recorder.previewOpen = false
                self?.recorder.stopSessionIfIdle()
            }
            if self.previewPanel == nil {
                self.previewPanel = p
                if !p.setFrameUsingName("IxakPreview") {
                    let f = self.window.frame
                    p.setFrameTopLeftPoint(NSPoint(x: f.midX - p.frame.width / 2, y: f.minY - 12))
                }
                p.setFrameAutosaveName("IxakPreview")
            }
            p.mirror()
            p.orderFront(nil)
        }
    }

    @objc func toggleCountdown(_ sender: Any?) { Prefs.countdown.toggle() }
    @objc func toggleScrollWithRecording(_ sender: Any?) { Prefs.scrollWithRecording.toggle() }

    @objc func showLastRecording(_ sender: Any?) {
        if let url = recorder.lastSaved { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    @objc func openRecordingsFolder(_ sender: Any?) { NSWorkspace.shared.open(recordingsFolder()) }

    /// A submenu listing cameras or microphones, refreshed each time it opens.
    func deviceMenu(audio: Bool) -> NSMenu {
        let m = NSMenu(title: audio ? "Microphone" : "Camera")
        m.identifier = NSUserInterfaceItemIdentifier(audio ? "mics" : "cameras")
        m.delegate = self
        return m
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let kind = menu.identifier?.rawValue, kind == "mics" || kind == "cameras" else { return }
        let audio = kind == "mics"
        menu.removeAllItems()
        let devices = audio ? Recorder.microphones() : Recorder.cameras()
        let current = (audio ? Recorder.microphone() : Recorder.camera())?.uniqueID
        for d in devices {
            let i = NSMenuItem(title: d.localizedName, action: #selector(selectDevice(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = (audio ? "a:" : "v:") + d.uniqueID
            i.state = d.uniqueID == current ? .on : .off
            menu.addItem(i)
        }
        if devices.isEmpty {
            let i = NSMenuItem(title: audio ? "No microphone found" : "No camera found", action: nil, keyEquivalent: "")
            i.isEnabled = false
            menu.addItem(i)
        }
    }

    @objc func selectDevice(_ sender: NSMenuItem) {
        guard let tag = sender.representedObject as? String else { return }
        let id = String(tag.dropFirst(2))
        if tag.hasPrefix("a:") { Prefs.micID = id } else { Prefs.cameraID = id }
        recorder.reconfigure()
        flashHUD(sender.title)
    }

    // MARK: Menu actions

    @objc func openDocument(_ sender: Any?) {
        let p = NSOpenPanel()
        var types: [UTType] = [.plainText, .text]
        for ext in ["md", "markdown", "mdown", "txt"] { if let t = UTType(filenameExtension: ext) { types.append(t) } }
        p.allowedContentTypes = types
        p.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let url = p.url { load(url) }
    }

    @objc func reload(_ sender: Any?) {
        guard let url = fileURL, let s = try? String(contentsOf: url, encoding: .utf8) else { return }
        source = s
        fileDate = modificationDate(url)
        render(keepPosition: true)
        flashHUD("Reloaded")
    }

    @objc func togglePlay(_ sender: Any?) { playing ? pause() : play() }
    @objc func faster(_ sender: Any?) { adjustSpeed(5) }
    @objc func slower(_ sender: Any?) { adjustSpeed(-5) }

    @objc func backToTop(_ sender: Any?) {
        pause()
        scroll(to: 0)
    }

    @objc func biggerText(_ sender: Any?) { setFontSize(Prefs.fontSize + 2) }
    @objc func smallerText(_ sender: Any?) { setFontSize(Prefs.fontSize - 2) }

    private func setFontSize(_ s: Double) {
        Prefs.fontSize = min(96, max(14, s))
        render(keepPosition: true)
        flashHUD("text \(Int(Prefs.fontSize)) pt")
    }

    @objc func toggleCentered(_ sender: Any?) {
        Prefs.centered.toggle()
        render(keepPosition: true)
    }

    @objc func moreOpaque(_ sender: Any?) { setOpacity(Prefs.opacity + 0.08) }
    @objc func lessOpaque(_ sender: Any?) { setOpacity(Prefs.opacity - 0.08) }

    private func setOpacity(_ a: Double) {
        Prefs.opacity = min(1, max(0.3, a))
        window.backgroundColor = NSColor(white: 0, alpha: Prefs.opacity)
        topFade.setOpacity(Prefs.opacity)
        bottomFade.setOpacity(Prefs.opacity)
        flashHUD("background \(Int(Prefs.opacity * 100))%")
    }

    @objc func toggleCaptureHiding(_ sender: Any?) {
        Prefs.hiddenFromCapture.toggle()
        window.sharingType = Prefs.hiddenFromCapture ? .none : .readOnly
    }

    /// Centers the window right under the camera: below the notch if there is one,
    /// otherwise at the very top of the built-in screen.
    @objc func snapBelowCamera(_ sender: Any?) {
        func isBuiltIn(_ s: NSScreen) -> Bool {
            guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0
        }
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? screens.first(where: isBuiltIn) ?? NSScreen.main else { return }
        let f = screen.frame
        let size = window.frame.size
        let top = f.maxY - screen.safeAreaInsets.top
        window.setFrame(NSRect(x: f.midX - size.width / 2, y: top - size.height,
                               width: size.width, height: size.height), display: true)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(togglePlay(_:)): item.title = playing ? "Pause" : "Play"
        case #selector(toggleCentered(_:)): item.state = Prefs.centered ? .on : .off
        case #selector(toggleCaptureHiding(_:)): item.state = Prefs.hiddenFromCapture ? .on : .off
        case #selector(reload(_:)): return fileURL != nil
        case #selector(toggleRecording(_:)):
            switch recorder.state {
            case .idle: item.title = "Start Recording"
            case .arming: item.title = "Cancel Recording"
            case .recording, .paused: item.title = "Stop and Save Recording"
            case .saving: item.title = "Saving…"; return false
            }
        case #selector(togglePauseRecording(_:)):
            item.title = recorder.state == .paused ? "Resume Recording" : "Pause Recording"
            return recorder.state == .recording || recorder.state == .paused
        case #selector(toggleCameraPreview(_:)): item.state = previewPanel?.isVisible == true ? .on : .off
        case #selector(toggleCountdown(_:)): item.state = Prefs.countdown ? .on : .off
        case #selector(toggleScrollWithRecording(_:)): item.state = Prefs.scrollWithRecording ? .on : .off
        case #selector(showLastRecording(_:)): return recorder.lastSaved != nil
        case #selector(selectDevice(_:)): return recorder.state == .idle
        default: break
        }
        return true
    }

    // MARK: NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        updateInsets()
        if let h = hud.superview?.bounds.width, hud.alphaValue > 0 { hud.setFrameOrigin(NSPoint(x: h - hud.frame.width - 10, y: 10)) }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: PrompterController?
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let c = PrompterController()
        controller = c
        NSApp.mainMenu = buildMenu(target: c)
        c.show()

        // From any app: ⌃⌥R record/stop, ⌃⌥P pause/resume, ⌃⌥S scroll
        let ctrlOpt = controlKey | optionKey
        HotKeys.register(keyCode: kVK_ANSI_R, modifiers: ctrlOpt) { [weak c] in c?.toggleRecording(nil) }
        HotKeys.register(keyCode: kVK_ANSI_P, modifiers: ctrlOpt) { [weak c] in c?.togglePauseRecording(nil) }
        HotKeys.register(keyCode: kVK_ANSI_S, modifiers: ctrlOpt) { [weak c] in c?.togglePlay(nil) }

        let arg = CommandLine.arguments.dropFirst().first {
            ["md", "markdown", "mdown", "txt"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
        }
        if let url = pendingURLs.last {
            c.load(url)
        } else if let arg {
            c.load(URL(fileURLWithPath: arg))
        } else if let p = Prefs.lastFile, FileManager.default.fileExists(atPath: p) {
            c.load(URL(fileURLWithPath: p))
        } else {
            c.showWelcome()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let c = controller, let url = urls.last { c.load(url) } else { pendingURLs += urls }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting during a take saves it first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let r = controller?.recorder, [.recording, .paused, .saving].contains(r.state) else { return .terminateNow }
        r.onFinish = { NSApp.reply(toApplicationShouldTerminate: true) }
        if r.state != .saving { r.stop() }
        return .terminateLater
    }

    private func buildMenu(target: PrompterController) -> NSMenu {
        let main = NSMenu()

        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem()
            let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }
            holder.submenu = m
            main.addItem(holder)
        }
        func item(_ title: String, _ action: Selector, _ key: String = "",
                  _ mods: NSEvent.ModifierFlags = [.command], to t: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = t ?? target
            return i
        }
        let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        let down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        let home = String(Character(UnicodeScalar(NSHomeFunctionKey)!))

        submenu("Їжак", [
            item("About Їжак", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), to: NSApp),
            .separator(),
            item("Hide Їжак", #selector(NSApplication.hide(_:)), "h", to: NSApp),
            item("Quit Їжак", #selector(NSApplication.terminate(_:)), "q", to: NSApp),
        ])
        submenu("File", [
            item("Open…", #selector(PrompterController.openDocument(_:)), "o"),
            item("Reload", #selector(PrompterController.reload(_:)), "r"),
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w", to: target.window),
        ])
        submenu("Prompt", [
            item("Play", #selector(PrompterController.togglePlay(_:)), " ", []),
            item("Faster", #selector(PrompterController.faster(_:)), up, []),
            item("Slower", #selector(PrompterController.slower(_:)), down, []),
            item("Back to Top", #selector(PrompterController.backToTop(_:)), home, []),
        ])
        let cameraItem = NSMenuItem(title: "Camera", action: nil, keyEquivalent: "")
        cameraItem.submenu = target.deviceMenu(audio: false)
        let micItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        micItem.submenu = target.deviceMenu(audio: true)
        let hint = NSMenuItem(title: "From any app: ⌃⌥R record · ⌃⌥P pause · ⌃⌥S scroll", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        submenu("Record", [
            item("Start Recording", #selector(PrompterController.toggleRecording(_:)), "r", []),
            item("Pause Recording", #selector(PrompterController.togglePauseRecording(_:)), "p", []),
            .separator(),
            cameraItem,
            micItem,
            item("Camera Preview", #selector(PrompterController.toggleCameraPreview(_:)), "p"),
            .separator(),
            item("Countdown Before Recording", #selector(PrompterController.toggleCountdown(_:))),
            item("Scroll While Recording", #selector(PrompterController.toggleScrollWithRecording(_:))),
            .separator(),
            item("Show Last Recording in Finder", #selector(PrompterController.showLastRecording(_:)), "r", [.command, .shift]),
            item("Open Recordings Folder", #selector(PrompterController.openRecordingsFolder(_:))),
            .separator(),
            hint,
        ])
        submenu("View", [
            item("Bigger Text", #selector(PrompterController.biggerText(_:)), "+"),
            item("Smaller Text", #selector(PrompterController.smallerText(_:)), "-"),
            item("Center Text", #selector(PrompterController.toggleCentered(_:)), "e"),
            .separator(),
            item("Darker Background", #selector(PrompterController.moreOpaque(_:)), "]"),
            item("Lighter Background", #selector(PrompterController.lessOpaque(_:)), "["),
            .separator(),
            item("Move Below Camera", #selector(PrompterController.snapBelowCamera(_:)), "0"),
            item("Hide from Screen Sharing & Recording", #selector(PrompterController.toggleCaptureHiding(_:))),
        ])
        return main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
