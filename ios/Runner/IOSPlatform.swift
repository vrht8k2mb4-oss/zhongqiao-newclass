import Flutter
import PhotosUI
import UIKit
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
           "identity", "pickup", "settings", "update"].contains(host) else { return false }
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
      case "openIOSRelease":
        let url = URL(string: "https://github.com/adnogpu/newclass/releases/tag/ios-unsigned")!
        UIApplication.shared.open(url, options: [:]) { result($0) }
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
      ])
    }
    return ["items": items]
  }

  // Redraws photos with a non-up orientation so Vision sees upright text.
  private static func normalized(_ image: UIImage) -> CGImage? {
    if image.imageOrientation == .up, let cg = image.cgImage { return cg }
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
    let redrawn = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: image.size)) }
    return redrawn.cgImage
  }
}

