import AVFoundation
import CoreAudio
import DAWCore

/// Input devices, capture, monitoring meters and audio takes.
///
/// The input device runs on its own AUHAL unit (`InputCapture`) while any audio track is
/// record-armed (and the microphone is authorised) or while recording. Its samples land in
/// an `InputRing` shared with the monitor nodes, the input meters and the take writer.
extension LiveAudioEngine {
    // MARK: - Devices (contract v2)

    public func selectInputDevice(id: String?) throws {
        inputDevices = AudioDeviceCatalog.inputDevices()
        if let id, !inputDevices.contains(where: { $0.id == id }) {
            // Unknown or vanished: follow the system default instead.
            switchInput(to: nil)
            throw EngineError.inputDeviceUnavailable(id)
        }
        guard id != selectedInputDeviceID else { return }
        if switchInput(to: id, reportsErrors: false) != nil, let id {
            switchInput(to: nil)
            throw EngineError.inputDeviceUnavailable(id)
        }
    }

    /// Device list or system default changed (main queue).
    func handleInputDevicesChange() {
        inputDevices = AudioDeviceCatalog.inputDevices()
        if let selected = selectedInputDeviceID, !inputDevices.contains(where: { $0.id == selected }) {
            switchInput(to: nil)
            report(.inputDeviceUnavailable(selected))
            return
        }
        // Following the default (or the open device disappeared): reopen if the target moved.
        if capture != nil, capture?.deviceID != targetInputDeviceID {
            closeTakesBeforeInputChange()
            updateCapture(force: true)
        }
    }

    /// Selects `id` (nil = default) and reopens the input if it is in use. Returns an open failure.
    @discardableResult
    private func switchInput(to id: String?, reportsErrors: Bool = true) -> EngineError? {
        let changed = id != selectedInputDeviceID
        selectedInputDeviceID = id
        guard changed || capture?.deviceID != targetInputDeviceID else { return nil }
        closeTakesBeforeInputChange()
        return updateCapture(force: true, reportsErrors: reportsErrors)
    }

    private func closeTakesBeforeInputChange() {
        if isRecording, hasAudioTakes { pendingRecordedRegions.merge(finishRecording()) { $1 } }
    }

    /// The device to open: the selected one, else the system default input.
    var targetInputDeviceID: AudioDeviceID? {
        if let selected = selectedInputDeviceID { return AudioDeviceCatalog.deviceID(forUID: selected) }
        return AudioDeviceCatalog.defaultInputDeviceID()
    }

    // MARK: - Capture lifecycle

