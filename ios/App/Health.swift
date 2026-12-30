import CoreLocation
import HealthKit

enum Group: String, CaseIterable, Codable, Identifiable {
  case sessions = "Workouts"
  case pulse = "Heart rate"
  case recovery = "Resting heart rate, HRV & VO₂ max"
  case sensors = "Cycling & running sensors"
  case movement = "Activity"
  case weight = "Weight"
  case sleep = "Sleep"
  case nutrition = "Nutrition"
  case resting = "Resting energy"
  case composition = "Body composition & height"
  case vitals = "Respiration, blood oxygen & wrist temperature"
  case distances = "Distances"
  case mobility = "Walking & mobility"
  case effort = "Effort, standing & flights climbed"
  case environment = "Daylight & sound exposure"
  var id: String { rawValue }
  var fields: [Field] {
    switch self {
    case .sessions: [Field(type: .workoutType(), name: "workouts")]
    case .pulse: [Field(.heartRate, "heart_rate", "count/min")]
    case .recovery:
      [
        Field(.restingHeartRate, "resting_heart_rate", "count/min"),
        Field(.heartRateVariabilitySDNN, "heart_rate_variability", "ms"),
        Field(.vo2Max, "vo2_max", "mL/kg/min"),
      ]
    case .sensors:
      [
        Field(.cyclingPower, "cycling_power", "W"),
        Field(.cyclingCadence, "cycling_cadence", "count/min"),
        Field(.cyclingSpeed, "cycling_speed", "m/s"), Field(.runningPower, "running_power", "W"),
        Field(.runningSpeed, "running_speed", "m/s"),
      ]
    case .movement:
      [
        Field(.stepCount, "step_count", "count"),
        Field(.activeEnergyBurned, "active_energy", "kcal"),
        Field(.appleExerciseTime, "apple_exercise_time", "min"),
      ]
    case .weight: [Field(.bodyMass, "weight_body_mass", "kg")]
    case .sleep: [Field(type: HKCategoryType(.sleepAnalysis), name: "sleep")]
    case .nutrition: Field.nutrients
    case .resting: [Field(.basalEnergyBurned, "basal_energy", "kcal")]
    case .composition:
      [
        Field(.height, "height", "m"), Field(.bodyMassIndex, "body_mass_index", "count"),
        Field(.bodyFatPercentage, "body_fat", "%"), Field(.leanBodyMass, "lean_body_mass", "kg"),
        Field(.waistCircumference, "waist_circumference", "m"),
      ]
    case .vitals:
      [
        Field(.respiratoryRate, "respiratory_rate", "count/min"),
        Field(.oxygenSaturation, "oxygen_saturation", "%"),
        Field(.appleSleepingWristTemperature, "sleeping_wrist_temperature", "degC"),
      ]
    case .distances:
      Field.distances
    case .mobility:
      [
        Field(.walkingStepLength, "walking_step_length", "m"),
        Field(.walkingSpeed, "walking_speed", "m/s"),
        Field(.walkingDoubleSupportPercentage, "walking_double_support", "%"),
        Field(.walkingAsymmetryPercentage, "walking_asymmetry", "%"),
        Field(.walkingHeartRateAverage, "walking_heart_rate", "count/min"),
        Field(.appleWalkingSteadiness, "walking_steadiness", "%"),
        Field(.stairAscentSpeed, "stair_ascent_speed", "m/s"),
        Field(.stairDescentSpeed, "stair_descent_speed", "m/s"),
        Field(.sixMinuteWalkTestDistance, "six_minute_walk_distance", "m"),
      ]
    case .effort:
      [
        Field(.physicalEffort, "physical_effort", "kcal/(kg·hr)"),
        Field(.appleStandTime, "stand_time", "min"),
        Field(.flightsClimbed, "flights_climbed", "count"),
      ]
    case .environment:
      [
        Field(.timeInDaylight, "time_in_daylight", "min"),
        Field(.headphoneAudioExposure, "headphone_audio_exposure", "dBASPL"),
        Field(.environmentalAudioExposure, "environmental_audio_exposure", "dBASPL"),
      ]
    }
  }
}
struct Field {
  let type: HKSampleType
  let name: String
  var units = ""
  init(type: HKSampleType, name: String) {
    self.type = type
    self.name = name
  }
  init(_ id: HKQuantityTypeIdentifier, _ name: String, _ units: String) {
    self.type = HKQuantityType(id)
    self.name = name
    self.units = units
  }
  static let distances: [Field] = {
    var fields = [
      Field(.distanceWalkingRunning, "distance_walking_running", "m"),
      Field(.distanceCycling, "distance_cycling", "m"),
      Field(.distanceSwimming, "distance_swimming", "m"),
      Field(.distanceDownhillSnowSports, "distance_downhill_snow_sports", "m"),
      Field(.distanceWheelchair, "distance_wheelchair", "m"),
    ]
    if #available(iOS 18, *) {
      fields += [
        Field(.distanceSkatingSports, "distance_skating", "m"),
        Field(.distanceRowing, "distance_rowing", "m"),
        Field(.distancePaddleSports, "distance_paddling", "m"),
        Field(.distanceCrossCountrySkiing, "distance_cross_country_skiing", "m"),
      ]
    }
    return fields
  }()
  static let nutrients: [Field] = {
    let groups: [(String, [HKQuantityTypeIdentifier])] = [
      ("kcal", [.dietaryEnergyConsumed]), ("mL", [.dietaryWater]),
      (
        "g",
        [
          .dietaryCarbohydrates, .dietaryFatTotal, .dietaryFatMonounsaturated,
          .dietaryFatPolyunsaturated,
          .dietaryFatSaturated, .dietaryFiber, .dietaryProtein, .dietarySugar,
        ]
      ),
      (
        "mg",
        [
          .dietaryCaffeine, .dietaryCalcium, .dietaryChloride, .dietaryCholesterol, .dietaryCopper,
          .dietaryIron,
          .dietaryMagnesium, .dietaryManganese, .dietaryNiacin, .dietaryPantothenicAcid,
          .dietaryPhosphorus,
          .dietaryPotassium, .dietaryRiboflavin, .dietarySodium, .dietaryThiamin, .dietaryVitaminB6,
          .dietaryVitaminC, .dietaryVitaminE, .dietaryZinc,
        ]
      ),
      (
        "mcg",
        [
          .dietaryBiotin, .dietaryChromium, .dietaryFolate, .dietaryIodine, .dietaryMolybdenum,
          .dietarySelenium,
          .dietaryVitaminA, .dietaryVitaminB12, .dietaryVitaminD, .dietaryVitaminK,
        ]
      ),
    ]
    return groups.flatMap { units, ids in
      ids.map { id in
        let name = id.rawValue.replacingOccurrences(of: "HKQuantityTypeIdentifier", with: "")
          .replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression)
          .lowercased()
        // v1 column names, including the historical spelling. The SDK ID travels alongside.
        let legacy = [
          "dietary_fat_total": "total_fat", "dietary_fat_saturated": "saturated_fat",
          "dietary_fat_monounsaturated": "monosaturated_fat",
          "dietary_fat_polyunsaturated": "polyunsaturated_fat",
          "dietary_energy_consumed": "dietary_energy", "dietary_sugar": "dietary_sugar",
          "dietary_water": "dietary_water",
        ]
        return Field(id, legacy[name] ?? String(name.dropFirst("dietary_".count)), units)
      }
    }
  }()
  var unit: HKUnit {
    switch units {
    case "kcal/(kg·hr)":
      return HKUnit.kilocalorie().unitDivided(
        by: HKUnit.hour().unitMultiplied(by: .gramUnit(with: .kilo)))
    case "dBASPL": return .decibelAWeightedSoundPressureLevel()
    case "mcg": return .gramUnit(with: .micro)
    case "mL/kg/min":
      return HKUnit.literUnit(with: .milli).unitDivided(
        by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
    default: return HKUnit(from: units)
    }
  }
}

