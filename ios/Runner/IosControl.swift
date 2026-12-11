import Flutter
import UIKit

final class IosControlFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    IosControl(frame: frame, viewId: viewId, options: args as? [String: Any] ?? [:], messenger: messenger)
  }
}

private final class IosControl: NSObject, FlutterPlatformView {
  private let button: UIButton
  private let channel: FlutterMethodChannel

  init(frame: CGRect, viewId: Int64, options: [String: Any], messenger: FlutterBinaryMessenger) {
    button = UIButton(type: .system)
    button.frame = frame
    channel = FlutterMethodChannel(name: "ollama_chat/ios_control/\(viewId)", binaryMessenger: messenger)
    super.init()

    button.addTarget(self, action: #selector(press), for: .touchUpInside)
    apply(options)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "configure", let options = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.apply(options)
      result(nil)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView { button }

  @objc private func press() {
    channel.invokeMethod("press", arguments: nil)
  }

  private func apply(_ options: [String: Any]) {
    let title = options["title"] as? String
    let symbol = (options["symbol"] as? String).flatMap { UIImage(systemName: $0) }
    let prominent = options["prominent"] as? Bool ?? false
    let dark = options["dark"] as? Bool ?? false
    button.isEnabled = options["enabled"] as? Bool ?? true
    button.accessibilityLabel = options["label"] as? String
    button.overrideUserInterfaceStyle = dark ? .dark : .light

    var configuration: UIButton.Configuration
    if #available(iOS 26.0, *) {
      configuration = prominent ? .prominentGlass() : .glass()
    } else {
      configuration = prominent ? .filled() : .borderedTinted()
    }
    configuration.title = title
    configuration.titleLineBreakMode = .byTruncatingTail
    configuration.image = symbol
    configuration.imagePlacement = title == nil ? .leading : .trailing
    configuration.imagePadding = 5
    configuration.cornerStyle = .capsule
    configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: title == nil ? 0 : 10, bottom: 0, trailing: title == nil ? 0 : 10)
    configuration.baseForegroundColor = prominent ? nil : .label
    if prominent {
      configuration.baseBackgroundColor = UIColor(red: 0.16, green: 0.38, blue: 0.33, alpha: 1)
    }
    button.configuration = configuration
  }
}
