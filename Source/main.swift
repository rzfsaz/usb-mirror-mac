import Cocoa
import SwiftUI
@preconcurrency import AVFoundation
import CoreMediaIO

// Separate from Mirror so the 10 Hz level updates redraw only the meters.
final class Meter: ObservableObject {
    @Published var phone = 0.0
    @Published var mic = 0.0
}

final class Mirror: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "USBMirror.capture", qos: .userInteractive)
    let audio = AVCaptureAudioPreviewOutput()
    let video = AVCaptureVideoDataOutput()
    private var discovery: AVCaptureDevice.DiscoverySession!
    private var scanTimer: Timer?
    private var sessionToken = UUID()
    private var receivedFrame = false
    private var audioReady = false
    private var lastFrameSize = CGSize.zero
    private var sourceSize = CGSize.zero
    @Published var orientationLabel = "Menunggu gambar"
    @Published var language = AppLanguage.initial {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "appLanguage")
            updateAppLanguage()
        }
    }
    @Published var theme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "appTheme") ?? "system") ?? .system {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: "appTheme")
            applyTheme()
        }
    }
    @Published var statusArgument = ""
    func text(_ key: String) -> String { L10n.text(key, language: language) }
    var statusText: String {
        let translated = text(status)
        return translated.contains("%@") ? String(format: translated, text(statusArgument)) : translated
    }
    // nil follows the system appearance.
    func applyTheme() {
        NSApp.appearance = theme == .system ? nil : NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
    }
    func updateAppLanguage() {
        for window in NSApp.windows where window.title != "USB Mirror — iPhone" {
            if window.contentView is NSHostingView<Controls> { window.title = text("USB Mirror — Kontrol") }
        }
        (NSApp.delegate as? AppDelegate)?.buildMenu()
    }
    @Published var rotation = 0
    @Published var autoFit = UserDefaults.standard.object(forKey: "autoFit") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoFit, forKey: "autoFit")
            if autoFit { rotation = 0; updateOrientation() }
        }
    }
    @Published var autoStart = UserDefaults.standard.bool(forKey: "autoStart") {
        didSet { UserDefaults.standard.set(autoStart, forKey: "autoStart") }
    }
    @Published var pinned = UserDefaults.standard.bool(forKey: "pinned") {
        didSet {
            UserDefaults.standard.set(pinned, forKey: "pinned")
            outputWindow?.level = pinned ? .floating : .normal
        }
    }
    @Published var devices: [AVCaptureDevice] = []
    @Published var selected = ""
    @Published var status = "Sambungkan iPhone menggunakan kabel USB."
    @Published var running = false {
        didSet {
            if running, meterTimer == nil {
                meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.readLevels() }
            } else if !running {
                meterTimer?.invalidate()
                meterTimer = nil
                meter.phone = 0
                meter.mic = 0
            }
            // Keep the Mac and its display awake while mirroring.
            if running, activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Mirroring iPhone")
            } else if !running, let current = activity {
                ProcessInfo.processInfo.endActivity(current)
                activity = nil
            }
        }
    }
    private var activity: NSObjectProtocol?
    private var lastBuffer: CVPixelBuffer?
    let movie = AVCaptureMovieFileOutput()
    @Published var recordingSince: Date?
    let meter = Meter()
    private var meterTimer: Timer?
    private var micInput: AVCaptureDeviceInput?
    private var countdownTask: Task<Void, Never>?
    @Published var countdown: Int?
    // Distinguishes the user's Stop from the system ending a file, e.g. when the iPhone rotates.
    private var stopRequested = false
    private var segmentStarted = Date()
    @Published var saving = false
    @Published var lastSaved: URL?
    @Published var update: URL?
    @Published var narrate = UserDefaults.standard.bool(forKey: "narrate") {
        didSet { UserDefaults.standard.set(narrate, forKey: "narrate") }
    }
    @Published var compact = UserDefaults.standard.bool(forKey: "compact") {
        didSet { UserDefaults.standard.set(compact, forKey: "compact") }
    }
    @Published var frameless = UserDefaults.standard.bool(forKey: "frameless") {
        didSet {
            UserDefaults.standard.set(frameless, forKey: "frameless")
            applyFrameStyle()
        }
    }
    // Set while a stop or quit waits for the movie file to be finalized.
    private var afterRecording: (() -> Void)?
    @Published var busy = false
    @Published var volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 0.25 {
        didSet {
            UserDefaults.standard.set(volume, forKey: "volume")
            updateVolume()
        }
    }
    @Published var soundEnabled = false {
        didSet { updateVolume() }
    }
    private var observers: [NSObjectProtocol] = []
    private var outputWindow: NSWindow?
    private var currentID = ""

    override init() {
        super.init()
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var enabled: UInt32 = 1
        let result = CMIOObjectSetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout.size(ofValue: enabled)), &enabled)
        if result != noErr { statusArgument = String(result); status = "Akses perangkat USB gagal (%@). Coba buka ulang aplikasi." }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let self = self else { return }
                if name == AVCaptureDevice.wasDisconnectedNotification, let device = notification.object as? AVCaptureDevice, device.uniqueID == self.currentID {
                    self.stop(message: "iPhone terputus. Sambungkan kembali, lalu klik Mulai.")
                }
                self.refresh()
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
            self?.stop(message: error?.localizedDescription ?? "Sesi terhenti. Coba sambungkan ulang iPhone.")
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            self?.stop(message: "Mirroring terganggu. Buka kunci iPhone lalu klik Mulai kembali.")
        })
        discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .muxed, position: .unspecified)
        refresh()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        // USB screen devices advertise muxed video + audio. Excludes Continuity Camera.
        guard let discovery = discovery else { return }
        let found = discovery.devices.filter { $0.isConnected && $0.hasMediaType(.muxed) }
        let changed = devices.map(\.uniqueID) != found.map(\.uniqueID)
        devices = found
        if changed && !busy && !running {
            status = devices.isEmpty ? "Menunggu layar iPhone lewat USB. Buka kunci dan pilih Percayai; pencarian otomatis aktif." : "iPhone USB ditemukan. Klik Mulai mirroring. Suara awalnya mati."
        }
        if !devices.contains(where: { $0.uniqueID == selected }) { selected = devices.first?.uniqueID ?? "" }
        // Only when the device list changes, so a manual stop or a failure does not loop.
        if changed && autoStart && !devices.isEmpty { start() }
    }

    func start() {
        guard !busy, !running else { return }
        busy = true
        status = "Memeriksa izin kamera dan audio…"
        Task { @MainActor in
            let camera = await AVCaptureDevice.requestAccess(for: .video)
            let microphone = await AVCaptureDevice.requestAccess(for: .audio)
            guard camera && microphone else {
                busy = false
                status = "Izinkan Kamera dan Mikrofon untuk USB Mirror di Pengaturan Sistem → Privasi & Keamanan, lalu buka ulang aplikasi."
                return
            }
            refresh()
            guard let device = devices.first(where: { $0.uniqueID == selected }) else {
                busy = false
                status = "iPhone belum ditemukan. Buka kunci iPhone, pilih Trust/Percayai, lalu klik Cari ulang."
                return
            }
            currentID = device.uniqueID
            showOutput()
            let desiredVolume: Float = 0
            soundEnabled = false
            statusArgument = device.localizedName
            status = "Menghubungkan ke %@…"
            queue.async {
                do {
                    self.sessionToken = UUID()
                    self.receivedFrame = false
                    self.lastBuffer = nil
                    self.lastFrameSize = .zero
                    self.audioReady = false
                    self.session.beginConfiguration()
                    for input in self.session.inputs { self.session.removeInput(input) }
                    for output in self.session.outputs { self.session.removeOutput(output) }
                    let input: AVCaptureDeviceInput
                    do { input = try AVCaptureDeviceInput(device: device) }
                    catch { self.session.commitConfiguration(); throw error }
                    guard self.session.canAddInput(input) else {
                        self.session.commitConfiguration()
                        throw NSError(domain: "USBMirror", code: 1, userInfo: [NSLocalizedDescriptionKey: "iPhone sedang digunakan aplikasi lain. Tutup sesi QuickTime atau aplikasi mirroring lain."])
                    }
                    self.session.addInput(input)
                    if self.session.canSetSessionPreset(.high) { self.session.sessionPreset = .high }
                    self.video.alwaysDiscardsLateVideoFrames = true
                    self.video.setSampleBufferDelegate(self, queue: self.queue)
                    guard self.session.canAddOutput(self.video) else {
                        self.session.commitConfiguration()
                        throw NSError(domain: "USBMirror", code: 2, userInfo: [NSLocalizedDescriptionKey: "Tidak bisa membaca gambar iPhone. Tutup aplikasi lain yang menggunakan iPhone."])
                    }
                    self.session.addOutput(self.video)
                    let hasAudio = input.ports.contains { $0.mediaType == .audio }
                    var audioReady = false
                    if hasAudio && self.session.canAddOutput(self.audio) {
                        self.audio.volume = desiredVolume
                        self.session.addOutput(self.audio)
                        audioReady = true
                    }
                    self.audioReady = audioReady
                    // Records the iPhone's picture and sound even while playback is muted.
                    if self.session.canAddOutput(self.movie) { self.session.addOutput(self.movie) }
                    self.session.commitConfiguration()
                    self.session.startRunning()
                    let active = self.session.isRunning
                    let message = !active ? "Gagal memulai. Buka kunci iPhone dan periksa kabel USB." : "Menunggu gambar pertama dari iPhone…"
                    let token = self.sessionToken
                    self.queue.asyncAfter(deadline: .now() + 12) {
                        guard self.sessionToken == token, self.session.isRunning, !self.receivedFrame else { return }
                        DispatchQueue.main.async { self.stop(message: "Tidak ada gambar dari iPhone. Buka kunci, pilih Percayai, lalu coba lagi.") }
                    }
                    DispatchQueue.main.async {
                        self.busy = false
                        self.running = active
                        self.status = message
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.busy = false
                        self.running = false
                        self.status = error.localizedDescription
                    }
                }
            }
        }
    }

    private func readLevels() {
        queue.async {
            func level(_ connection: AVCaptureConnection?) -> Double {
                let decibels = Double(connection?.audioChannels.first?.averagePowerLevel ?? -60)
                return max(0, min(1, (decibels + 50) / 50))
            }
            let phone = level(self.audio.connections.first)
            let mic = level(self.movie.connections.first { $0.inputPorts.first?.input === self.micInput && self.micInput != nil })
            DispatchQueue.main.async {
                self.meter.phone = phone
                self.meter.mic = mic
            }
        }
    }

    func stop(message: String = "Mirroring dihentikan.") {
        cancelCountdown()
        busy = true
        // Finalize the movie before tearing down the session.
        if recordingSince != nil {
            finishRecording { self.stop(message: message) }
            return
        }
        soundEnabled = false
        queue.async {
            self.sessionToken = UUID()
            self.audio.volume = 0
            self.lastBuffer = nil
            self.session.stopRunning()
            self.session.beginConfiguration()
            for input in self.session.inputs { self.session.removeInput(input) }
            for output in self.session.outputs { self.session.removeOutput(output) }
            self.session.commitConfiguration()
            DispatchQueue.main.async {
                self.running = false
                self.busy = false
                self.currentID = ""
                self.status = message
            }
        }
    }

    func updateVolume() {
        let value = soundEnabled ? Float(volume) : 0
        queue.async { self.audio.volume = value }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastBuffer = buffer
        if !receivedFrame {
            receivedFrame = true
            let message = audioReady ? "Gambar masuk. Audio siap diaktifkan." : "Gambar masuk. Audio belum tersedia."
            DispatchQueue.main.async { self.status = message }
        }
        // iPhone screen capture changes presentation dimensions when its UI rotates.
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        let size = CMVideoFormatDescriptionGetPresentationDimensions(format, usePixelAspectRatio: true, useCleanAperture: true)
        guard size.width > 0, size.height > 0, size != lastFrameSize else { return }
        lastFrameSize = size
        DispatchQueue.main.async {
            self.sourceSize = size
            self.updateOrientation()
        }
    }

    func updateOrientation() {
        guard sourceSize.width > 0, sourceSize.height > 0 else { return }
        let size = rotation % 2 == 0 ? sourceSize : CGSize(width: sourceSize.height, height: sourceSize.width)
        orientationLabel = size.width > size.height ? "Landscape" : "Portrait"
        (outputWindow?.contentView as? PreviewView)?.setRotation(rotation)
        guard autoFit, let window = outputWindow, !window.styleMask.contains(.fullScreen),
              let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame.insetBy(dx: 24, dy: 24)
        let chrome = window.frame.height - (window.contentView?.bounds.height ?? window.frame.height)
        guard let fitted = MirrorGeometry.fittedSize(source: size, available: CGSize(width: visible.width, height: visible.height - chrome)) else { return }
        let oldFrame = window.frame
        window.contentAspectRatio = size
        var frame = window.frameRect(forContentRect: CGRect(origin: .zero, size: fitted))
        frame.origin = CGPoint(x: oldFrame.midX - frame.width / 2, y: oldFrame.midY - frame.height / 2)
        frame.origin.x = max(visible.minX, min(frame.origin.x, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.origin.y, visible.maxY - frame.height))
        window.setFrame(frame, display: true)
    }

    private func mediaURL(_ folder: FileManager.SearchPathDirectory, _ ext: String) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return FileManager.default.urls(for: folder, in: .userDomainMask)[0]
            .appendingPathComponent("USB Mirror/\(formatter.string(from: Date())).\(ext)")
    }

    func toggleRecording() {
        if countdownTask != nil { cancelCountdown(); return }
        if recordingSince != nil {
            if !saving { finishRecording {} }
            return
        }
        guard running, !busy else { return }
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        let free = (try? movies.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        if let free, free < 2_000_000_000 {
            status = "Ruang disk kurang dari 2 GB. Kosongkan ruang sebelum merekam."
            return
        }
        countdownTask = Task { @MainActor in
            for number in [3, 2, 1] {
                countdown = number
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            countdownTask = nil
            beginRecording()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    private func beginRecording() {
        guard running, !busy else { return }
        recordingSince = Date()
        stopRequested = false
        lastSaved = nil
        status = "Merekam video…"
        startFile()
    }

    private func startFile() {
        segmentStarted = Date()
        let url = mediaURL(.moviesDirectory, "mov")
        let narrate = narrate, compact = compact, phoneID = currentID
        queue.async {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard self.session.isRunning, let video = self.movie.connection(with: .video) else {
                    throw self.failure("Perekaman tidak tersedia untuk sumber ini.")
                }
                if narrate && self.micInput == nil { try self.addMicrophone(excluding: phoneID) }
                // nil keeps the system's high quality default.
                self.movie.setOutputSettings(compact ? [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000]] : nil, for: video)
                // Finalizes the file before the disk fills up.
                self.movie.minFreeDiskSpaceLimit = 1_000_000_000
                self.movie.startRecording(to: url, recordingDelegate: self)
            } catch {
                DispatchQueue.main.async { self.recordingEnded(url, error: error) }
            }
        }
    }

    private func failure(_ key: String) -> NSError {
        NSError(domain: "USBMirror", code: 3, userInfo: [NSLocalizedDescriptionKey: key])
    }

    // Connected to the movie file only, so the Mac microphone is never played back through the speakers.
    private func addMicrophone(excluding phoneID: String) throws {
        guard let microphone = AVCaptureDevice.default(for: .audio), microphone.uniqueID != phoneID else {
            throw failure("Mikrofon Mac tidak tersedia. Matikan narasi atau pilih mikrofon di Pengaturan Sistem.")
        }
        let input = try AVCaptureDeviceInput(device: microphone)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { throw failure("Mikrofon Mac tidak tersedia. Matikan narasi atau pilih mikrofon di Pengaturan Sistem.") }
        session.addInputWithNoConnections(input)
        micInput = input
        let connection = AVCaptureConnection(inputPorts: input.ports.filter { $0.mediaType == .audio }, output: movie)
        guard session.canAddConnection(connection) else {
            throw failure("Mikrofon Mac tidak tersedia. Matikan narasi atau pilih mikrofon di Pengaturan Sistem.")
        }
        session.addConnection(connection)
    }

    private func removeMicrophone() {
        queue.async {
            guard let input = self.micInput else { return }
            self.session.removeInput(input)
            self.micInput = nil
        }
    }

    func finishRecording(then action: @escaping () -> Void) {
        stopRequested = true
        let pending = afterRecording
        afterRecording = { pending?(); action() }
        queue.async { self.movie.stopRecording() }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let saved = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        let diskFull = (error as? AVError)?.code == .diskFull
        DispatchQueue.main.async {
            self.recordingEnded(outputFileURL, error: saved == true ? nil : error, diskFull: diskFull)
        }
    }

    private func recordingEnded(_ url: URL, error: Error?, diskFull: Bool = false) {
        // A video file cannot change size midway, so carry on in a new one.
        // The one-second minimum prevents a restart loop if recording cannot continue.
        if error == nil && !diskFull && !stopRequested && running && Date().timeIntervalSince(segmentStarted) > 1 {
            lastSaved = url
            statusArgument = url.lastPathComponent
            status = "Rekaman berlanjut di file baru. Bagian sebelumnya: %@"
            startFile()
            Task { try? await Recording.mixAudio(url) }
            return
        }
        removeMicrophone()
        guard error == nil else { return finish(url, error: error, message: "Rekaman gagal: %@") }
        saving = true
        status = "Menyimpan video…"
        Task { @MainActor in
            var message = diskFull ? "Rekaman dihentikan karena disk hampir penuh: %@" : "Video tersimpan di Film/USB Mirror: %@"
            // Does nothing for a single audio track. On failure the original keeps both tracks.
            do { try await Recording.mixAudio(url) }
            catch { message = "Video tersimpan, tetapi narasi belum digabung: %@" }
            finish(url, error: nil, message: message)
        }
    }

    private func finish(_ url: URL, error: Error?, message: String) {
        recordingSince = nil
        saving = false
        if error == nil { lastSaved = url }
        statusArgument = error?.localizedDescription ?? url.lastPathComponent
        status = message
        let action = afterRecording
        afterRecording = nil
        action?()
    }

    func reveal() {
        if let lastSaved { NSWorkspace.shared.activateFileViewerSelecting([lastSaved]) }
    }

    // One anonymous request to GitHub per launch; failures are ignored.
    func checkForUpdate() {
        struct Release: Decodable { let tag_name: String; let html_url: URL }
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        Task { @MainActor in
            guard let url = URL(string: "https://api.github.com/repos/rzfsaz/usb-mirror-mac/releases/latest"),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let release = try? JSONDecoder().decode(Release.self, from: data),
                  Recording.isNewer(release.tag_name, than: current) else { return }
            update = release.html_url
        }
    }

    func saveSnapshot() {
        let turns = rotation
        queue.async {
            guard let buffer = self.lastBuffer else { return }
            // Pictures and Movies, unlike Desktop or Downloads, need no extra privacy prompt.
            let url = self.mediaURL(.picturesDirectory, "png")
            var failure: String?
            do { try Snapshot.write(Snapshot.rotated(CIImage(cvPixelBuffer: buffer), quarterTurns: turns), to: url) }
            catch { failure = error.localizedDescription }
            DispatchQueue.main.async {
                if failure == nil { self.lastSaved = url }
                self.statusArgument = failure ?? url.lastPathComponent
                self.status = failure == nil ? "Screenshot tersimpan di Gambar/USB Mirror: %@" : "Screenshot gagal disimpan: %@"
            }
        }
    }

    // The title stays set (only hidden) so OBS can still find the window.
    func applyFrameStyle() {
        guard let window = outputWindow else { return }
        if frameless { window.styleMask.insert(.fullSizeContentView) } else { window.styleMask.remove(.fullSizeContentView) }
        window.titlebarAppearsTransparent = frameless
        window.titleVisibility = frameless ? .hidden : .visible
        window.isMovableByWindowBackground = frameless
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = frameless
        }
        updateOrientation()
    }

    func rotateManually() {
        guard running else { return }
        rotation = (rotation + 1) % 4
        updateOrientation()
    }

    func showOutput() {
        if outputWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "USB Mirror — iPhone"
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.contentView = PreviewView(session: session)
            window.contentMinSize = NSSize(width: 160, height: 160)
            window.center()
            window.level = pinned ? .floating : .normal
            window.setFrameAutosaveName("mirror")
            outputWindow = window
            applyFrameStyle()
        }
        outputWindow?.makeKeyAndOrderFront(nil)
        updateOrientation()
    }
}