extension HKWorkout {
  var activity: Activity {
    let code = workoutActivityType.rawValue
    var item = Activity(
      id: uuid, type: Sport.title(code), start: startDate, end: endDate,
      source: sourceRevision.source.name, bundle: sourceRevision.source.bundleIdentifier,
      device: device?.model, timeZone: zone, activityCode: code, durationMin: duration / 60)
    for (kind, stats) in allStatistics
    where kind.identifier.hasPrefix("HKQuantityTypeIdentifierDistance") {
      if let m = stats.sumQuantity()?.doubleValue(for: .meter()), m > 0 {
        item.distances[kind.identifier] = m
      }
    }
    item.prefer(Sport.distance(workoutActivityType)?.rawValue)
    return item
  }
}
enum Sport {
  static func distance(_ kind: HKWorkoutActivityType) -> HKQuantityTypeIdentifier? {
    switch kind {
    case .walking, .running, .hiking: return .distanceWalkingRunning
    case .cycling, .handCycling: return .distanceCycling
    case .swimming: return .distanceSwimming
    case .wheelchairRunPace, .wheelchairWalkPace: return .distanceWheelchair
    case .downhillSkiing, .snowboarding: return .distanceDownhillSnowSports
    default: break
    }
    if #available(iOS 18, *) {
      switch kind {
      case .crossCountrySkiing: return .distanceCrossCountrySkiing
      case .paddleSports: return .distancePaddleSports
      case .rowing: return .distanceRowing
      case .skatingSports: return .distanceSkatingSports
      default: break
      }
    }
    return nil
  }
  static let names = """
    Workout|American football|Archery|Australian football|Badminton|Baseball|Basketball|Bowling|Boxing|Climbing|Cricket|Cross training|Curling|Cycling|Dance|Dance training|Elliptical|Equestrian|Fencing|Fishing|Strength training|Golf|Gymnastics|Handball|Hiking|Hockey|Hunting|Lacrosse|Martial arts|Mind and body|Mixed cardio|Paddling|Play|Recovery|Racquetball|Rowing|Rugby|Running|Sailing|Skating|Snow sports|Football|Softball|Squash|Stair climbing|Surfing|Swimming|Table tennis|Tennis|Track and field|Weight training|Volleyball|Walking|Water fitness|Water polo|Water sports|Wrestling|Yoga|Barre|Core training|Cross-country skiing|Downhill skiing|Flexibility|HIIT|Jump rope|Kickboxing|Pilates|Snowboarding|Stairs|Step training|Wheelchair walk|Wheelchair run|Tai chi|Mixed cardio|Hand cycling|Disc sports|Fitness gaming|Cardio dance|Social dance|Pickleball|Cooldown|Workout|Triathlon|Transition|Diving
    """.components(separatedBy: "|")
  static func title(_ code: UInt) -> String {
    if code < names.count { return names[Int(code)] }
    return [2998: "Rest", 2999: "Group", 3000: "Other"][code] ?? "Workout \(code)"
  }
}

