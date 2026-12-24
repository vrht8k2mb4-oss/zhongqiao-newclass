import Flutter
import PhotosUI
import UIKit
import UserNotifications
import Vision

enum IOSPresentation {
  static func top() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    var view = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
    while let next = view?.presentedViewController { view = next }
    return view
  }
}

enum IOSLaunch {
  private static var pending: String?
  private static var channel: FlutterMethodChannel?

  static func attach(_ messenger: FlutterBinaryMessenger) {
    channel = nil
    let launch = FlutterMethodChannel(name: "newclass/launch", binaryMessenger: messenger)
    launch.setMethodCallHandler { call, result in
      guard call.method == "ready" else { result(FlutterMethodNotImplemented); return }
      channel = launch
      let initial = pending
      pending = nil
      result(initial)
    }
  }

  // Scene callbacks may arrive before the Flutter navigator has a listener.
  @discardableResult static func receive(_ raw: String?) -> Bool {
    guard let raw, raw.utf8.count < 4096, let url = URL(string: raw), url.scheme == "newclass",
          let host = url.host, url.user == nil, url.password == nil, url.port == nil,
          ["schedule", "week", "study", "tasks", "calendar", "cat", "changes", "electricity",
           "identity", "pickup", "settings"].contains(host) else { return false }
    if let channel { channel.invokeMethod("open", arguments: raw) }
    else { pending = raw }
    return true
  }
}

@MainActor
final class IOSPlatform {
  private let native: FlutterMethodChannel
  private let files: IOSFiles
  private let campus = IOSCampus()
  private let qr: IOSQR
  private let background: IOSBackground
  private let widgets: IOSWidgets
  private let timetableOCR: IOSTimetableOCR

  init(messenger: FlutterBinaryMessenger) {
    native = FlutterMethodChannel(name: "newclass/native", binaryMessenger: messenger)
    background = IOSBackground(messenger: messenger)
    widgets = IOSWidgets(messenger: messenger)
    files = IOSFiles(messenger: messenger)
    qr = IOSQR(messenger: messenger)
    timetableOCR = IOSTimetableOCR()
    IOSLaunch.attach(messenger)
    native.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "appVersion":
        let info = Bundle.main.infoDictionary ?? [:]
        #if NEWCLASS_EXTENDED
        let extended = true
        #else
        let extended = false
        #endif
        result(["name": info["CFBundleShortVersionString"] as? String ?? "",
                "code": Int(info["CFBundleVersion"] as? String ?? "") ?? 0,
                "extended": extended] as [String: Any])
      case "clearCourseReminders":
        // No course notifications are scheduled by the current build; clear
        // any pending or delivered reminders left by older versions too.
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        result(nil)
      case "pickTimetableImage":
        self.timetableOCR.pick(result)
      default:
        if self.files.handle(call, result: result) || self.campus.handle(call, result: result)
          || self.background.handle(call, result: result) { return }
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func resume() {
    IOSBackground.submit()
    files.resume()
  }
}

final class IOSTimetableOCR: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
  private var pending: FlutterResult?
  private weak var picker: UIViewController?
  private let queue = DispatchQueue(label: "newclass.timetable.ocr", qos: .userInitiated)

  func pick(_ result: @escaping FlutterResult) {
    guard pending == nil else {
      result(FlutterError(code: "busy", message: "正在识别上一张图片，请稍候", details: nil))
      return
    }
    guard let host = IOSPresentation.top(), host.viewIfLoaded?.window != nil,
          !host.isBeingDismissed, host.presentedViewController == nil else {
      result(FlutterError(code: "busy", message: "当前无法打开相册，请稍后重试", details: nil))
      return
    }
    pending = result
    var config = PHPickerConfiguration()
    config.filter = .images
    config.selectionLimit = 1
    let controller = PHPickerViewController(configuration: config)
    controller.delegate = self
    controller.presentationController?.delegate = self
    picker = controller
    host.present(controller, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    guard picker === self.picker else { return }
    self.picker = nil
    picker.dismiss(animated: true)
    guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else {
      finish(nil)
      return
    }
    provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
      guard let self else { return }
      guard let image = object as? UIImage else {
        DispatchQueue.main.async {
          self.finish(FlutterError(code: "ocr", message: "无法读取所选图片，请重试", details: nil))
        }
        return
      }
      self.queue.async {
        let payload = Self.recognize(image)
        DispatchQueue.main.async { self.finish(payload) }
      }
    }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if presentationController.presentedViewController === picker { finish(nil) }
  }

