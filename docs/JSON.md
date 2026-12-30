# JSON export format

The SendMyHealth JSON format is `open-health-export/v1`. It is used by one-time HTTPS sends, automatic sync, JSON exports and JSON objects stored at external destinations. See [Webhook receiver](WEBHOOK.md) for HTTP transport and delivery semantics.

## Envelope

Every webhook request contains one page (a JSON object). A single-workout JSON file is also one page. A date-range JSON file is a JSON array of pages, including when there is only one page. The local export ZIP contains the selected JSON and/or CSV file; it is distinct from the webhook ZIP encoding.

```json
{
  "schema": "open-health-export/v1",
  "exportedAt": "2026-12-30T18:22:14.123Z",
  "workouts": [],
  "metrics": [
    {
      "name": "heart_rate",
      "units": "count/min",
      "identifier": "HKQuantityTypeIdentifierHeartRate",
      "data": [
        {
          "id": "FF9EDC05-CF71-40B5-A4BA-09C4B73F7D8E",
          "date": "2026-12-30T17:00:00.000Z",
          "end": "2026-12-30T17:00:05.000Z",
          "qty": 124,
          "source": "Apple Watch",
          "bundle": "com.example.recorder"
        }
      ]
    }
  ],
  "sleep": [],
  "deleted": []
}
```

| Field | JSON type | Meaning |
| --- | --- | --- |
| schema | string | Exactly `open-health-export/v1`. |
| exportedAt | string | Page creation timestamp, not the recording time or an ordering cursor. |
| test | boolean, optional | True for an empty connection test; not a health record. |
| workouts | array of Workout | Workout records. |
| metrics | array of Series | Quantity samples, grouped by metric. The same series can appear more than once. |
| sleep | array of Sleep | Sleep intervals. |
| deleted | array of Deletion | HealthKit deletion notices. Populated by incremental sync, not dated exports. |

Dates are ISO 8601 strings with fractional seconds and time zone offsets; parse as instants. UUIDs are strings; compare case-insensitively or normalise. Optional fields are omitted when unavailable, not set to null by the app. Empty arrays are valid. Unknown optional fields should be tolerated. Numbers are JSON numbers, not formatted strings; quantities may be fractional. Do not assume request or sample order.

The four record arrays can be present in any combination. There is no sender identifier, batch ID, global sequence number, date-range declaration or end-of-export marker in v1. The receiver gets sender identity from its authenticated connection and should ingest each page independently.

## Workout

| Field | Type | Meaning |
| --- | --- | --- |
| id | UUID | HealthKit workout UUID, or a generated UUID for imported files. |
| type | string | Display sport name, e.g. Cycling, Running or Downhill skiing. |
| start, end | timestamp | Workout start/end. |
| source | string | Source application/device display name. |
| bundle, device, timeZone | optional string | Source bundle identifier, device model, recorded time-zone metadata. |
| activityCode | optional integer | HealthKit workout activity type raw value. |
| durationMin | number | Workout duration in minutes; not necessarily the difference between timestamps. |
| distances | object | Map of recorded distance identifiers to metres, possibly empty. |
| distanceType | optional string | Selected primary distance identifier. |
| distanceKm | optional number | Selected primary distance, in kilometres. |
| route | optional array of Fix | GPS positions, only when included and available. |

Example:

```json
{
  "id": "9AA460E9-FA14-4992-9E36-722B65A41A95",
  "type": "Cycling",
  "start": "2026-12-30T16:00:00.000Z",
  "end": "2026-12-30T17:00:00.000Z",
  "source": "Training app",
  "activityCode": 13,
  "durationMin": 60,
  "distances": {"HKQuantityTypeIdentifierDistanceCycling": 25000},
  "distanceType": "HKQuantityTypeIdentifierDistanceCycling",
  "distanceKm": 25,
  "route": [
    {"t": "2026-12-30T16:00:01.000Z", "lat": -41.29, "lon": 174.78, "alt": 12.5, "segment": 0}
  ]
}
```

A Fix has required `t` (timestamp), `lat` and `lon` (decimal degrees), optional `alt` (metres) and optional `segment` (integer segment index). Speed and accuracy may be used on-device but are not serialised. A missing route is not a deletion: route export is optional, and routes may arrive later in incremental sync for the same workout UUID. Do not overwrite a previously received route with an omitted route. Preserve segment boundaries; do not connect separate segments.

## Quantity series

| Field | Type | Meaning |
| --- | --- | --- |
| name | string | Stable v1 metric name, see catalogue below. |
| units | string | Quantity unit for every sample in this series. |
| identifier | optional string | Original HealthKit type identifier, if available. |
| data | array of Reading | Individual samples. |

Each Reading:

