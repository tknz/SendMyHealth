# SendMyHealth privacy policy

30 December 2026

SendMyHealth only sends your health records to destinations you authorise. You can use it without an account or a server. I don’t receive a copy of your workouts, health records or files. The app has no ads or third-party analytics.

SendMyHealth is open source. You can review the code to verify how the app reads, stores and sends your data at https://github.com/tknz/SendMyHealth

## What the app reads

You choose what SendMyHealth can read in Apple Health. This can include workouts, routes, heart rate, cycling and running sensors, activity, sleep, body measurements, nutrition, mobility, vital signs and environmental exposure. The app uses these records to show workouts, match readings by time and prepare exports. It doesn’t write to Apple Health.

You can also open a GPX, TCX or FIT file. The app reads it on your phone. Route previews use Apple Maps, which may request map data for the area shown. Leaving GPS out of an export doesn’t hide the map on your screen.

## Where your records go

Wherever you select as a destination.

When you export a file, the app creates a temporary ZIP on your iPhone. You choose where to save it or who to share it with. Anyone with an unprotected copy can read it. A ZIP password protects the contents but leaves the filenames visible.

For a one-time transfer, you confirm the destination before sending. If you authorise automatic sync, the app can send the categories you selected to that destination in the background. GPS export is off by default.

A webhook receives your records over HTTPS and can read them. For WebDAV and S3, you can protect ZIP files with a password, encrypt the entire file on your iPhone with a recovery key, or use both. The password switch on Export applies only to the ZIP you create there.

Backing up an existing Apple Health ZIP sends the whole file, including any routes and records outside your usual selection. Check the address and who runs the server before uploading.

A destination can see connection details such as your IP address. Its operator controls access, retention and deletion. Removing a destination or changing Health permissions won’t recall a copy you’ve sent.

## What stays on your phone

For WebDAV and S3 sync, the app keeps the current batch on your phone so an interrupted upload can resume. These files use iPhone file protection and are excluded from backups. They remain until the batch finishes or you delete the destination. Pausing sync keeps the pending batch. If you want to discard it, delete the destination before resuming.

The app stores destination settings, credentials, sync progress and up to 24 recent transfer receipts in the device Keychain. These can persist after uninstalling. Temporary export files are marked for deletion when the app releases them. Keep your own copy of any password you need to open a saved ZIP.

The camera or an image you select can supply a setup QR code. The app reads the code locally. Connecting to a server can send setup details to that server. Apple handles optional tips through the App Store.

## Your choices

Change read permissions in Health under your profile. In Destinations, pause sync or delete the connection. In History, use Clear history to remove local receipts. Delete saved files wherever you put them. For remote copies, contact the operator of the destination you chose.

## Questions

For general questions, open an issue at https://github.com/tknz/SendMyHealth/issues. GitHub processes what you post. Treat issues as public. Leave out health data, maps, screenshots with personal details, server addresses, passwords and QR codes.
