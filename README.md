# SendMyHealth

I believe you should always have free access to your own health data, whatever app recorded it. You should be able to use it any way you like, including setting up a secure automation that sends it to a destination you choose.

Many workout and nutrition apps save data to Apple Health. That makes it a useful place to collect records from different apps and devices. SendMyHealth exports those records together so you can analyse them yourself. For example, you can compare your carbohydrate intake with the duration and intensity of your training sessions.

## Features

| Feature | What’s included |
| --- | --- |
| Workouts | Recording source, distance, heart rate, sensor readings and optional GPS routes. Heart rate readings can be matched by time when a different device recorded them. |
| Nutrition | A five-day shortcut for recent entries, with custom dates for longer periods. |
| Health records | 15 categories, including sleep, activity, weight and recovery. Exports can cover a date range or your full available history. |
| Files | FIT, GPX and TCX import. CSV and JSON export, plus TCX and GPX for individual workouts. GPX requires a route. |
| Destinations | Local files, the iOS share sheet, HTTPS servers, WebDAV folders and S3-compatible storage. |
| Automation | One-time transfers or background sync with separate settings for each destination. iOS controls when background sync runs. |
| Privacy | Read-only access to Apple Health, optional password protection for ZIP files and GPS export off by default. No SendMyHealth account required. |

[Privacy policy](ios/App/PRIVACY.md) · [Support](SUPPORT.md)

## Developer documentation

- [JSON export format and metric catalogue](docs/JSON.md)
- [Webhook receiver, authentication, QR pairing and archive backup protocol](docs/WEBHOOK.md)

## Acknowledgement

Inspired by Elijah Murray’s [Actually Free Health Data](https://github.com/elijahmurray/actually-free-health-data).

## License

The app source is available under the [MIT license](LICENSE). Dependencies have their own terms, including [Garmin’s FIT SDK](https://github.com/garmin/fit-swift-sdk/blob/main/LICENSE.txt), [ZipArchive](https://github.com/ZipArchive/ZipArchive/blob/master/LICENSE.txt) and [Swift Collections](https://github.com/apple/swift-collections/blob/main/LICENSE.txt).