| Field | Type | Meaning |
| --- | --- | --- |
| id | UUID | HealthKit sample UUID or generated import UUID. |
| date | timestamp | Sample start, or point timestamp. |
| end | optional timestamp | Sample end. |
| qty | number | Numeric value in the series units. Percentages use 0–100, not 0–1. |
| source | string | Recording source display name. |
| device, bundle, timeZone | optional string | Device model, source app bundle and time-zone metadata. |
| linked | optional boolean | In reviewed workouts, true if the selected sample was explicitly linked to that workout in HealthKit; false for a time-matched sample. Omitted in regular sync and where not known. |

Metrics are raw samples, not necessarily unique observations of a physical event. Different apps/devices can record overlapping measurements. Use UUIDs to deduplicate delivery, not timestamp alone; use source and interval to calculate aggregates without double-counting. Metric samples are not nested under workout IDs. Associate them by time/source; `linked` is only meaningful in the reviewed workout context.

### Metric catalogue

| Group | Metric names | Units |
| --- | --- | --- |
| Heart rate | heart_rate | count/min |
| Recovery | resting_heart_rate; heart_rate_variability; vo2_max | count/min; ms; mL/kg/min |
| Sensors | cycling_power, running_power; cycling_cadence; cycling_speed, running_speed | W; count/min; m/s |
| Activity | step_count; active_energy; apple_exercise_time | count; kcal; min |
| Weight | weight_body_mass | kg |
| Resting energy | basal_energy | kcal |
| Composition | height, waist_circumference; body_mass_index; body_fat; lean_body_mass | m; count; %; kg |
| Vitals | respiratory_rate; oxygen_saturation; sleeping_wrist_temperature | count/min; %; degC |
| Distances | distance_walking_running, distance_cycling, distance_swimming, distance_downhill_snow_sports, distance_wheelchair, distance_skating, distance_rowing, distance_paddling, distance_cross_country_skiing | m |
| Mobility | walking_step_length, six_minute_walk_distance; walking_speed, stair_ascent_speed, stair_descent_speed; walking_double_support, walking_asymmetry, walking_steadiness; walking_heart_rate | m; m/s; %; count/min |
| Effort | physical_effort; stand_time; flights_climbed | kcal/(kg·hr); min; count |
| Environment | time_in_daylight; headphone_audio_exposure, environmental_audio_exposure | min; dBASPL |

Skating, rowing, paddling and cross-country skiing distance metrics are available from iOS 18. Available records depend on device, OS, sources, permissions and selected date range.

Nutrition:

| Units | Names |
| --- | --- |
| kcal | dietary_energy |
| mL | dietary_water |
| g | carbohydrates, total_fat, monosaturated_fat, polyunsaturated_fat, saturated_fat, fiber, protein, dietary_sugar |
| mg | caffeine, calcium, chloride, cholesterol, copper, iron, magnesium, manganese, niacin, pantothenic_acid, phosphorus, potassium, riboflavin, sodium, thiamin, vitamin_b6, vitamin_c, vitamin_e, zinc |
| mcg | biotin, chromium, folate, iodine, molybdenum, selenium, vitamin_a, vitamin_b12, vitamin_d, vitamin_k |

`monosaturated_fat` and `fiber` are wire-format names; do not correct their spelling when parsing. Imported workout files may provide additional series; preserve the provided name, identifier and unit.

## Sleep

A Sleep object has required `id` (UUID), `start` and `end` (timestamps), `stage` and `source` (strings); optional `timeZone` and `bundle` strings. Stages: `inBed`, `asleep`, `awake`, `core`, `deep`, `rem`, or `stage-N` for unknown HealthKit values. Sleep intervals and stages may overlap, including records from different sources.

## Deletions

A Deletion contains `id` (UUID) and `type` (string). Type is `workouts`, `sleep`, or a metric name from the catalogue. Delete the matching record and retain the tombstone as needed to handle retries. Deleting a workout must also remove its stored route. Deletion is not implied by absence from a page.

## Ingestion and compatibility

- Use keys such as (authenticated sender, record type, UUID). Keep units/identifiers and provenance; use upserts for repeated records.
- A later workout can augment an existing workout with a route. Treat route omission as unknown, not an instruction to erase the route. Deletions are explicit.
- Requests may be retried or replayed. Imported records can have new UUIDs if the source file is imported again.
- A page may be split into multiple requests. Workouts are not split across packets. The client normally splits JSON above approximately 6,000,000 bytes, but accepts a single record up to 90,000,000 bytes. Do not assume a fixed record count or single request per export.
- An empty array does not indicate that all data of that type was deleted or that permission was granted.
- Retain version and source information. Do not infer clinical diagnoses from sample data.

Source of truth: [Export.swift](../ios/Core/Export.swift), [Health.swift](../ios/App/Health.swift), [Range.swift](../ios/App/Range.swift), [Import.swift](../ios/Core/Import.swift).