extension HKSample {
  var zone: String? { metadata?[HKMetadataKeyTimeZone] as? String }
}

final class Health {
  static let shared = Health()
  let store = HKHealthStore()

  func request(_ groups: Set<Group>, gps: Bool = false) async throws {
    guard HKHealthStore.isHealthDataAvailable() else { throw Issue.unavailable }
    var types = Set<HKObjectType>(groups.flatMap(\.fields).map(\.type))
    if groups.contains(.sessions) {
      types.formUnion(Field.distances.map(\.type))
      if gps { types.insert(HKSeriesType.workoutRoute()) }
    }
    try await store.requestAuthorization(toShare: [], read: types)
  }

  func workouts(from start: Date? = nil, until end: Date = .now, limit: Int? = nil) async throws
    -> [HKWorkout]
  {
    let filter = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
    return try await HKSampleQueryDescriptor(
      predicates: [.workout(filter)],
      sortDescriptors: [SortDescriptor(\HKWorkout.startDate, order: .reverse)], limit: limit
    ).result(for: store)
  }

  private let previews = NSCache<NSString, NSArray>()

  func route(_ w: HKWorkout, preview: Bool = false) async throws -> [Fix] {
    let query = HKSampleQueryDescriptor(
      predicates: [.workoutRoute(HKQuery.predicateForObjects(from: w))],
      sortDescriptors: [SortDescriptor(\HKWorkoutRoute.startDate)])
    let routes = try await query.result(for: store)
    guard !routes.isEmpty else { return [] }
    // Recheck access before any cache hit. New or replaced route samples change the key.
    let key = routes.map { $0.uuid.uuidString }.joined(separator: "/") as NSString
    if preview, let cached = previews.object(forKey: key) as? [Fix] { return cached }
    let stride = preview ? Self.previewStride(routes.reduce(0) { $0 + $1.count }) : 1
    var points: [Fix] = []
    var sampled = 0
    for (index, route) in routes.enumerated() {
      var received = 0
      for try await loc in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
        try Task.checkCancellation()
        guard CLLocationCoordinate2DIsValid(loc.coordinate), loc.horizontalAccuracy >= 0 else {
          throw Issue.incomplete
        }
        received += 1
        sampled += 1
        if preview && sampled % stride != 0 && sampled != 1 { continue }
        points.append(
          Fix(
            t: loc.timestamp, lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
            alt: loc.verticalAccuracy >= 0 ? loc.altitude : nil, segment: index,
            speed: loc.speed >= 0 ? loc.speed : nil, accuracy: loc.horizontalAccuracy))
      }
      guard received == route.count else { throw Issue.incomplete }
    }
    points.sort { $0.t < $1.t }
    if preview {
      previews.countLimit = 12
      previews.setObject(points as NSArray, forKey: key)
    }
    return points
  }

  static func previewStride(_ count: Int) -> Int {
    max(1, (count + 510) / 511)
  }

  func inspect(
    _ workout: HKWorkout?, importing input: Session? = nil, groups: Set<Group>, gps: Bool
  ) async throws -> Session {
    guard var session = input ?? workout.map({ Session(activity: $0.activity) }) else {
      throw Issue.noData
    }
    if let workout, gps {
      do {
        session.track = try await route(workout)
        session.warning = nil
      } catch {
        session.warning = Issue.incomplete.localizedDescription
      }
    }
    let a = session.activity
    let span = HKQuery.predicateForSamples(
      withStart: a.start, end: a.end, options: .strictStartDate)
    for field in groups.subtracting([.sessions]).flatMap(\.fields) {
      guard let type = field.type as? HKQuantityType else { continue }
      var linked = Set<UUID>()
      if let workout {
        let match = HKQuery.predicateForObjects(from: workout)
        let samples = try await HKSampleQueryDescriptor(
          predicates: [.quantitySample(type: type, predicate: match)], sortDescriptors: []
        ).result(for: store)
        linked = Set(samples.map(\.uuid))
      }
      let query = HKSampleQueryDescriptor(
        predicates: [.quantitySample(type: type, predicate: span)],
        sortDescriptors: [SortDescriptor(\HKQuantitySample.startDate)])
      let all = try await query.result(for: store)
      var values = all.map { reading($0, field) }
      for i in values.indices { values[i].linked = linked.contains(values[i].id) }
      guard !values.isEmpty else { continue }
      if let index = session.series.firstIndex(where: { $0.name == field.name }) {
        session.series[index].data += values
      } else {
        session.series.append(
          Series(name: field.name, units: field.units, data: values, identifier: type.identifier))
      }
    }
    return session
  }

  func reading(_ s: HKQuantitySample, _ field: Field) -> Reading {
    Reading(
      id: s.uuid, date: s.startDate, end: s.endDate,
      qty: s.quantity.doubleValue(for: field.unit) * (field.units == "%" ? 100 : 1),
      source: s.sourceRevision.source.name, device: s.device?.model,
      bundle: s.sourceRevision.source.bundleIdentifier, timeZone: s.zone)
  }

  func changes(
    _ field: Field, from start: Date, until end: Date?, anchor: HKQueryAnchor?, limit: Int
  )
    async throws -> HKAnchoredObjectQueryDescriptor<HKSample>.Result
  {
    let interval = HKQuery.predicateForSamples(
      withStart: start, end: end, options: .strictStartDate)
    let query = HKAnchoredObjectQueryDescriptor(
      predicates: [.sample(type: field.type, predicate: interval)],
      anchor: anchor, limit: limit)
    return try await query.result(for: store)
  }

  func page(_ field: Field, from start: Date, until end: Date?, gps: Bool, anchor: HKQueryAnchor?)
    async throws -> (Page, HKQueryAnchor, Bool)
  {
    let result = try await changes(
      field, from: start, until: end, anchor: anchor, limit: field.name == "workouts" ? 1 : 2000)
    var page = Page()
    var readings: [Reading] = []
    for sample in result.addedSamples {
      if let q = sample as? HKQuantitySample { readings.append(reading(q, field)) }
      if let w = sample as? HKWorkout {
        var item = w.activity
        if gps {
          let points = try await route(w)
          if !points.isEmpty { item.route = points }
        }
        page.workouts.append(item)
      }
      if let s = sample as? HKCategorySample {
        let stages = ["inBed", "asleep", "awake", "core", "deep", "rem"]
        let stage = stages.indices.contains(s.value) ? stages[s.value] : "stage-\(s.value)"
        page.sleep.append(
          Stage(
            id: s.uuid, start: s.startDate, end: s.endDate, stage: stage,
            source: s.sourceRevision.source.name, timeZone: s.zone,
            bundle: s.sourceRevision.source.bundleIdentifier))
      }
    }
    if !readings.isEmpty {
      page.metrics.append(
        Series(
          name: field.name, units: field.units, data: readings, identifier: field.type.identifier))
    }
    if end == nil {
      page.deleted = result.deletedObjects.map { Removal(id: $0.uuid, type: field.name) }
    }
    return (page, result.newAnchor, !result.addedSamples.isEmpty || !result.deletedObjects.isEmpty)
  }
}
