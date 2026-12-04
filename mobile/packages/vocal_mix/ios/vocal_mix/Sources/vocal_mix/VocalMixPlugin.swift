import AVFoundation
import Flutter
import UIKit

/// Plays a song's instrumental and vocal tracks on one AVAudioEngine so they
/// stay sample-locked, with the vocal volume adjustable and the speed changed
/// without changing pitch.
///
/// Method channel `chordsync/vocal_mix`. Every call but `create` takes the
/// `id` that `create` returned.
public class VocalMixPlugin: NSObject, FlutterPlugin {
  private var players: [Int: VocalMixPlayer] = [:]
  private var nextId = 1

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "chordsync/vocal_mix", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(VocalMixPlugin(), channel: channel)
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    players.values.forEach { $0.dispose() }
    players.removeAll()
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    if call.method == "create" {
      guard let instrumental = args["instrumental"] as? String,
        let vocals = args["vocals"] as? String
      else {
        result(FlutterError(code: "bad_args", message: "Two file paths needed", details: nil))
        return
      }
      do {
        let player = try VocalMixPlayer(
          instrumental: URL(fileURLWithPath: instrumental),
          vocals: URL(fileURLWithPath: vocals))
        let id = nextId
        nextId += 1
        players[id] = player
        result(["id": id, "durationMs": player.durationMs])
      } catch {
        result(FlutterError(code: "load_failed", message: "\(error)", details: nil))
      }
      return
    }

    guard let id = (args["id"] as? NSNumber)?.intValue, let player = players[id] else {
      result(FlutterError(code: "no_player", message: "Unknown player", details: nil))
      return
    }

    switch call.method {
    case "play":
      do {
        try player.play()
        result(nil)
      } catch {
        result(FlutterError(code: "play_failed", message: "\(error)", details: nil))
      }
    case "pause":
      player.pause()
      result(nil)
    case "seek":
      player.seek(toMs: (args["ms"] as? NSNumber)?.intValue ?? 0)
      result(nil)
    case "setSpeed":
      player.setSpeed(Float((args["speed"] as? NSNumber)?.doubleValue ?? 1))
      result(nil)
    case "setVocalVolume":
      player.setVocalVolume(Float((args["volume"] as? NSNumber)?.doubleValue ?? 1))
      result(nil)
    case "state":
      result([
        "positionMs": player.positionMs,
        "playing": player.isPlaying,
        "completed": player.completed,
      ])
    case "dispose":
      player.dispose()
      players[id] = nil
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// Two AVAudioPlayerNodes started at the same AVAudioTime, mixed, then
/// through a time-pitch unit for speed.
final class VocalMixPlayer {
  private let engine = AVAudioEngine()
  private let instrumentalNode = AVAudioPlayerNode()
  private let vocalsNode = AVAudioPlayerNode()
  private let mixer = AVAudioMixerNode()
  private let timePitch = AVAudioUnitTimePitch()
  private let instrumentalFile: AVAudioFile
  private let vocalsFile: AVAudioFile
  private let sampleRate: Double

  /// The shorter of the two tracks, in frames.
  private let length: AVAudioFramePosition

  /// Where playback starts or resumes from, in frames.
  private var startFrame: AVAudioFramePosition = 0

  /// Bumped whenever the scheduled audio is stopped on purpose, so the old
  /// schedule's "finished" callback is ignored.
  private var generation = 0
  private var observers: [NSObjectProtocol] = []

  private(set) var isPlaying = false
  private(set) var completed = false

  init(instrumental: URL, vocals: URL) throws {
    instrumentalFile = try AVAudioFile(forReading: instrumental)
    vocalsFile = try AVAudioFile(forReading: vocals)
    sampleRate = instrumentalFile.processingFormat.sampleRate
    length = min(instrumentalFile.length, vocalsFile.length)

    engine.attach(instrumentalNode)
    engine.attach(vocalsNode)
    engine.attach(mixer)
    engine.attach(timePitch)
    engine.connect(instrumentalNode, to: mixer, format: instrumentalFile.processingFormat)
    engine.connect(vocalsNode, to: mixer, format: vocalsFile.processingFormat)
    engine.connect(mixer, to: timePitch, format: nil)
    engine.connect(timePitch, to: engine.mainMixerNode, format: nil)
    engine.prepare()

    let center = NotificationCenter.default
    // A route change (headphones out) or a phone call stops the engine:
    // treat it as a pause at the current spot.
    observers.append(
      center.addObserver(
        forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
      ) { [weak self] _ in self?.pause() })
    observers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] note in
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        if raw == AVAudioSession.InterruptionType.began.rawValue { self?.pause() }
      })
  }

  var durationMs: Int { Int(Double(length) / sampleRate * 1000) }

  var positionMs: Int { Int(Double(currentFrame) / sampleRate * 1000) }

  private var currentFrame: AVAudioFramePosition {
    guard isPlaying,
      let nodeTime = instrumentalNode.lastRenderTime,
      let playerTime = instrumentalNode.playerTime(forNodeTime: nodeTime)
    else { return startFrame }
    // Negative until the shared start time arrives.
    return min(length, startFrame + max(0, playerTime.sampleTime))
  }

  func play() throws {
    if isPlaying { return }
    if completed || startFrame >= length {
      startFrame = 0
      completed = false
    }
    try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    try AVAudioSession.sharedInstance().setActive(true)
    if !engine.isRunning { try engine.start() }

    generation += 1
    let scheduled = generation
    let frames = AVAudioFrameCount(length - startFrame)
    instrumentalNode.scheduleSegment(
      instrumentalFile, startingFrame: startFrame, frameCount: frames, at: nil,
      completionCallbackType: .dataPlayedBack
    ) { [weak self] _ in
      DispatchQueue.main.async { self?.finished(scheduled) }
    }
    vocalsNode.scheduleSegment(
      vocalsFile, startingFrame: startFrame, frameCount: frames, at: nil)

    // One shared moment a little ahead, so both nodes begin in the same
    // render cycle: this is what keeps them locked together.
    let lead = AVAudioTime.hostTime(forSeconds: 0.05)
    let start = AVAudioTime(hostTime: mach_absolute_time() + lead)
    instrumentalNode.play(at: start)
    vocalsNode.play(at: start)
    isPlaying = true
  }

  func pause() {
    guard isPlaying else { return }
    startFrame = currentFrame
    stopNodes()
  }

  func seek(toMs ms: Int) {
    let wasPlaying = isPlaying
    if wasPlaying { stopNodes() }
    let frame = AVAudioFramePosition(Double(max(0, ms)) / 1000 * sampleRate)
    startFrame = min(frame, length)
    completed = false
    if wasPlaying { try? play() }
  }

  func setSpeed(_ speed: Float) {
    timePitch.rate = max(0.25, min(2, speed))
  }

  func setVocalVolume(_ volume: Float) {
    vocalsNode.volume = max(0, min(1, volume))
  }

  func dispose() {
    pause()
    engine.stop()
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
  }

  private func stopNodes() {
    generation += 1
    instrumentalNode.stop()
    vocalsNode.stop()
    isPlaying = false
  }

  private func finished(_ scheduled: Int) {
    guard scheduled == generation, isPlaying else { return }
    stopNodes()
    startFrame = length
    completed = true
  }
}
