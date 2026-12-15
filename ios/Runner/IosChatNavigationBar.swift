import Flutter
import UIKit

final class IosChatNavigationBarFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    IosChatNavigationBar(frame: frame, viewId: viewId, options: args as? [String: Any] ?? [:], messenger: messenger)
  }
}

private final class IosChatNavigationBar: NSObject, FlutterPlatformView {
  private let container: UIView
  private let bar = UINavigationBar()
  private let item = UINavigationItem()
  private let model = UIButton(type: .system)
  private let channel: FlutterMethodChannel

  private lazy var history = UIBarButtonItem(
    image: UIImage(systemName: "list.bullet"), style: .plain, target: self, action: #selector(openHistory)
  )
  private lazy var compose = UIBarButtonItem(
    image: UIImage(systemName: "square.and.pencil"), style: .plain, target: self, action: #selector(newChat)
  )
  private let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: nil)

  init(frame: CGRect, viewId: Int64, options: [String: Any], messenger: FlutterBinaryMessenger) {
    container = UIView(frame: frame)
    channel = FlutterMethodChannel(name: "ollama_chat/ios_chat_navigation/\(viewId)", binaryMessenger: messenger)
    super.init()

    bar.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(bar)
    NSLayoutConstraint.activate([
      bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      bar.topAnchor.constraint(equalTo: container.topAnchor),
      bar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    let appearance = UINavigationBarAppearance()
    appearance.configureWithTransparentBackground()
    bar.standardAppearance = appearance
    bar.scrollEdgeAppearance = appearance
    bar.compactAppearance = appearance
    bar.tintColor = .label

    history.accessibilityLabel = "История чатов"
    compose.accessibilityLabel = "Новый чат"
    more.accessibilityLabel = "Действия чата"
    if #available(iOS 26.0, *) {
      compose.sharesBackground = false
    }

    model.tintColor = .label
    model.titleLabel?.adjustsFontForContentSizeCategory = true
    model.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    model.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    model.addTarget(self, action: #selector(pickModel), for: .touchUpInside)
    item.titleView = model
    item.leftBarButtonItem = history
    item.rightBarButtonItems = [compose, more]
    bar.setItems([item], animated: false)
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

  func view() -> UIView { container }

  @objc private func openHistory() { send("history") }
  @objc private func newChat() { send("compose") }
  @objc private func pickModel() { send("model") }

  private func send(_ action: String) {
    channel.invokeMethod("action", arguments: action)
  }

  private func action(_ id: String, title: String, symbol: String, enabled: Bool = true) -> UIAction {
    UIAction(title: title, image: UIImage(systemName: symbol), attributes: enabled ? [] : .disabled) { [weak self] _ in
      self?.send(id)
    }
  }

  private func apply(_ options: [String: Any]) {
    container.overrideUserInterfaceStyle = (options["dark"] as? Bool == true) ? .dark : .light
    compose.isEnabled = options["canCompose"] as? Bool == true

    let title = options["title"] as? String ?? "Ollama Chat"
    let fullTitle = options["fullTitle"] as? String ?? title
    let status = options["status"] as? String
    let canPick = options["canPick"] as? Bool == true
    item.title = title
    model.accessibilityLabel = canPick ? "Модель: \(fullTitle)" : fullTitle
    model.accessibilityValue = status
    model.isUserInteractionEnabled = canPick
    model.accessibilityTraits = canPick ? .button : .header

    var configuration = UIButton.Configuration.plain()
    configuration.title = title
    configuration.titleLineBreakMode = .byTruncatingTail
    configuration.subtitle = status
    configuration.subtitleLineBreakMode = .byTruncatingTail
    configuration.titleAlignment = .center
    configuration.baseForegroundColor = .label
    configuration.contentInsets = .zero
    if canPick {
      configuration.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2))
      configuration.imagePlacement = .trailing
      configuration.imagePadding = 5
    }
    configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var adjusted = attributes
      adjusted.font = UIFont.preferredFont(forTextStyle: .headline)
      return adjusted
    }
    configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var adjusted = attributes
      adjusted.font = UIFont.preferredFont(forTextStyle: .caption2)
      adjusted.foregroundColor = .secondaryLabel
      return adjusted
    }
    model.configuration = configuration
    model.invalidateIntrinsicContentSize()

    var actions = [
      action("generation", title: "Настройки чата", symbol: "slider.horizontal.3", enabled: options["canConfigure"] as? Bool == true),
      action("settings", title: "Настройки приложения", symbol: "gearshape"),
    ]
    if status != nil {
      actions.append(action("reconnect", title: "Проверить SSH", symbol: "lock.shield", enabled: options["canReconnect"] as? Bool == true))
    }
    more.menu = UIMenu(children: actions)
  }
}
