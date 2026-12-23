import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var platform: IOSPlatform?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    LegacyCleanup.run()
    IOSBackground.registerBackground()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.applicationRegistrar
    let messenger = registrar.messenger()
    // Native Liquid Glass backdrops and the system icon-only tab bar.
    registrar.register(
      LiquidGlassViewFactory(messenger: messenger),
      withId: "newclass/liquid_glass")
    registrar.register(
      NativeTabBarViewFactory(messenger: messenger),
      withId: "newclass/native_tab_bar")
    platform = IOSPlatform(messenger: messenger)
  }

  func resumeServices() {
    platform?.resume()
  }
}