  private func finish(_ value: Any?) {
    let reply = pending
    pending = nil
    picker = nil
    reply?(value)
  }

  // On-device OCR with Vision (zh-Hans + en-US). Coordinates are normalized
  // 0..1 with a top-left origin, matching the Dart OCR parser.
  private static func recognize(_ image: UIImage) -> Any {
    guard let cg = normalized(image) else {
      return FlutterError(code: "ocr", message: "图片无效，请重新选择", details: nil)
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = false
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    do {
      try handler.perform([request])
    } catch {
      return FlutterError(code: "ocr", message: "文字识别失败，请重试", details: nil)
    }
    var items: [[String: Any]] = []
    for observation in request.results ?? [] {
      guard let candidate = observation.topCandidates(1).first else { continue }
      let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
      if text.isEmpty { continue }
      let box = observation.boundingBox
      items.append([
        "text": text,
        "x": Double(box.minX),
        "y": Double(1 - box.maxY),
        "w": Double(box.width),
        "h": Double(box.height),
        "confidence": Double(candidate.confidence),
      ])
    }
    return ["items": items]
  }

  // The longest side is capped before Vision runs: a full-resolution camera
  // photo otherwise costs a lot of memory and time for no OCR benefit. Images
  // are never upscaled, and redrawing bakes any EXIF orientation into the
  // pixels so Vision always sees upright text. Called on the OCR background
  // queue from `recognize`.
  private static let maxPixelSide: CGFloat = 3000

  private static func normalized(_ image: UIImage) -> CGImage? {
    let pixelWidth = image.size.width * image.scale
    let pixelHeight = image.size.height * image.scale
    let longest = max(pixelWidth, pixelHeight)
    // Fast path: already upright and within the cap.
    if image.imageOrientation == .up, let cg = image.cgImage,
       max(cg.width, cg.height) <= Int(maxPixelSide) {
      return cg
    }
    guard longest > 0, pixelWidth.isFinite, pixelHeight.isFinite else {
      return image.cgImage
    }
    let ratio = longest > maxPixelSide ? maxPixelSide / longest : 1
    let target = CGSize(
      width: max(1, (pixelWidth * ratio).rounded()),
      height: max(1, (pixelHeight * ratio).rounded()))
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: target, format: format)
    let redrawn = renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: target))
    }
    return redrawn.cgImage
  }
}

// MARK: - Liquid Glass and native tab bar platform views
//
// Flutter cannot draw Apple's Liquid Glass material itself, so `LiquidGlass`
// hosts one of these views as a backdrop behind its Flutter content:
//   • iOS 26+: `UIVisualEffectView` with `UIGlassEffect` — the system Liquid
//     Glass material (the UIKit API behind SwiftUI's `.glassEffect`) shaped by
//     `cornerConfiguration`.
//   • iOS 15–25: the system `.systemUltraThinMaterial` blur.
//   • Reduce Transparency: an opaque fill in the Flutter theme's surface color.
// High contrast, Reduce Motion and the app's "液态玻璃" switch are resolved in
// Dart before this view is created (it falls back to an opaque box there).
//
// The main bottom bar is a real `UITabBar`: SF Symbols, the selected state, the
// VoiceOver label and (with the iOS 26 SDK) the floating Liquid Glass bar with
// its drag lens all come from UIKit. No appearance is set while glass is on —
// assigning any `UITabBarAppearance` would opt out of the system look.

private extension UIColor {
  /// Flutter sends colors as 0xAARRGGBB ints (`Color.toARGB32()`).
  convenience init(newclassARGB value: Int) {
    let a = CGFloat((value >> 24) & 0xFF) / 255
    let r = CGFloat((value >> 16) & 0xFF) / 255
    let g = CGFloat((value >> 8) & 0xFF) / 255
    let b = CGFloat(value & 0xFF) / 255
    self.init(red: r, green: g, blue: b, alpha: a)
  }
}

private func newclassCGFloat(_ value: Any?, _ fallback: CGFloat = 0) -> CGFloat {
  (value as? NSNumber).map { CGFloat(truncating: $0) } ?? fallback
}

private func newclassColor(_ value: Any?) -> UIColor? {
  guard let number = value as? NSNumber else { return nil }
  return UIColor(newclassARGB: number.intValue)
}