final class PreviewView: NSView {
    let preview: AVCaptureVideoPreviewLayer
    private var quarterTurns = 0
    func setRotation(_ turns: Int) {
        quarterTurns = turns
        needsLayout = true
    }
    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        preview.videoGravity = .resizeAspect
        layer?.addSublayer(preview)
    }
    required init?(coder: NSCoder) { fatalError("Not used") }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rotated = quarterTurns % 2 != 0
        preview.bounds = CGRect(origin: .zero, size: rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size)
        preview.position = CGPoint(x: bounds.midX, y: bounds.midY)
        preview.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(quarterTurns) * .pi / 2))
        CATransaction.commit()
    }
}

extension View {
    // Liquid Glass on macOS 26, translucent material on older systems.
    @ViewBuilder func glassCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape).overlay(shape.stroke(.primary.opacity(0.08)))
        }
    }
    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

// An iOS Settings-style row: colored icon tile, title, trailing control.
struct Row<Trailing: View>: View {
    let icon: String
    let title: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .frame(width: 24, height: 24).background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13))
            Spacer(minLength: 8)
            trailing
        }.frame(minHeight: 28)
    }
}

// Springy press feedback, like iOS controls.
struct PressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(enabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.93 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

enum Page: CaseIterable {
    case mirror, settings
    var title: String { self == .mirror ? "Mirror" : "Pengaturan" }
    var icon: String { self == .mirror ? "iphone" : "gearshape.fill" }
}

struct LevelBar: View {
    let level: Double
    let label: String
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(level > 0.9 ? Color.orange : Color.green).frame(width: proxy.size.width * level)
            }
        }.frame(height: 4).animation(.linear(duration: 0.1), value: level)
            .accessibilityElement().accessibilityLabel(label).accessibilityValue("\(Int(level * 100))%")
    }
}

