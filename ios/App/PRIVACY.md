# SendMyHealth privacy policy

30 December 2026

You can use SendMyHealth without an account or a server. I don’t receive a copy of your workouts, health records or files when you use the app. There are no ads or third-party analytics in the app.

## What the app reads

You choose what SendMyHealth can read in Apple Health. This can include workouts, routes, heart rate, cycling and running sensors, activity, sleep, body measurements, nutrition, mobility, vital signs and environmental exposure. The app uses these records to show workouts, match readings by time and prepare exports. It doesn’t write to Apple Health.

You can also open a GPX, TCX or FIT file. The app reads it on your phone. Route previews use Apple Maps, which may request map data for the area shown. Leaving GPS out of an export doesn’t hide the map on your screen.

## Where your records go

Export file creates a temporary ZIP on your phone. You choose where to save or share it. Anyone with an unprotected copy can read it. Password protection leaves the names of files inside the ZIP visible.

A one-time send goes to the destination you confirm. If you enable automatic sync, the app can send selected records in the background. A server can read the records it receives. WebDAV and S3 uploads use the protection you set for that destination. The password switch on Export only applies to the ZIP you create there.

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
