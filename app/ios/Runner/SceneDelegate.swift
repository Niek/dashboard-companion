import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if ProcessInfo.processInfo.isiOSAppOnMac, let windowScene = scene as? UIWindowScene {
      windowScene.sizeRestrictions?.minimumSize.width = 320
    }
  }
}
