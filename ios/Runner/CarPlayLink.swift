#if HOLDFAST_CARPLAY
import Flutter
import Foundation

/// The line between the app and the CarPlay screen: the Swift twin of
/// CarLink.kt, speaking the same `holdfast/car` channel to
/// lib/car/car_link.dart.
///
/// The trip, the hazards and every decision live in the Flutter app. It
/// sends what to show, and the last of each is kept here for a car that
/// connects later. Everything runs on the main thread.
final class CarPlayLink {
  static let shared = CarPlayLink()

  private(set) var phoneOpen = false
  private(set) var now: CarNow?
  private(set) var route: [CarPoint] = []
  private(set) var hazards: [CarHazard] = []
  private(set) var streets: CarStreets?

  /// Told which message changed something.
  var onChange: ((String) -> Void)?

  private var channel: FlutterMethodChannel?
  private var carHere = false

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "holdfast/car", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      result(self.receive(call.method, call.arguments) ? self.carHere : FlutterMethodNotImplemented)
    }
    self.channel = channel
  }

  func carConnected(_ on: Bool) {
    carHere = on
    channel?.invokeMethod("connected", arguments: on)
  }

  /// Asks the phone for something; answered with nil, or why not.
  func ask(_ method: String, _ arguments: Any? = nil, done: @escaping (Any?) -> Void = { _ in }) {
    guard let channel, phoneOpen else { return done("Open Holdfast on your iPhone first.") }
    channel.invokeMethod(method, arguments: arguments) { answer in
      if answer is FlutterError {
        done("That didn't work. Try again.")
      } else if let answer = answer as? NSObject, answer === FlutterMethodNotImplemented {
        done("Holdfast is still starting. Try again.")
      } else {
        done(answer is NSNull ? nil : answer)
      }
    }
  }

  private func receive(_ method: String, _ arguments: Any?) -> Bool {
    let map = arguments as? [String: Any]
    switch method {
    case "attached": phoneOpen = true
    case "detached":
      phoneOpen = false
      now = nil
      route = []
      hazards = []
      streets = nil
    case "now": now = map.map(CarNow.init)
    case "route": route = CarPoint.list(map?["line"])
    case "hazards": hazards = (arguments as? [[String: Any]] ?? []).map(CarHazard.init)
    case "streets": streets = map.map(CarStreets.init)
    default: return false
    }
    onChange?(method)
    return true
  }
}

struct CarPoint {
  let lat: Double
  let lon: Double

  /// Latitude, longitude, latitude, longitude…
  static func list(_ value: Any?) -> [CarPoint] {
    guard let data = (value as? FlutterStandardTypedData)?.data else { return [] }
    let numbers = data.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
    return stride(from: 0, to: numbers.count - 1, by: 2).map { CarPoint(lat: numbers[$0], lon: numbers[$0 + 1]) }
  }
}

/// What the phone says, once a position (see lib/car/car_frame.dart).
struct CarNow {
  enum Mode: String { case looking, guiding, offRoute, arrived }
  enum State: String { case clear, soon, now }

  struct Turn {
    let kind: String
    let text: String
    let meters: Double

    init?(_ value: Any?) {
      guard let map = value as? [String: Any] else { return nil }
      kind = map["turn"] as? String ?? "straight"
      text = map["text"] as? String ?? ""
      meters = map["meters"] as? Double ?? 0
    }
  }

  struct Ahead {
    let id: String
    let title: String
    let meters: Double

    init?(_ value: Any?) {
      guard let map = value as? [String: Any], let id = map["id"] as? String else { return nil }
      self.id = id
      title = map["title"] as? String ?? "Hazard ahead"
      meters = map["meters"] as? Double ?? 0
    }
  }

  let mode: Mode
  let at: CarPoint
  let known: Bool
  let heading: Double
  let kmh: Double?
  let state: State
  let headline: String
  let detail: String
  let destination: String
  let nightVision: Bool
  let along: Double
  let leftMeters: Double
  let leftSeconds: Double
  let next: Turn?
  let then: Turn?
  let alert: Ahead?

  init(_ map: [String: Any]) {
    func number(_ key: String) -> Double { (map[key] as? NSNumber)?.doubleValue ?? 0 }
    mode = Mode(rawValue: map["mode"] as? String ?? "") ?? .looking
    at = CarPoint(lat: number("lat"), lon: number("lon"))
    known = map["known"] as? Bool ?? false
    heading = number("heading")
    kmh = (map["kmh"] as? NSNumber)?.doubleValue
    state = State(rawValue: map["state"] as? String ?? "") ?? .clear
    headline = map["headline"] as? String ?? ""
    detail = map["detail"] as? String ?? ""
    destination = map["destination"] as? String ?? ""
    nightVision = map["nightVision"] as? Bool ?? false
    along = number("along")
    leftMeters = number("leftMeters")
    leftSeconds = number("leftSeconds")
    next = Turn(map["next"])
    then = Turn(map["then"])
    alert = Ahead(map["alert"])
  }
}

/// A hazard's ground, its cloud now, and where the cloud is in an hour.
struct CarHazard {
  let label: String
  let at: CarPoint
  let radius: Double
  let cloud: [CarPoint]
  let soon: [CarPoint]

  init(_ map: [String: Any]) {
    label = map["label"] as? String ?? ""
    at = CarPoint(lat: map["lat"] as? Double ?? 0, lon: map["lon"] as? Double ?? 0)
    radius = map["radius"] as? Double ?? 0
    cloud = CarPoint.list(map["cloud"])
    soon = CarPoint.list(map["soon"])
  }
}

/// The streets around you, as lines of three widths, and the main roads' names.
struct CarStreets {
  let street: [[CarPoint]]
  let road: [[CarPoint]]
  let highway: [[CarPoint]]
  let names: [(text: String, at: CarPoint)]

  init(_ map: [String: Any]) {
    func lines(_ key: String) -> [[CarPoint]] {
      guard let level = map[key] as? [String: Any],
        let data = (level["ends"] as? FlutterStandardTypedData)?.data
      else { return [] }
      let points = CarPoint.list(level["points"])
      var start = 0
      return data.withUnsafeBytes { Array($0.bindMemory(to: Int32.self)) }.map { end in
        defer { start = Int(end) }
        return Array(points[start..<Int(end)])
      }
    }
    street = lines("street")
    road = lines("road")
    highway = lines("highway")
    names = (map["names"] as? [[String: Any]] ?? []).map {
      ($0["name"] as? String ?? "", CarPoint(lat: $0["lat"] as? Double ?? 0, lon: $0["lon"] as? Double ?? 0))
    }
  }
}
#endif
