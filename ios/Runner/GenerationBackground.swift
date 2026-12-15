import BackgroundTasks
import Flutter
import UIKit

final class GenerationBackground {
  private var channel: FlutterMethodChannel?
  private var replyId: String?
  private var assertion = UIBackgroundTaskIdentifier.invalid
  private var continuedTask: BGTask?
  private var submittedIdentifier: String?
  private var continuationRegistered = false
  private var receivedCharacters = 0
  private lazy var taskPrefix = (Bundle.main.bundleIdentifier ?? "io.github.vmscvx.ollamaChat") + ".reply."

  func registerContinuations() {
    if #available(iOS 26.0, *) {
      let identifier = taskPrefix + "*"
      let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers")
        as? [String]
      guard permitted?.contains(identifier) == true else { return }
      continuationRegistered = BGTaskScheduler.shared.register(
        forTaskWithIdentifier: identifier,
        using: .main
      ) { [weak self] task in
        guard let self, let continued = task as? BGContinuedProcessingTask else {
          task.setTaskCompleted(success: false)
          return
        }
        self.attach(continued)
      }
    }
  }

  func connect(to messenger: FlutterBinaryMessenger) {
    channel?.setMethodCallHandler(nil)
    let channel = FlutterMethodChannel(
      name: "ollama_chat/generation_background", binaryMessenger: messenger
    )
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, let arguments = call.arguments as? [String: Any],
            let id = arguments["id"] as? String else {
        result(FlutterError(code: "BAD_ARGUMENTS", message: "Missing reply identifier.", details: nil))
        return
      }
      switch call.method {
      case "start":
        self.start(id: id)
      case "progress":
        if self.replyId == id, let characters = arguments["characters"] as? Int {
          self.report(characters)
        }
      case "finish":
        self.finish(id: id, success: arguments["success"] as? Bool ?? false)
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
  }

  private func start(id: String) {
    if let previous = replyId { finish(id: previous, success: false) }
    replyId = id
    receivedCharacters = 0
    assertion = UIApplication.shared.beginBackgroundTask(withName: "Ollama response") { [weak self] in
      self?.expire(id: id)
    }
    if #available(iOS 26.0, *), continuationRegistered {
      let identifier = taskPrefix + id
      let request = BGContinuedProcessingTaskRequest(
        identifier: identifier, title: "Ollama Chat", subtitle: "Получаю ответ от Ollama"
      )
      request.strategy = .fail
      do {
        try BGTaskScheduler.shared.submit(request)
        submittedIdentifier = identifier
      } catch {
        // UIKit still provides a short background assertion when scheduling fails.
      }
    }
  }

  @available(iOS 26.0, *)
  private func attach(_ task: BGContinuedProcessingTask) {
    guard let id = replyId, task.identifier == taskPrefix + id else {
      task.setTaskCompleted(success: false)
      return
    }
    continuedTask = task
    submittedIdentifier = nil
    task.progress.totalUnitCount = -1
    task.progress.completedUnitCount = Int64(receivedCharacters)
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async { self?.expire(id: id) }
    }
    endAssertion()
  }

  private func report(_ characters: Int) {
    receivedCharacters = max(receivedCharacters, characters)
    if #available(iOS 26.0, *),
       let task = continuedTask as? BGContinuedProcessingTask, receivedCharacters > 0 {
      task.progress.completedUnitCount = Int64(receivedCharacters)
      task.updateTitle("Ollama Chat", subtitle: "Получено символов: \(receivedCharacters)")
    }
  }

  private func expire(id: String) {
    guard replyId == id else { return }
    channel?.invokeMethod("interrupt", arguments: [
      "id": id, "reason": "iOS завершила фоновую работу над ответом.",
    ])
    finish(id: id, success: false)
  }

  private func finish(id: String, success: Bool) {
    guard replyId == id else { return }
    replyId = nil
    endAssertion()
    let task = continuedTask
    continuedTask = nil
    task?.expirationHandler = nil
    if let task {
      task.setTaskCompleted(success: success)
    } else if let identifier = submittedIdentifier {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
    submittedIdentifier = nil
  }

  private func endAssertion() {
    let current = assertion
    assertion = .invalid
    if current != .invalid { UIApplication.shared.endBackgroundTask(current) }
  }
}