private func newclassInterfaceStyle(_ value: Any?) -> UIUserInterfaceStyle {
  switch value as? String {
  case "dark": return .dark
  case "light": return .light
  default: return .unspecified
  }
}

// MARK: LiquidGlass backdrop

final class LiquidGlassViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    LiquidGlassPlatformView(frame: frame, arguments: args as? [String: Any] ?? [:])
  }
}

/// Decorative material only. `LiquidGlass` stacks its Flutter content above
/// this view, so taps and scrolling stay with Flutter.
final class LiquidGlassPlatformView: NSObject, FlutterPlatformView {
  private let backdrop: LiquidGlassBackdropView

  init(frame: CGRect, arguments: [String: Any]) {
    backdrop = LiquidGlassBackdropView(frame: frame, arguments: arguments)
    super.init()
  }

  func view() -> UIView { backdrop }
}

final class LiquidGlassBackdropView: UIView {
  private let effectView = UIVisualEffectView(effect: nil)
  private let solidView = UIView()
  private let radius: CGFloat
  private let style: String
  private let fallbackColor: UIColor
  private var reduceTransparencyObserver: NSObjectProtocol?

  init(frame: CGRect, arguments: [String: Any]) {
    radius = max(0, newclassCGFloat(arguments["radius"], 20))
    style = arguments["style"] as? String ?? "regular"
    fallbackColor = newclassColor(arguments["fallbackColor"]) ?? .secondarySystemBackground
    super.init(frame: frame)

    backgroundColor = .clear
    isOpaque = false
    // Follow the Flutter theme, not only the system setting: the app can use
    // a palette whose brightness differs from the device appearance.
    overrideUserInterfaceStyle = newclassInterfaceStyle(arguments["brightness"])

    effectView.frame = bounds
    effectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(effectView)

    solidView.frame = bounds
    solidView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    solidView.backgroundColor = fallbackColor
    solidView.layer.cornerRadius = radius
    solidView.layer.cornerCurve = .continuous
    solidView.clipsToBounds = true
    solidView.isHidden = true
    addSubview(solidView)

    applyMaterial()
    applyAccessibility()

    // The setting can change while the app is open (Settings → Accessibility).
    reduceTransparencyObserver = NotificationCenter.default.addObserver(
      forName: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.applyAccessibility()
    }
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    if let reduceTransparencyObserver {
      NotificationCenter.default.removeObserver(reduceTransparencyObserver)
    }
  }

  private func applyMaterial() {
    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: style == "clear" ? .clear : .regular)
      glass.isInteractive = false
      effectView.effect = glass
      // A glass effect ignores layer.cornerRadius on iOS 26; its shape comes
      // from the corner configuration instead.
      effectView.cornerConfiguration = .corners(radius: .fixed(radius))
    } else {
      effectView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
      effectView.layer.cornerRadius = radius
      effectView.layer.cornerCurve = .continuous
      effectView.clipsToBounds = true
    }
  }

  private func applyAccessibility() {
    let reduced = UIAccessibility.isReduceTransparencyEnabled
    effectView.isHidden = reduced
    solidView.isHidden = !reduced
  }
}

// MARK: Native UITabBar

final class NativeTabBarViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    NativeTabBarPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args as? [String: Any] ?? [:],
      messenger: messenger)
  }
}

final class NativeTabBarPlatformView: NSObject, FlutterPlatformView {
  private let container: NativeTabBarContainer
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments: [String: Any],
    messenger: FlutterBinaryMessenger
  ) {
    container = NativeTabBarContainer(frame: frame, arguments: arguments)
    channel = FlutterMethodChannel(
      name: "newclass/native_tab_bar_\(viewId)",
      binaryMessenger: messenger)
    super.init()

    container.onSelected = { [weak self] index in
      self?.channel.invokeMethod("onSelected", arguments: index)
    }
    container.onPreferredHeightChanged = { [weak self] height in
      self?.channel.invokeMethod("onHeightChanged", arguments: Double(height))
    }
    container.onReduceTransparencyChanged = { [weak self] reduced in
      self?.channel.invokeMethod("onReduceTransparencyChanged", arguments: reduced)
    }

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "setSelectedIndex":
        if let index = (call.arguments as? NSNumber)?.intValue {
          self.container.select(index: index)
        }
        result(nil)
      case "preferredHeight":
        result(Double(self.container.preferredHeight))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func view() -> UIView { container }
}

