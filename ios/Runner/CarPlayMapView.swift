#if HOLDFAST_CARPLAY
import UIKit

/// The map behind CarPlay's controls: the streets around you, the clouds,
/// your road and you, the way you are heading up. The twin of CarMap.kt,
/// drawn from the directions data already on the phone.
///
/// Lines are kept in metres from a fixed point and scaled as they are drawn.
final class CarPlayMapView: UIView {
  private struct Look {
    let land, street, road, highway, text, halo, ink, route, casing, clear, soon, now, onField: UIColor

    func field(_ state: CarNow.State) -> UIColor {
      switch state {
      case .clear: return clear
      case .soon: return soon
      case .now: return now
      }
    }

    // The same colours as lib/map/map_palette.dart.
    static let dusk = Look(
      land: .hex(0x16302F), street: .hex(0x3A5759), road: .hex(0x54716F), highway: .hex(0x7D968F),
      text: .hex(0xCFDCD2), halo: .hex(0x12292B), ink: .hex(0xEAF1EA), route: .hex(0xFFF3C4),
      casing: .hex(0x0A1A1E), clear: .hex(0xA6DCC2), soon: .hex(0xFFB627), now: .hex(0xFF6F52), onField: .hex(0x0D2024))
    static let day = Look(
      land: .hex(0xDBE4D6), street: .white, road: .white, highway: .hex(0xF7D98A),
      text: .hex(0x294349), halo: .hex(0xE6EDE1), ink: .hex(0x10262B), route: .hex(0x17434F),
      casing: .white, clear: .hex(0x7CCFA8), soon: .hex(0xFFB627), now: .hex(0xFF6A4A), onField: .hex(0x0D2024))
    /// Night vision, chosen on the phone. Reds only.
    static let night = Look(
      land: .black, street: .hex(0x420A00), road: .hex(0x5E0E00), highway: .hex(0x8A1500),
      text: .hex(0xC41C00), halo: .black, ink: .hex(0xFF2200), route: .hex(0xFF2200),
      casing: .black, clear: .black, soon: .hex(0x1C0400), now: .hex(0x3D0900), onField: .hex(0xFF2200))
  }

  private struct Pose {
    var at: CGPoint
    var heading: Double
    var along: Double
    var scale: Double
  }

