#if HOLDFAST_CARPLAY
import CarPlay
import MapKit
import UIKit

/// Holdfast on a CarPlay screen: the same trip, sentence and buttons as on
/// Android Auto (see MapScreen.kt), in CarPlay's own templates.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPMapTemplateDelegate {
  private let link = CarPlayLink.shared
  private var interface: CPInterfaceController?
  private let map = CPMapTemplate()
  private var view: CarPlayMapView?

  private var trip: CPTrip?
  private var session: CPNavigationSession?
  private var turns: [CPManeuver] = []
  private var turnsKey = ""
  private var shownMode: CarNow.Mode?
  private var asked: Set<String> = []
  private var asking: String?
  private var busy = false

  // MARK: Connecting

  func templateApplicationScene(
    _ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController, to window: CPWindow
  ) {
    interface = interfaceController
    let controller = UIViewController()
    let view = CarPlayMapView(frame: window.bounds)
    controller.view = view
    window.rootViewController = controller
    self.view = view

    map.mapDelegate = self
    map.automaticallyHidesNavigationBar = false
    map.mapButtons = [
      mapButton("arrow.up.and.down.and.arrow.left.and.right") { [weak self] in
        self?.map.showPanningInterface(animated: true)
      },
      mapButton("plus") { [weak self] in self?.view?.zoom(by: 1.6) },
      mapButton("minus") { [weak self] in self?.view?.zoom(by: 1 / 1.6) },
      mapButton("location.fill") { [weak self] in self?.view?.recentre() },
    ]
    interfaceController.setRootTemplate(map, animated: false, completion: nil)
    link.onChange = { [weak self] in self?.changed($0) }
    link.carConnected(true)
    changed("attached")
  }

  func templateApplicationScene(
    _ scene: CPTemplateApplicationScene, didDisconnect interfaceController: CPInterfaceController, from window: CPWindow
  ) {
    link.onChange = nil
    link.carConnected(false)
    view?.stop()
    session?.cancelTrip()
    session = nil
    interface = nil
  }

  // MARK: What the phone says

  private func changed(_ what: String) {
    view?.update(what)
    guard what == "now" || what == "attached" || what == "detached" else { return }
    guard link.phoneOpen, let now = link.now else {
      shownMode = nil
      map.trailingNavigationBarButtons = []
      map.leadingNavigationBarButtons = [CPBarButton(title: "Open Holdfast on your iPhone") { _ in }]
      return
    }
    if now.mode != shownMode {
      shownMode = now.mode
      buttons(now.mode)
    }
    guide(now)
    ask(now.alert)
  }

  private func buttons(_ mode: CarNow.Mode) {
    let wayOut = CPBarButton(title: "Way out") { [weak self] _ in self?.request("wayOut") }
    switch mode {
    case .looking:
      map.leadingNavigationBarButtons = [wayOut]
      map.trailingNavigationBarButtons = [CPBarButton(title: "Places") { [weak self] _ in self?.places() }]
    case .arrived:
      map.leadingNavigationBarButtons = [CPBarButton(title: "Done") { [weak self] _ in self?.request("end") }]
      map.trailingNavigationBarButtons = []
    case .guiding, .offRoute:
      map.leadingNavigationBarButtons = [CPBarButton(title: "End") { [weak self] _ in self?.request("end") }]
      map.trailingNavigationBarButtons = [wayOut]
    }
  }

  // MARK: The trip

  private func guide(_ now: CarNow) {
    switch now.mode {
    case .looking, .arrived:
      if now.mode == .arrived { session?.finishTrip() } else { session?.cancelTrip() }
      session = nil
      trip = nil
      turnsKey = ""
      return
    case .offRoute:
      session?.pauseTrip(for: .rerouting, description: "Finding a new way")
      turnsKey = ""
      return
    case .guiding:
      break
    }
    if session == nil {
      let end = link.route.last ?? now.at
      let trip = CPTrip(
        origin: item(now.at, "Here"), destination: item(end, now.destination),
        routeChoices: [
          CPRouteChoice(
            summaryVariants: [now.destination], additionalInformationVariants: [], selectionSummaryVariants: [])
        ])
      self.trip = trip
      session = map.startNavigationSession(for: trip)
    }
    guard let session, let trip, let next = now.next else { return }
    let key = "\(next.text)|\(now.then?.text ?? "")"
    if key != turnsKey {
      turnsKey = key
      turns = [next, now.then].compactMap { $0 }.map { turn in
        let maneuver = CPManeuver()
        maneuver.instructionVariants = [turn.text]
        maneuver.symbolImage = UIImage(systemName: symbol(turn.kind))
        return maneuver
      }
      session.upcomingManeuvers = turns
    }
    let share = now.leftMeters > 0 ? next.meters / now.leftMeters : 0
    if let first = turns.first {
      session.updateEstimates(estimate(next.meters, now.leftSeconds * share), for: first)
    }
    map.updateEstimates(estimate(now.leftMeters, now.leftSeconds), for: trip)
  }

  private func item(_ p: CarPoint, _ name: String) -> MKMapItem {
    let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)))
    item.name = name
    return item
  }

  private func estimate(_ meters: Double, _ seconds: Double) -> CPTravelEstimates {
    CPTravelEstimates(
      distanceRemaining: meters < 1000
        ? Measurement(value: (meters / 10).rounded() * 10, unit: UnitLength.meters)
        : Measurement(value: (meters / 100).rounded() / 10, unit: UnitLength.kilometers),
      timeRemaining: max(0, seconds))
  }

  private func symbol(_ turn: String) -> String {
    switch turn {
    case "slightLeft": return "arrow.up.left"
    case "left", "sharpLeft": return "arrow.turn.up.left"
    case "slightRight": return "arrow.up.right"
    case "right", "sharpRight": return "arrow.turn.up.right"
    case "uTurn": return "arrow.uturn.left"
    case "arrive": return "mappin.circle.fill"
    default: return "arrow.up"
    }
  }

  func mapTemplateDidCancelNavigation(_ mapTemplate: CPMapTemplate) {
    link.ask("end")
  }

  func mapTemplate(_ mapTemplate: CPMapTemplate, panWith direction: CPMapTemplate.PanDirection) {
    let step: CGFloat = 60
    if direction.contains(.left) { view?.pan(x: step, y: 0) }
    if direction.contains(.right) { view?.pan(x: -step, y: 0) }
    if direction.contains(.up) { view?.pan(x: 0, y: step) }
    if direction.contains(.down) { view?.pan(x: 0, y: -step) }
  }

  // MARK: What the driver asks

  private func request(_ what: String, _ arguments: Any? = nil) {
    guard !busy else { return }
    busy = true
    view?.recentre()
    link.ask(what, arguments) { [weak self] problem in
      self?.busy = false
      if let problem = problem as? String { self?.say(problem) }
    }
  }

  private func say(_ problem: String) {
    let alert = CPAlertTemplate(
      titleVariants: [problem],
      actions: [
        CPAlertAction(title: "OK", style: .default) { [weak self] _ in
          self?.interface?.dismissTemplate(animated: true, completion: nil)
        }
      ])
    interface?.presentTemplate(alert, animated: true, completion: nil)
  }

  private func places() {
    link.ask("places") { [weak self] answer in
      guard let self else { return }
      if let problem = answer as? String { return self.say(problem) }
      let items = (answer as? [[String: Any]] ?? []).map { place in
        let item = CPListItem(text: place["title"] as? String, detailText: place["detail"] as? String)
        item.handler = { [weak self] _, done in
          self?.interface?.popTemplate(animated: true, completion: nil)
          self?.request("go", place["id"])
          done()
        }
        return item
      }
      let list = CPListTemplate(title: "Nearest you can reach", sections: [CPListSection(items: items)])
      list.emptyViewTitleVariants = ["Nowhere is clear and near enough"]
      list.emptyViewSubtitleVariants = ["Get indoors."]
      self.interface?.pushTemplate(list, animated: true, completion: nil)
    }
  }

  // MARK: "Still there?"

  private func ask(_ ahead: CarNow.Ahead?) {
    if let asking, ahead?.id != asking {
      // Answered on the phone, or passed.
      self.asking = nil
      map.dismissNavigationAlert(animated: true) { _ in }
    }
    guard let ahead, !asked.contains(ahead.id) else { return }
    asked.insert(ahead.id)
    asking = ahead.id
    func answer(_ there: Bool) -> (CPAlertAction) -> Void {
      return { [weak self] _ in
        self?.asking = nil
        self?.link.ask("answer", ["id": ahead.id, "there": there])
      }
    }
    map.present(
      navigationAlert: CPNavigationAlert(
        titleVariants: [ahead.title], subtitleVariants: ["Is it still there?"], image: nil,
        primaryAction: CPAlertAction(title: "Still there", style: .default, handler: answer(true)),
        secondaryAction: CPAlertAction(title: "Gone", style: .cancel, handler: answer(false)), duration: 12),
      animated: true)
  }

  private func mapButton(_ symbol: String, _ press: @escaping () -> Void) -> CPMapButton {
    let button = CPMapButton { _ in press() }
    button.image = UIImage(systemName: symbol)
    return button
  }
}
#endif