/// A standalone `UITabBar` inside a Flutter platform view.
///
/// On iOS 26 UIKit draws the floating Liquid Glass bar, its selection lens and
/// the finger-tracking highlight about 62 pt tall, and lets the glass spill a
/// little outside the bar's own bounds. Flutter's slot is therefore 96 pt tall
/// with the bar centred in it. Older systems keep the classic 49 pt bar plus the
/// bottom safe area. Flutter is told which height to reserve and PageView-style
/// page padding follows it through the scaffold's `extendBody` inset.
final class NativeTabBarContainer: UIView, UITabBarDelegate {
  var onSelected: ((Int) -> Void)?
  var onPreferredHeightChanged: ((CGFloat) -> Void)?
  var onReduceTransparencyChanged: ((Bool) -> Void)?

  private let tabBar = UITabBar()
  private var centerYConstraint: NSLayoutConstraint?
  private var bottomConstraint: NSLayoutConstraint?
  private var heightConstraint: NSLayoutConstraint?
  private var lastReportedHeight: CGFloat = 0
  private var items: [UITabBarItem] = []
  private let glassEnabled: Bool
  private let selectedColor: UIColor?
  private let unselectedColor: UIColor?
  private let opaqueColor: UIColor
  private var reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
  private var opaqueApplied = false
  private var reduceTransparencyObserver: NSObjectProtocol?

  init(frame: CGRect, arguments: [String: Any]) {
    glassEnabled = (arguments["glass"] as? Bool) ?? true
    selectedColor = newclassColor(arguments["selectedColor"])
    unselectedColor = newclassColor(arguments["unselectedColor"])
    opaqueColor = newclassColor(arguments["backgroundColor"]) ?? .systemBackground
    super.init(frame: frame)

    backgroundColor = .clear
    isOpaque = false
    overrideUserInterfaceStyle = newclassInterfaceStyle(arguments["brightness"])

    tabBar.delegate = self
    tabBar.translatesAutoresizingMaskIntoConstraints = false
    addSubview(tabBar)

    let centerY = tabBar.centerYAnchor.constraint(equalTo: centerYAnchor)
    let bottom = tabBar.bottomAnchor.constraint(equalTo: bottomAnchor)
    let height = tabBar.heightAnchor.constraint(equalToConstant: 49)
    centerYConstraint = centerY
    bottomConstraint = bottom
    heightConstraint = height
    NSLayoutConstraint.activate([
      tabBar.leadingAnchor.constraint(equalTo: leadingAnchor),
      tabBar.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])

    applyItems(arguments["items"] as? [[String: Any]] ?? [])
    applyAppearance()
    applyBarLayout()
    if let selected = (arguments["selected"] as? NSNumber)?.intValue {
      select(index: selected)
    }

    // Reduce Transparency can be toggled while the app is open. UIKit's
    // system material/glass normally follows it, but this bar must also stay
    // readable when the custom appearance was already installed.
    reduceTransparencyObserver = NotificationCenter.default.addObserver(
      forName: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.reduceTransparencyDidChange()
    }
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    if let reduceTransparencyObserver {
      NotificationCenter.default.removeObserver(reduceTransparencyObserver)
    }
  }

  /// Height Flutter should reserve for the platform view.
  var preferredHeight: CGFloat {
    // The glass bar is about 62 pt tall and spills its rim/lens outside its
    // bounds; 96 pt keeps that spill inside the platform view.
    if usesFloatingGlass { return 96 }
    return 49 + safeAreaInsets.bottom
  }

  /// iOS 26's floating Liquid Glass layout, used only while the system glass is
  /// actually shown. Glass off, Reduce Transparency, high contrast or Reduce
  /// Motion fall back to the classic opaque full-width bar instead of leaving a
  /// small opaque pill floating in the middle of the 96 pt glass slot.
  private var usesFloatingGlass: Bool {
    if #available(iOS 26.0, *) { return glassEnabled && !reduceTransparency }
    return false
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    reportPreferredHeightIfNeeded()
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    applyBarLayout()
    reportPreferredHeightIfNeeded()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    applyBarLayout()
    // The safe area is only resolved once the view is in a window; report
    // after the first layout pass so Dart does not keep a stale slot height.
    DispatchQueue.main.async { [weak self] in
      self?.applyBarLayout()
      self?.reportPreferredHeightIfNeeded()
    }
  }

