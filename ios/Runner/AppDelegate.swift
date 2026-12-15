import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let generationBackground = GenerationBackground()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    generationBackground.registerContinuations()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OllamaChatIOS") else {
      return
    }
    registrar.register(
      IosChatNavigationBarFactory(messenger: registrar.messenger()),
      withId: "ollama_chat/ios_chat_navigation"
    )
    generationBackground.connect(to: registrar.messenger())

    let storageChannel = FlutterMethodChannel(name: "ollama_chat/storage", binaryMessenger: registrar.messenger())
    storageChannel.setMethodCallHandler { call, result in
      guard call.method == "databaseDirectory" else {
        result(FlutterMethodNotImplemented)
        return
      }
      do {
        let files = FileManager.default
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var directory = support.appendingPathComponent("OllamaChat", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        result(directory.path)
      } catch {
        result(FlutterError(code: "LOCAL_STORAGE", message: "Could not prepare local chat storage.", details: nil))
      }
    }
  }
}
