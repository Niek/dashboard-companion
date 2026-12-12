import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let discovery = HomeAssistantDiscovery()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(name: "dashboard/discovery",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    discovery.didChange = { channel.invokeMethod("found", arguments: $0) }
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "start": self?.discovery.start()
      case "stop": self?.discovery.stop()
      default: result(FlutterMethodNotImplemented); return
      }
      result(nil)
    }
  }
}

final class HomeAssistantDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private struct Entry {
    let name: String
    let url: String
    let version: String
    let externalURL: URL?
  }

  private let browser = NetServiceBrowser()
  private var services: [NetService] = []
  private var entriesByService: [String: Entry] = [:]
  private var isBrowsing = false
  var didChange: (([[String: String]]) -> Void)?

  func start() {
    publish()
    guard !isBrowsing else { return }
    isBrowsing = true
    browser.delegate = self
    browser.searchForServices(ofType: "_home-assistant._tcp.", inDomain: "local.")
  }

  func stop() {
    browser.stop()
    for service in services { service.stop() }
    services.removeAll()
    entriesByService.removeAll()
    isBrowsing = false
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    services.append(service)
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    services.removeAll { $0 == service }
    if entriesByService.removeValue(forKey: service.name) != nil {
      publish()
    }
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
    isBrowsing = false
  }

  func netServiceDidResolveAddress(_ service: NetService) {
    guard isBrowsing, services.contains(service), service.port > 0 else { return }
    let values = service.txtRecordData().map(NetService.dictionary(fromTXTRecord:)) ?? [:]
    func value(_ name: String) -> String? {
      values[name].flatMap { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .flatMap { $0.isEmpty ? nil : $0 }
    }

    let resolvedIP = Self.ipv4Address(from: service.addresses)
    let fallbackHost = resolvedIP ?? service.hostName?.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    let fallbackLocal = fallbackHost.flatMap { URL(string: "http://\($0):\(service.port)") }

    let externalURL = value("external_url").flatMap { URL(string: $0) }
    let txtInternal = value("internal_url").flatMap { URL(string: $0) }
    let baseURL = value("base_url").flatMap { URL(string: $0) }

    // Prefer resolved numeric IP over http://*.local to skip per-connection mDNS lookup latency.
    let internalURL: URL?
    if let txtInternal, txtInternal.scheme?.lowercased() == "http",
       txtInternal.host?.lowercased().hasSuffix(".local") == true, let fallbackLocal {
      internalURL = fallbackLocal
    } else {
      internalURL = txtInternal ?? fallbackLocal
    }

    guard let chosenURL = internalURL ?? externalURL ?? baseURL else { return }
    entriesByService[service.name] = Entry(
      name: value("location_name") ?? service.name,
      url: chosenURL.absoluteString,
      version: value("version") ?? "",
      externalURL: externalURL
    )
    publish()
  }

  private func publish() {
    var seen = Set<String>()
    let list: [[String: String]] = entriesByService.values.compactMap { entry in
      guard seen.insert(entry.url.lowercased()).inserted else { return nil }
      return ["name": entry.name, "url": entry.url, "version": entry.version,
              "external": entry.externalURL?.absoluteString ?? ""]
    }
    didChange?(list)
  }

  private static func ipv4Address(from addresses: [Data]?) -> String? {
    guard let addresses else { return nil }
    for data in addresses {
      var ip: String?
      data.withUnsafeBytes { raw in
        guard let addr = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self),
              addr.pointee.sa_family == sa_family_t(AF_INET) else { return }
        var sin = raw.loadUnaligned(as: sockaddr_in.self)
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        if inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
          ip = String(cString: buffer)
        }
      }
      if let ip { return ip }
    }
    return nil
  }
}
