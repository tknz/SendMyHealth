import SwiftUI

extension Color {
  static let lagoon = Color(red: 0.01, green: 0.45, blue: 0.43)
  static let seafoam = Color(red: 0.48, green: 0.98, blue: 0.82)
  static let canvas = Color(uiColor: .systemGroupedBackground)
}

struct Mark: Shape {
  func path(in rect: CGRect) -> Path {
    var p = Path()
    let points = [
      (0.03, 0.63), (0.23, 0.63), (0.37, 0.32), (0.51, 0.78), (0.91, 0.18), (0.61, 0.24),
    ]
    for (x, y) in points {
      let point = CGPoint(x: rect.width * x, y: rect.height * y)
      if p.isEmpty { p.move(to: point) } else { p.addLine(to: point) }
    }
    p.move(to: CGPoint(x: rect.width * 0.91, y: rect.height * 0.18))
    p.addLine(to: CGPoint(x: rect.width * 0.97, y: rect.height * 0.48))
    return p
  }
}

extension View {
  func primaryAction() -> some View {
    self.font(.headline).padding(.horizontal, 12).frame(maxWidth: .infinity).padding(.vertical, 16)
      .foregroundStyle(Color.white).background(Color.lagoon, in: RoundedRectangle(cornerRadius: 14))
  }
  func message(_ value: Binding<String?>, title: String, retry: (() -> Void)? = nil) -> some View {
    alert(
      title,
      isPresented: Binding(
        get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    ) {
      if let retry {
        Button("Try again") {
          value.wrappedValue = nil
          retry()
        }
      }
      Button(retry == nil ? "OK" : "Cancel", role: .cancel) { value.wrappedValue = nil }
    } message: {
      Text(value.wrappedValue ?? "")
    }
  }
}

struct PulseChart: View {
  private var pulseSummary: String {
    guard let low = values.map(\.qty).min(), let high = values.map(\.qty).max() else {
      return "No readings"
    }
    return
      "\(low.formatted()) to \(high.formatted()) bpm, \(workout.start.formatted(date: .omitted, time: .shortened)) to \(workout.end.formatted(date: .omitted, time: .shortened))"
  }
  var values: [Reading]
  let workout: Activity
  var body: some View {
    Canvas { context, size in
      let span = max(workout.end.timeIntervalSince(workout.start), 1)
      let low = (values.map(\.qty).min() ?? 0) - 5
      let scale = max((values.map(\.qty).max() ?? 0) + 5 - low, 10)
      var path = Path()
      var last: Date?
      for value in values {
        let p = CGPoint(
          x: value.date.timeIntervalSince(workout.start) / span * size.width,
          y: (1 - (value.qty - low) / scale) * size.height)
        if let last, value.date.timeIntervalSince(last) <= 30 {
          path.addLine(to: p)
        } else {
          path.move(to: p)
          context.fill(
            Path(ellipseIn: CGRect(origin: p, size: .zero).insetBy(dx: -1.4, dy: -1.4)),
            with: .color(.pink))
        }
        last = value.date
      }
      context.stroke(path, with: .color(.pink), lineWidth: 1.7)
    }.frame(height: 76).accessibilityLabel(
      "Heart rate over time, breaks over 30 seconds shown as gaps"
    ).accessibilityValue(pulseSummary)
  }
}

var usesMiles: Bool {
  Locale.current.measurementSystem == .us || Locale.current.measurementSystem == .uk
}
func distanceLabel(_ metres: Double) -> String {
  let unit = usesMiles ? UnitLength.miles : .kilometers
  let value = Measurement(value: metres, unit: UnitLength.meters).converted(to: unit)
  return value.value.formatted(.number.precision(.fractionLength(0...3))) + " " + unit.symbol
}