    private var isInputAuthorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized || capturesBeforePermission
    }

    /// Input is needed for armed audio tracks (meters, monitoring) and for audio takes.
    var needsCapture: Bool {
        hasAudioTakes || graph.project.tracks.contains { $0.kind == .audio && $0.isRecordArmed }
    }

    /// Opens, re-opens or closes the input device to match the current needs.
    /// Returns the error when a device had to be opened and could not be.
    @discardableResult
    func updateCapture(force: Bool = false, reportsErrors: Bool = true) -> EngineError? {
        guard isInputCaptureEnabled, needsCapture, isInputAuthorized else {
            if !hasAudioTakes { closeCapture() }
            return nil
        }
        guard let target = targetInputDeviceID else {
            closeCapture()
            return failure(.inputDeviceUnavailable(selectedInputDeviceID ?? "No audio input device"), reportsErrors)
        }
        if capture?.deviceID == target, !force { return nil }
        closeCapture()
        do {
            let opened = try InputCapture(deviceID: target)
            capture = opened
            inputRings.publish(opened.ring)
            return nil
        } catch let error as EngineError {
            return failure(error, reportsErrors)
        } catch {
            return failure(.inputDeviceUnavailable(error.localizedDescription), reportsErrors)
        }
    }

    private func failure(_ error: EngineError, _ reports: Bool) -> EngineError {
        if reports { report(error) }
        return error
    }

    private func closeCapture() {
        guard capture != nil else { return }
        capture = nil
        inputRings.publish(InputRing.silent)
    }

    /// Input level of an armed audio track's channels (latest block peak).
    func inputMeter(for track: Track) -> MeterLevel {
        let ring = inputRings.value
        let (left, right) = InputChannels.pair(firstChannel: track.input.firstChannel, isStereo: track.input.isStereo,
                                              deviceChannels: ring.channelCount)
        return MeterLevel(peakLeft: ring.peak(channel: left), peakRight: ring.peak(channel: right))
    }

    // MARK: - Audio takes

    func beginAudioCapture(for tracks: [Track]) throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            throw EngineError.microphonePermissionDenied
        case .notDetermined:
            // Ask now; until the user answers the input delivers silence.
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            capturesBeforePermission = true
        default:
            break
        }
        hasAudioTakes = true
        let failure = updateCapture(reportsErrors: false)
        guard let capture else {
            hasAudioTakes = false
            capturesBeforePermission = false
            updateCapture()
            throw failure ?? EngineError.inputDeviceUnavailable(selectedInputDeviceID ?? "No audio input device is available")
        }
        let ring = capture.ring
        let firstFrame = ring.written.load()
        let (folder, isInBundle) = try recordingFolder()
        let takes: [AudioTake]
        do {
            takes = try tracks.map { track in
                let name = RecordingMath.fileName(trackName: track.name)
                let url = folder.appendingPathComponent(name)
                return try AudioTake(trackID: track.id, url: url, storedName: isInBundle ? name : url.path,
                                     channels: InputChannels.resolve(track.input, deviceChannels: ring.channelCount),
                                     ring: ring, firstFrame: firstFrame)
            }
        } catch {
            hasAudioTakes = false
            throw EngineError.renderFailed("Could not create recording file: \(error.localizedDescription)")
        }
        takeWriter.start(takes)
    }

    /// Closes the audio takes and turns them into regions on the record timeline.
    func finishAudioTakes(recordStartTick: Tick, window: RecordWindow, plan: TransportPlan) -> [UUID: Region] {
        guard hasAudioTakes else { return [:] }
        hasAudioTakes = false
        capturesBeforePermission = false
        let results = takeWriter.finish()
        var regions: [UUID: Region] = [:]
        let tempo = graph.tempo
        let recordStart = tempo.samples(at: recordStartTick)
        let windowStart = tempo.samples(at: window.start)
        let windowEnd = window.end.map { tempo.samples(at: $0) }
        // Round-trip compensation: what the performer heard was output-latency late, and the
        // captured audio arrives input-latency late.
        let latency = (capture?.inputLatencySeconds ?? 0) + engine.outputNode.presentationLatency
        let stamp = graph.clock.latestStamp()
        for (take, frames, failures) in results {
            if failures > 0 { report(.renderFailed("Some recorded audio could not be written")) }
            var inputStart = recordStart
            if let host = take.ring.hostTime(ofFrame: take.firstFrame), let stamp {
                let engineTime = RecordingMath.engineTime(ofHostTime: host, stamp: stamp, sampleRate: tempo.sampleRate)
                inputStart = plan.startPosition + (engineTime - plan.anchor)
            }
            inputStart -= Int64((latency * tempo.sampleRate).rounded())
            let name = graph.project.tracks.first { $0.id == take.trackID }?.name ?? "Take"
            let region: Region?
            if window.isCycle {
                region = TakeBuilder.cycleAudioRegion(
                    name: name, storedName: take.storedName, window: window, inputStart: inputStart,
                    recordedSamples: Int64((Double(frames) * tempo.sampleRate / take.sampleRate).rounded()),
                    plan: plan, tempo: tempo, minimumSamples: Int64(tempo.samplesPerBeat(at: window.start)))
            } else {
                region = RecordingMath.audioRegion(name: name, storedName: take.storedName, frames: frames,
                                                   fileSampleRate: take.sampleRate, inputStart: inputStart,
                                                   recordStart: max(recordStart, windowStart), recordEnd: windowEnd,
                                                   tempo: tempo)
            }
            if let region {
                regions[take.trackID] = region
            } else {
                try? FileManager.default.removeItem(at: take.url)
            }
        }
        return regions
    }
}
