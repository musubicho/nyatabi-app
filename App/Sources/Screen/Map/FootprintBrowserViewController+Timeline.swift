import LedgerDomain
import MapKit
import UIKit

extension FootprintBrowserViewController {
    var isToday: Bool { dayInterval?.contains(Date()) ?? false }

    func renderTimeline() {
        guard case .day = scope, let day = dayInterval else {
            panel.setAccessory(nil)
            mapView.showsUserLocation = false
            return
        }
        let now = Date(), timeline = dayTimeline, today = day.contains(now)
        let span = DayTimelineLayout.span(segments: timeline.map(\.range), day: day, now: now)
        dayTimelineView.onSelect = { [weak self] in self?.selectSegment($0) }
        dayTimelineView.update(timeline, span: span, visibleFraction: DayTimelineLayout.visibleFraction(span: span, today: today),
                               now: today ? now : nil, selected: selectedSegment)
        panel.setAccessory(timeline.isEmpty ? nil : dayTimelineView)
        mapView.showsUserLocation = today && recorder.authorization != .notDetermined && recorder.authorization != .denied
    }

    func fitDay(animated: Bool) {
        guard isToday, mapView.showsUserLocation, selectedSegment == nil else { return fitMap(animated: animated) }
        mapView.setUserTrackingMode(.follow, animated: animated && !UIAccessibility.isReduceMotionEnabled)
    }

    func selectSegment(_ index: Int) {
        selectedSegment = selectedSegment == index ? nil : index
        renderTimeline()
        guard let selectedSegment else { return fitDay(animated: true) }
        focusSegment(selectedSegment)
        dayTimelineView.reveal(dayTimeline[selectedSegment].range.start)
    }
}