struct Meters: View {
    @ObservedObject var meter: Meter
    let showMic: Bool
    let phoneLabel: String
    let micLabel: String
    var body: some View {
        VStack(spacing: 5) {
            LevelBar(level: meter.phone, label: phoneLabel)
            if showMic { LevelBar(level: meter.mic, label: micLabel) }
        }
    }
}

struct Controls: View {
    @ObservedObject var model: Mirror
    @State private var showHelp = false
    @State private var page = Page.mirror
    @State private var appeared = false
    @Namespace private var tabs
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.78) }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(model.text(title), isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(.green)
    }
    private func tip(_ icon: String, _ key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(.blue).frame(width: 20).accessibilityHidden(true)
            Text(model.text(key)).fixedSize(horizontal: false, vertical: true)
        }
    }
    // A round Control Center-style button.
    private func action(_ title: String, _ icon: String, active: Color? = nil, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(active == nil ? Color.primary : Color.white)
                    .frame(width: 48, height: 48)
                    .background(active ?? Color.primary.opacity(0.08), in: Circle())
                Text(model.text(title)).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(PressStyle())
    }

    var body: some View {
        VStack(spacing: 14) {
            header
            ZStack(alignment: .top) {
                if page == .mirror {
                    mirrorPage.transition(.move(edge: .leading).combined(with: .opacity))
                } else {
                    settingsPage.transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }.frame(height: 450, alignment: .top)
            tabBar
        }
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 16).frame(width: 400)
        .opacity(appeared ? 1 : 0).offset(y: appeared || reduceMotion ? 0 : 14)
        .onAppear { withAnimation(spring) { appeared = true } }
        .animation(spring, value: model.running)
        .animation(spring, value: model.recordingSince)
        .animation(spring, value: model.pinned)
        .animation(spring, value: model.rotation)
        // Soft color behind the glass gives it something to refract.
        .background {
            ZStack {
                // Neutral graphite in dark mode, soft silver in light mode.
                LinearGradient(colors: scheme == .dark ? [Color(white: 0.17), Color(white: 0.09), Color(white: 0.05)]
                                                       : [Color(white: 0.99), Color(white: 0.94), Color(white: 0.89)],
                               startPoint: model.running ? .topTrailing : .topLeading, endPoint: model.running ? .bottomLeading : .bottomTrailing)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1.2), value: model.running)
            }.ignoresSafeArea()
        }
    }

    private var recordTitle: String {
        if model.countdown != nil { return "Batal" }
        return model.recordingSince == nil ? "Rekam" : "Berhenti"
    }
    private var recordIcon: String {
        if let number = model.countdown { return "\(number).circle.fill" }
        return model.recordingSince == nil ? "record.circle" : "stop.fill"
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSImage(contentsOf: Bundle.main.resourceURL!.appendingPathComponent(scheme == .dark ? "LogoDark.png" : "LogoLight.png")) ?? NSImage())
                .resizable().scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
            Text("USB Mirror").font(.system(size: 22, weight: .bold, design: .rounded))
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "circle.fill").font(.system(size: 7))
                    .foregroundStyle(model.recordingSince != nil ? Color.red : (model.running ? Color.green : Color.secondary))
                    .symbolEffect(.pulse, isActive: model.running && !reduceMotion).accessibilityHidden(true)
                Group {
                    if let since = model.recordingSince { Text(since, style: .timer).monospacedDigit() }
                    else { Text(model.running ? model.text("LIVE VIEW") : "USB") }
                }.font(.system(size: 10, weight: .semibold, design: .rounded))
            }.padding(.horizontal, 10).padding(.vertical, 6).glassCard()
        }
    }

    private var mirrorPage: some View {
        VStack(spacing: 12) {
            VStack(spacing: 10) {
                if model.devices.isEmpty {
                    Image(systemName: "cable.connector").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                        .symbolEffect(.pulse, isActive: !reduceMotion).frame(height: 36).accessibilityHidden(true)
                    Text(model.text("Sambungkan iPhone")).font(.system(size: 15, weight: .semibold))
                    Button(model.text("Cari ulang perangkat")) { model.refresh() }.controlSize(.small).disabled(model.busy)
                } else {
                    HStack {
                        Picker(model.text("Perangkat"), selection: $model.selected) {
                            ForEach(model.devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                        }.labelsHidden().disabled(model.running || model.busy)
                        Button { model.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }
                            .buttonStyle(PressStyle()).help(model.text("Cari ulang perangkat")).disabled(model.busy)
                            .accessibilityLabel(model.text("Cari ulang perangkat"))
                    }
                }
                Text(model.statusText).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 46).fixedSize(horizontal: false, vertical: true)
                if model.lastSaved != nil {
                    Button(model.text("Tampilkan di Finder")) { model.reveal() }.controlSize(.small)
                }
                Button {
                    if model.running { model.stop() } else { model.start() }
                } label: {
                    HStack(spacing: 8) {
                        if model.busy { ProgressView().controlSize(.small) }
                        else { Image(systemName: model.running ? "stop.fill" : "play.fill").contentTransition(.symbolEffect(.replace)) }
                        Text(model.text(model.busy ? "Menghubungkan…" : (model.running ? "Hentikan mirroring" : "Mulai mirroring")))
                    }.font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 5)
                }.glassButton(prominent: true).controlSize(.large).tint(model.running ? .red : .blue).disabled(model.busy || (!model.running && model.devices.isEmpty))
            }.padding(16).glassCard()

            HStack(spacing: 4) {
                action(recordTitle, recordIcon, active: model.recordingSince == nil && model.countdown == nil ? nil : .red) { model.toggleRecording() }
                    .disabled(!model.running || model.busy || model.saving)
                action("Screenshot", "camera.fill") { model.saveSnapshot() }.disabled(!model.running)
                action("Putar 90°", "rotate.right") { model.rotateManually() }.disabled(!model.running)
                action("Selalu di atas", model.pinned ? "pin.fill" : "pin", active: model.pinned ? .blue : nil) { model.pinned.toggle() }
                    .accessibilityAddTraits(model.pinned ? .isSelected : [])
                action("Buka layar", "macwindow") { model.showOutput() }
            }.padding(.vertical, 12).padding(.horizontal, 8).glassCard()

            VStack(spacing: 8) {
                Row(icon: "speaker.wave.2.fill", title: model.text("Suara iPhone")) {
                    Text(model.soundEnabled ? "\(Int(model.volume * 100))%" : model.text("Mati")).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    toggle("Suara iPhone", $model.soundEnabled).disabled(!model.running)
                }
                if model.running {
                    Meters(meter: model.meter, showMic: model.narrate && model.recordingSince != nil,
                           phoneLabel: model.text("Level suara iPhone"), micLabel: model.text("Level mikrofon"))
                }
                if model.soundEnabled {
                    Slider(value: $model.volume, in: 0...1) { Text(model.text("Suara iPhone")) }.labelsHidden()
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Divider()
                Row(icon: "mic.fill", title: model.text("Narasi mikrofon")) {
                    toggle("Narasi mikrofon", $model.narrate).disabled(model.recordingSince != nil || model.countdown != nil)
                }
            }.padding(14).glassCard().clipped().animation(spring, value: model.soundEnabled)
        }
    }

    private var settingsPage: some View {
        ScrollView(showsIndicators: false) { VStack(spacing: 12) {
            if let update = model.update {
                Link(destination: update) {
                    Row(icon: "arrow.down.circle.fill", title: model.text("Versi baru tersedia")) {
                        Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(PressStyle()).padding(14).glassCard()
            }
            VStack(spacing: 10) {
                Row(icon: "rectangle.portrait.rotate", title: model.text("Rotasi otomatis")) {
                    Text(model.text(model.orientationLabel)).font(.system(size: 11)).foregroundStyle(.secondary)
                    toggle("Rotasi otomatis", $model.autoFit)
                }
                if model.rotation != 0 {
                    Button(model.text("Reset")) { model.rotation = 0; model.updateOrientation() }.controlSize(.small)
                }
                Divider()
                Row(icon: "bolt.fill", title: model.text("Mulai otomatis saat iPhone tersambung")) {
                    toggle("Mulai otomatis saat iPhone tersambung", $model.autoStart)
                }
                Divider()
                Row(icon: "rectangle.dashed", title: model.text("Jendela tanpa bingkai")) {
                    toggle("Jendela tanpa bingkai", $model.frameless)
                }
                Divider()
                Row(icon: "film", title: model.text("Kualitas rekaman")) {
                    Picker(model.text("Kualitas rekaman"), selection: $model.compact) {
                        Text(model.text("Tinggi")).tag(false)
                        Text(model.text("Hemat")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(model.recordingSince != nil)
                }
            }.padding(14).glassCard()

            VStack(spacing: 10) {
                Row(icon: "globe", title: model.text("Bahasa")) {
                    Picker(model.text("Bahasa"), selection: $model.language) {
                        ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                    }.labelsHidden().fixedSize()
                }
                Divider()
                Row(icon: "circle.lefthalf.filled", title: model.text("Tema")) {
                    Picker(model.text("Tema"), selection: $model.theme) {
                        ForEach(AppTheme.allCases) { Text(model.text($0.label)).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 210)
                }
            }.padding(14).glassCard()

            VStack(spacing: 10) {
                Button { showHelp.toggle() } label: {
                    Row(icon: "book.fill", title: model.text("Panduan")) {
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(PressStyle())
                    .popover(isPresented: $showHelp) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(model.text("Live dan tutorial")).font(.headline)
                            tip("record.circle", "Klik Rekam untuk menyimpan video dan suara iPhone, cocok untuk tutorial. Aktifkan Narasi mikrofon agar suara Anda ikut direkam.")
                            tip("rectangle.on.rectangle", "Tambahkan macOS Screen Capture, lalu pilih jendela USB Mirror — iPhone. Aktifkan audio, atau gunakan macOS Audio Capture khusus USB Mirror.")
                            tip("rotate.right", "Buka game landscape di iPhone. Jendela mengikuti ukuran gambar yang dikirim iPhone. Gunakan Putar 90° jika gambar masih menyamping.")
                            tip("person.2.wave.2", "Jendela USB Mirror — iPhone juga bisa dibagikan lewat aplikasi lain yang mendukung berbagi jendela, misalnya untuk rapat, presentasi, atau kelas online.")
                            tip("headphones", "Suara awalnya mati. Gunakan headphone dan uji rekaman sebelum live.")
                        }.font(.system(size: 12)).lineSpacing(4).padding(22).frame(width: 320)
                    }
                Divider()
                Link(destination: URL(string: "https://t.me/noutq")!) {
                    Row(icon: "ladybug.fill", title: model.text("Laporkan bug")) {
                        Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(PressStyle()).help("Telegram · @noutq")
            }.padding(14).glassCard()
        } }
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(Page.allCases, id: \.self) { item in
                Button { withAnimation(spring) { page = item } } label: {
                    Label(model.text(item.title), systemImage: item.icon).font(.system(size: 12, weight: .semibold))
                        .symbolEffect(.bounce, value: page == item && !reduceMotion)
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .foregroundStyle(page == item ? Color.blue : Color.secondary)
                        .background {
                            if page == item { Capsule().fill(Color.primary.opacity(0.1)).matchedGeometryEffect(id: "tab", in: tabs) }
                        }.contentShape(Capsule())
                }.buttonStyle(PressStyle()).accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }.padding(5).glassCard()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    var model: Mirror!
    var window: NSWindow!
    func applicationDidFinishLaunching(_ notification: Notification) {
        model = Mirror()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        model.applyTheme()
        window.title = model.text("USB Mirror — Kontrol")
        window.contentView = NSHostingView(rootView: Controls(model: model))
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        buildMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "iphone", accessibilityDescription: "USB Mirror")
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self
        model.checkForUpdate()
        NSApp.activate(ignoringOtherApps: true)
    }
    func buildMenu() {
        let menu = NSMenu()
        func submenu(_ title: String, _ items: [(String, Selector, String)]) {
            let parent = NSMenuItem(), child = NSMenu(title: title)
            for (name, action, key) in items { child.addItem(withTitle: model.text(name), action: action, keyEquivalent: key) }
            parent.submenu = child
            menu.addItem(parent)
        }
        submenu("USB Mirror", [("Keluar USB Mirror", #selector(NSApplication.terminate(_:)), "q")])
        submenu("Mirror", [("Suara iPhone", #selector(toggleSound), "m"), ("Putar 90°", #selector(rotate), "r"),
                           ("Rekam", #selector(record), "e"), ("Screenshot", #selector(snapshot), "s"), ("Selalu di atas", #selector(togglePin), "t")])
        NSApp.mainMenu = menu
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: model.text(title), action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
        }
        add(model.running ? "Hentikan mirroring" : "Mulai mirroring", #selector(toggleMirroring), enabled: !model.busy && (model.running || !model.devices.isEmpty))
        add(model.recordingSince == nil ? "Rekam" : "Berhenti", #selector(record), enabled: model.running && !model.saving)
        add("Screenshot", #selector(snapshot), enabled: model.running)
        menu.addItem(.separator())
        add("Tampilkan kontrol", #selector(showControls))
        add("Keluar USB Mirror", #selector(quit))
    }
    @objc func toggleMirroring() { if model.running { model.stop() } else { model.start() } }
    @objc func showControls() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func toggleSound() { if model.running { model.soundEnabled.toggle() } }
    @objc func rotate() { model.rotateManually() }
    @objc func record() { model.toggleRecording() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.recordingSince != nil else { return .terminateNow }
        model.finishRecording { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    @objc func snapshot() { model.saveSnapshot() }
    @objc func togglePin() { model.pinned.toggle() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)
let delegate = AppDelegate()
application.delegate = delegate
application.run()