  func select(index: Int) {
    guard items.indices.contains(index), tabBar.selectedItem !== items[index] else { return }
    // Setting `selectedItem` from code does not call `tabBar(_:didSelect:)`, so
    // a selection pushed from Dart never echoes back.
    tabBar.selectedItem = items[index]
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    onSelected?(item.tag)
  }

  private func reduceTransparencyDidChange() {
    let reduced = UIAccessibility.isReduceTransparencyEnabled
    guard reduced != reduceTransparency else { return }
    reduceTransparency = reduced
    applyAppearance()
    applyBarLayout()
    reportPreferredHeightIfNeeded()
    // Turning it off while glass is enabled: Dart replaces this platform view
    // with a fresh UITabBar that has never had a custom appearance, which is
    // what reliably brings the system Liquid Glass bar back.
    onReduceTransparencyChanged?(reduced)
  }

  private func applyBarLayout() {
    NSLayoutConstraint.deactivate(
      [centerYConstraint, bottomConstraint, heightConstraint].compactMap { $0 })
    if usesFloatingGlass {
      // The system bar supplies its own floating height; centre it in the slot.
      centerYConstraint?.isActive = true
    } else {
      // Classic bar: 49 pt of content with its background running under the
      // home indicator; UITabBar keeps the items above its own safe area.
      bottomConstraint?.isActive = true
      heightConstraint?.constant = 49 + safeAreaInsets.bottom
      heightConstraint?.isActive = true
    }
  }

  private func reportPreferredHeightIfNeeded() {
    let height = preferredHeight
    guard abs(height - lastReportedHeight) > 0.5 else { return }
    lastReportedHeight = height
    onPreferredHeightChanged?(height)
  }

  private func applyItems(_ raw: [[String: Any]]) {
    items = raw.enumerated().map { index, item in
      let label = item["label"] as? String ?? ""
      let names = (item["fallbacks"] as? [String]) ?? []
      let symbolName = names.first { UIImage(systemName: $0) != nil } ?? "circle"
      let image = UIImage(systemName: symbolName)
      var selectedImage: UIImage?
      if let selectedName = item["selectedSymbol"] as? String {
        selectedImage = UIImage(systemName: selectedName) ?? image
      }
      let tabItem = UITabBarItem(title: nil, image: image, selectedImage: selectedImage)
      tabItem.tag = index
      // The bar has no visible titles, so VoiceOver gets the destination name
      // from the accessibility label instead.
      tabItem.accessibilityLabel = label
      if let id = item["id"] as? String {
        tabItem.accessibilityIdentifier = "main-\(id)"
      }
      if let badge = item["badge"] as? String, !badge.isEmpty {
        tabItem.badgeValue = badge
      }
      return tabItem
    }
    tabBar.setItems(items, animated: false)
  }

  private func applyAppearance() {
    if let selectedColor { tabBar.tintColor = selectedColor }
    if let unselectedColor { tabBar.unselectedItemTintColor = unselectedColor }

    // "液态玻璃" off / high contrast / Reduce Motion / Reduce Transparency:
    // a plain opaque system tab bar in the Flutter surface color. On iOS 26,
    // assigning an appearance is exactly what opts the bar out of Liquid Glass.
    guard !glassEnabled || reduceTransparency else {
      if opaqueApplied {
        // Best effort while Dart swaps in a fresh bar. Assigning a default
        // appearance is not guaranteed to bring Liquid Glass back on iOS 26,
        // which is why the Dart side recreates the platform view.
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
        opaqueApplied = false
      }
      return
    }
    let appearance = UITabBarAppearance()
    appearance.configureWithOpaqueBackground()
    appearance.backgroundColor = opaqueColor
    let itemAppearance = UITabBarItemAppearance()
    if let selectedColor { itemAppearance.selected.iconColor = selectedColor }
    if let unselectedColor { itemAppearance.normal.iconColor = unselectedColor }
    appearance.stackedLayoutAppearance = itemAppearance
    appearance.inlineLayoutAppearance = itemAppearance
    appearance.compactInlineLayoutAppearance = itemAppearance
    tabBar.standardAppearance = appearance
    tabBar.scrollEdgeAppearance = appearance
    opaqueApplied = true
  }
}
