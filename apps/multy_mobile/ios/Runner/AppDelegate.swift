import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // XMPP bridge channel. Mirrors the Kotlin implementation on
    // Android. The Swift side is not wired to a real XMPP library
    // yet — every call throws a not-implemented error so the Flutter
    // layer sees a clear "iOS XMPP not ready" rather than a silent
    // hang. Replacing this with a real XMPP client (XMPPFramework,
    // or a Swift-native one) is the remaining iOS work.
    let registry = engineBridge.pluginRegistry
    guard let registrar = registry.registrar(forPlugin: "MultyXmppBridge") else { return }
    let channel = FlutterMethodChannel(
      name: "cl.ried.multyx/xmpp",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { (call, result) in
      result(FlutterError(
        code: "not_implemented",
        message: "iOS XMPP bridge is not implemented yet. See AppDelegate.swift.",
        details: call.method
      ))
    }
  }
}
