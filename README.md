# SendMyHealth

I believe you should always have free access to your own health data, whatever app recorded it. You should be able to use it any way you like, including setting up a secure automation that sends it to a destination you choose.

Many workout and nutrition apps save data to Apple Health. That makes it a useful place to bring together records from different apps and devices. Getting that data back out in a consistent format can be harder than it should be.

With SendMyHealth, you can export your data whenever you want, wherever you want. Save a file once, send an update manually or set up automatic sync. All three are free.

You can export workout and nutrition records together for your own analysis. For example, you can compare your carbohydrate intake with the duration and intensity of your training sessions.

## Features

| Feature | What’s included |
| --- | --- |
| Workouts | Recording source, distance, heart rate, sensor readings and optional GPS routes. Heart rate readings can be matched by time when a different device recorded them. |
| Nutrition | A five-day shortcut for recent entries, with custom dates for longer periods. |
| Health records | 15 categories, including sleep, activity, weight and recovery. Exports can cover a date range or your full available history. |
| Files | FIT, GPX and TCX import. CSV and JSON export, plus TCX and GPX for individual workouts. GPX requires a route. |
| Destinations | Files on your iPhone, the iOS share sheet, HTTPS webhooks, WebDAV folders and S3-compatible storage. |
| Automation | One-time transfers or background sync with separate settings for each destination. iOS controls when background sync runs. |
| QR setup | Scan a code to connect a webhook. You confirm the address and choose whether to enable automatic sync. |

## Security

- **Webhooks** accept JSON over HTTPS. You can use a bearer token, custom HTTP headers and an optional client certificate for mutual TLS (mTLS).
- **Client-side encryption** lets you encrypt WebDAV and S3 files on your iPhone with AES-256-GCM before upload. Keep a copy of the recovery key.
- **ZIP passwords** protect files you share or upload to WebDAV or S3. Each destination has its own settings. Webhook receivers can read the records you send them.
- **iOS Keychain** stores saved credentials, destination settings and sync progress on your device.

## Privacy

SendMyHealth only sends your health records to destinations you authorise. Apple Health access is read-only, and GPS export is off by default. You can use the app without an account or a server.

SendMyHealth is open source. You can review [how the app reads Apple Health](ios/App/Health.swift), [sends records](ios/App/Delivery.swift) and [encrypts files](ios/App/Storage.swift).

[Privacy policy](ios/App/PRIVACY.md) · [Support](SUPPORT.md)

## Developer documentation

- [JSON export format and metric catalogue](docs/JSON.md)
- [Webhook receiver, authentication and archive backups](docs/WEBHOOK.md)
- [QR code format and examples](docs/WEBHOOK.md#5-optional-qr-provisioning) for static setup and one-time pairing

## Acknowledgement

Inspired by Elijah Murray’s [Actually Free Health Data](https://github.com/elijahmurray/actually-free-health-data).

## License

The app source is available under the [MIT license](LICENSE). Dependencies have their own terms, including [Garmin’s FIT SDK](https://github.com/garmin/fit-swift-sdk/blob/main/LICENSE.txt), [ZipArchive](https://github.com/ZipArchive/ZipArchive/blob/master/LICENSE.txt) and [Swift Collections](https://github.com/apple/swift-collections/blob/main/LICENSE.txt).