  private let link = CarPlayLink.shared
  private var origin: CarPoint?
  private var perLon = 1.0
  private var street = UIBezierPath()
  private var road = UIBezierPath()
  private var highway = UIBezierPath()
  private var route: [CGPoint] = []
  private var from: Pose?
  private var to: Pose?
  private var movedAt = CACurrentMediaTime()
  private var moveTime = 0.0
  private var frames: CADisplayLink?
  private var zoom = 1.0
  private var drag = CGPoint.zero

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = true
    contentMode = .redraw
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("made in code only") }

  func stop() {
    frames?.invalidate()
    frames = nil
  }

  // MARK: The driver's hands

  func zoom(by factor: Double) {
    zoom = min(8, max(0.15, zoom * factor))
    setNeedsDisplay()
  }

  func pan(x: CGFloat, y: CGFloat) {
    drag.x += x
    drag.y += y
    setNeedsDisplay()
  }

  func recentre() {
    zoom = 1
    drag = .zero
    setNeedsDisplay()
  }

  // MARK: Data

  func update(_ what: String) {
    if let now = link.now {
      if origin == nil || hypot(meters(now.at).x, meters(now.at).y) > 150_000 {
        origin = now.at
        perLon = cos(now.at.lat * .pi / 180)
        from = nil
        to = nil
        loadStreets()
        route = link.route.map(meters)
      }
      if what == "now" { move(to: now) }
    }
    if what == "streets" { loadStreets() }
    if what == "route" { route = link.route.map(meters) }
    setNeedsDisplay()
  }

  private func meters(_ p: CarPoint) -> CGPoint {
    guard let origin else { return .zero }
    return CGPoint(x: (p.lon - origin.lon) * 111_320 * perLon, y: (origin.lat - p.lat) * 111_320)
  }

  private func path(_ lines: [[CarPoint]], closed: Bool = false) -> UIBezierPath {
    let path = UIBezierPath()
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    for line in lines where !line.isEmpty {
      path.move(to: meters(line[0]))
      line.dropFirst().forEach { path.addLine(to: meters($0)) }
      if closed { path.close() }
    }
    return path
  }

  private func loadStreets() {
    street = path(link.streets?.street ?? [])
    road = path(link.streets?.road ?? [])
    highway = path(link.streets?.highway ?? [])
  }

  private func move(to now: CarNow) {
    let guiding = now.mode != .looking
    let next = Pose(
      at: meters(now.at), heading: guiding ? now.heading : 0, along: now.along,
      scale: guiding ? 1 / min(1600, max(350, (now.kmh ?? 40) * 9)) : 1.0 / 1800)
    let here = pose()
    let time = CACurrentMediaTime()
    let jump = here.map { hypot(next.at.x - $0.at.x, next.at.y - $0.at.y) > 400 } ?? true
    from = here
    to = next
    // As long as the gap to the last position, so it glides, not hops.
    moveTime = jump ? 0 : min(1.2, max(0.2, time - movedAt))
    movedAt = time
    if frames == nil {
      frames = CADisplayLink(target: self, selector: #selector(frame(_:)))
      frames?.preferredFramesPerSecond = 30
      frames?.add(to: .main, forMode: .common)
    }
    frames?.isPaused = false
  }

  @objc private func frame(_ link: CADisplayLink) {
    setNeedsDisplay()
    if CACurrentMediaTime() > movedAt + moveTime { link.isPaused = true }
  }

  private func pose() -> Pose? {
    guard let b = to else { return nil }
    guard let a = from, moveTime > 0 else { return b }
    let t = min(1, (CACurrentMediaTime() - movedAt) / moveTime)
    func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
    // The short way round: 350 to 10 degrees is a turn of 20.
    let turn = ((b.heading - a.heading).truncatingRemainder(dividingBy: 360) + 540)
      .truncatingRemainder(dividingBy: 360) - 180
    return Pose(
      at: CGPoint(x: mix(a.at.x, b.at.x), y: mix(a.at.y, b.at.y)), heading: a.heading + turn * t,
      along: mix(a.along, b.along), scale: mix(a.scale, b.scale))
  }

  // MARK: Drawing

  override func draw(_ rect: CGRect) {
    guard let context = UIGraphicsGetCurrentContext() else { return }
    let night = link.now?.nightVision ?? false
    let look = night ? Look.night : traitCollection.userInterfaceStyle == .light ? .day : .dusk
    look.land.setFill()
    context.fill(bounds)
    guard let now = link.now, let pose = pose() else { return }

    let guiding = now.mode != .looking
    let area = bounds.inset(by: safeAreaInsets)
    let you = CGPoint(
      x: area.midX + drag.x, y: (guiding ? area.minY + area.height * 0.72 : area.midY) + drag.y)
    let px = max(1, area.height * 0.72) * pose.scale * zoom
    let toScreen = CGAffineTransform(translationX: you.x, y: you.y)
      .scaledBy(x: px, y: px)
      .rotated(by: -pose.heading * .pi / 180)
      .translatedBy(x: -pose.at.x, y: -pose.at.y)

    // Night vision's fields are nearly black: there the ink marks the spot.
    let danger = night ? look.ink : look.now
    let coming = night ? look.ink : look.soon

    context.saveGState()
    context.concatenate(toScreen)
    func stroke(_ path: UIBezierPath, _ color: UIColor, _ width: Double) {
      color.setStroke()
      path.lineWidth = width / px  // in metres, inside the scaled canvas
      path.stroke()
    }
    stroke(street, look.street, 3)
    stroke(road, look.road, 5)
    stroke(highway, look.highway, 7)
    for hazard in link.hazards {
      let soon = path([hazard.soon], closed: true)
      coming.withAlphaComponent(0.18).setFill()
      soon.fill()
      soon.setLineDash([6 / px, 7 / px], count: 2, phase: 0)
      stroke(soon, coming.withAlphaComponent(0.7), 2)
      danger.withAlphaComponent(0.4).setFill()
      path([hazard.cloud], closed: true).fill()
      let at = meters(hazard.at)
      UIBezierPath(
        arcCenter: at, radius: hazard.radius, startAngle: 0, endAngle: 2 * .pi, clockwise: true
      ).fill()
    }
    let ahead = roadAhead(from: pose.along)
    stroke(ahead, look.casing, 14)
    stroke(ahead, look.route, 9)
    context.restoreGState()

    var taken: [CGRect] = []
    for hazard in link.hazards {
      write(hazard.label, at: meters(hazard.at).applying(toScreen), size: 16, look: look, area: area, taken: &taken)
    }
    for name in (link.streets?.names ?? []).prefix(40) where taken.count < 9 {
      write(name.text, at: meters(name.at).applying(toScreen), size: 14, look: look, area: area, taken: &taken)
    }
    if now.known { arrow(at: you, guiding: guiding, look: look, fill: night ? look.ink : look.clear) }
    answer(now, look: look, area: area)

    // The streets are OpenStreetMap's, and its licence asks for this.
    let credit = NSAttributedString(
      string: "© OpenStreetMap", attributes: [.font: font(10), .foregroundColor: look.text.withAlphaComponent(0.7)])
    credit.draw(at: CGPoint(x: area.maxX - credit.size().width - 6, y: area.maxY - credit.size().height - 2))
  }

  /// The route without the part already driven.
  private func roadAhead(from along: Double) -> UIBezierPath {
    let path = UIBezierPath()
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    var gone = 0.0
    for (a, b) in zip(route, route.dropFirst()) {
      let length = hypot(b.x - a.x, b.y - a.y)
      defer { gone += length }
      if gone + length <= along { continue }
      if path.isEmpty {
        let t = length == 0 ? 0 : max(0, (along - gone) / length)
        path.move(to: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
      }
      path.addLine(to: b)
    }
    return path
  }

  private func font(_ size: CGFloat) -> UIFont { .systemFont(ofSize: size, weight: .semibold) }

  private func write(
    _ words: String, at point: CGPoint, size: CGFloat, look: Look, area: CGRect, taken: inout [CGRect]
  ) {
    let halo = NSAttributedString(
      string: words, attributes: [.font: font(size), .strokeColor: look.halo, .strokeWidth: 28])
    let box = CGRect(
      x: point.x - halo.size().width / 2, y: point.y - halo.size().height / 2,
      width: halo.size().width, height: halo.size().height)
    // Never cut off, and never over another name.
    guard area.contains(box), !taken.contains(where: box.intersects) else { return }
    taken.append(box)
    halo.draw(at: box.origin)
    NSAttributedString(string: words, attributes: [.font: font(size), .foregroundColor: look.text])
      .draw(at: box.origin)
  }

  private func arrow(at p: CGPoint, guiding: Bool, look: Look, fill: UIColor) {
    let r: CGFloat = 14
    let shape = UIBezierPath()
    if guiding {
      shape.move(to: CGPoint(x: p.x, y: p.y - r))
      shape.addLine(to: CGPoint(x: p.x + r * 0.8, y: p.y + r * 0.85))
      shape.addLine(to: CGPoint(x: p.x, y: p.y + r * 0.45))
      shape.addLine(to: CGPoint(x: p.x - r * 0.8, y: p.y + r * 0.85))
      shape.close()
    } else {
      shape.addArc(withCenter: p, radius: r * 0.55, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
    }
    shape.lineWidth = 6
    shape.lineJoinStyle = .round
    look.casing.setStroke()
    shape.stroke()
    (guiding ? fill : look.ink).setFill()
    shape.fill()
  }

  /// The sentence of the phone's panel, on its colour. CarPlay has no card
  /// of its own for it, so it is on the map in every mode.
  private func answer(_ now: CarNow, look: Look, area: CGRect) {
    let words = NSAttributedString(
      string: now.headline, attributes: [.font: font(17), .foregroundColor: look.onField])
    let size = words.size()
    look.field(now.state).setFill()
    guard size.width + 32 < area.width, area.height > 120 else {
      UIBezierPath(rect: CGRect(x: area.minX, y: area.maxY - 5, width: area.width, height: 5)).fill()
      return
    }
    let box = CGRect(
      x: area.midX - size.width / 2 - 14, y: area.maxY - size.height - 32, width: size.width + 28, height: size.height + 14)
    UIBezierPath(roundedRect: box, cornerRadius: 9).fill()
    words.draw(at: CGPoint(x: box.minX + 14, y: box.minY + 7))
  }
}

extension UIColor {
  fileprivate static func hex(_ value: Int) -> UIColor {
    UIColor(
      red: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255,
      alpha: 1)
  }
}
#endif
