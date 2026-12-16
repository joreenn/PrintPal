# PrintPal

PrintPal is a Flutter app for sending PDF print orders to one shop and paying at pickup. Signed-in customers can see their order history. Guests can place and track one order on the current device. After an order is completed or rejected, a new order replaces the one shown. Leaving guest mode ends access to that order on the device. Staff update orders and can delete completed or rejected orders and their PDFs from **Shop queue → History**.

## Run with the Firebase Emulator Suite

Use Flutter 3.47 or later, an Android emulator, and the [Firebase CLI and Emulator Suite prerequisites](https://firebase.google.com/docs/emulator-suite/install_and_configure). In one terminal, start the Firebase emulators from the project folder.

```sh
firebase emulators:start --project demo-printpal --only auth,firestore,storage
```

In a second terminal, start PrintPal on the Android emulator.

```sh
flutter pub get
flutter run --dart-define=PRINTPAL_FIREBASE_EMULATOR=true
```

Register a customer account in PrintPal. For a staff account, open the Emulator Suite UI at `http://localhost:4000`, create an email and password user in Authentication, and copy its UID. In Firestore, create `staff/<UID>` with the Boolean field `individualAccount` set to `true`. Sign in with that account's email to open the shop queue.

## Use hosted Firebase with Cloudinary for PDFs

This setup uses Firebase Authentication and Firestore on Spark, with Cloudinary for PDF files. Use Node.js 22 or later for the PDF server and start with the Android emulator. Each PDF can be up to 10 MB.

1. In the Firebase Console, enable Email/Password, create the default Firestore database, and register the Android package `com.printpal.print_pal`. Download its `google-services.json`.
2. In the working copy outside OneDrive, copy `firebase.cloudinary.example.json` to `firebase.local.json`. Set the Firebase fields using the mapping below and keep `PRINTPAL_PDF_SERVICE_URL` as `http://10.0.2.2:8787` for the Android emulator.

   | PrintPal field | Value in the downloaded JSON |
   | --- | --- |
   | `FIREBASE_PROJECT_ID` | `project_info.project_id` |
   | `FIREBASE_MESSAGING_SENDER_ID` | `project_info.project_number` |
   | `FIREBASE_APP_ID` | `client_info.mobilesdk_app_id` for the PrintPal Android client |
   | `FIREBASE_API_KEY` | `api_key[0].current_key` for the same client |
   | `FIREBASE_GOOGLE_WEB_CLIENT_ID` | The `client_id` of the `oauth_client` entry with `client_type: 3` for the same Android client |

   To enable **Continue with Google** on Android, enable Google in Firebase Authentication, add the Android signing certificate's SHA-1 to the registered app, then download an updated `google-services.json`. Leave `FIREBASE_GOOGLE_WEB_CLIENT_ID` empty if Google sign-in is unavailable. Hosted accounts must verify their email before entering the app. Firebase sends a verification link when a user registers with email and password.

3. In Cloudinary, create a free account and copy the **API environment variable** from the dashboard. PrintPal stores PDFs as authenticated assets. The PDF server checks access and retrieves each file through Cloudinary's authenticated API.
4. Get Firebase Admin credentials for the server. In Firebase **Project settings → Service accounts**, generate a private key if your organization permits it and save the JSON outside the project. Copy `pdf-server/.env.example` to `pdf-server/.env`. Set the Firebase project ID, the absolute path to the Firebase key, and the Cloudinary API environment variable. Keep the key and the Cloudinary secret on the server.
5. Open **Firestore Database → Data** in the Firebase Console. In the `settings` collection, create a document with ID `pdfStorage` and a string field named `backend` with value `cloudinary`. This tells PrintPal to require a successful Cloudinary upload for every new order.
6. Deploy the Firestore rules from the PrintPal folder. Substitute your actual project ID. After deployment, enable **Anonymous** under **Authentication → Sign-in method** for guest checkout.

   ```powershell
   firebase.cmd deploy --only "firestore:rules" --project YOUR_PROJECT_ID
   ```

7. In one PowerShell tab, start the PDF server. Restart it after updating the server code. Leave it running.

   ```powershell
   cd "$env:LOCALAPPDATA\PrintPal\pdf-server"
   npm.cmd ci
   npm.cmd start
   ```

8. In a second PowerShell tab, start Flutter with the hosted settings. Use the Android ID from `flutter devices` if yours differs from `emulator-5554`.

   ```powershell
   cd "$env:LOCALAPPDATA\PrintPal"
   flutter run -d emulator-5554 --dart-define-from-file=firebase.local.json
   ```

Create a customer account and place an order with a test PDF. The online Firebase Console shows the order under Firestore. Cloudinary stores the PDF. Staff provisioned in Firestore can preview and download the PDF from the shop queue. The PDF server checks for abandoned uploads on startup and periodically while it runs. An unattached PDF becomes eligible for cleanup after 24 hours.

To run on phones outside your laptop, host the PDF server at an HTTPS origin and set `PRINTPAL_PDF_SERVICE_URL` to that origin. If your project also has older Firebase Storage orders, add their bucket as `FIREBASE_STORAGE_BUCKET` to keep opening those PDFs.

### Staff accounts and secret rotation

1. Give each staff member an individual Firebase Authentication account with a verified email address. Before deploying these changes, add `individualAccount` as a Boolean set to `true` on `staff/<UID>` for each approved individual account. Existing staff documents require this field to grant access.
2. Deploy the updated Firestore rules and, if you use Firebase Storage, the updated Storage rules. Restart the PDF server with the updated code and verify that an individual staff account can open the shop queue and its PDFs. Remove the old shared account's `staff/<UID>` document, disable that account, and revoke its Firebase refresh tokens.
3. Generate a replacement Cloudinary API key in the same product environment. Set `CLOUDINARY_URL` through the host's secret manager and set `FIREBASE_PROJECT_ID` in the server environment. Start the hosted service with `npm run start:hosted`. Use Application Default Credentials from the hosting platform when available. For local development, keep the replacement URL in the ignored `pdf-server/.env` and use `npm start`.
4. Confirm that the PDF service can upload and retrieve a test PDF with the replacement key. Disable every previously disclosed Cloudinary key that is still active.

See [Cloudinary key rotation](https://cloudinary.com/documentation/developer_onboarding_faq_find_credentials) and [Firebase session revocation](https://firebase.google.com/docs/auth/admin/manage-sessions).

### Android pickup notifications

Hosted Firebase builds configured with the Cloudinary PDF service can notify customers about ready orders, price revisions awaiting approval, and pickup confirmations that use a different time from the customer's request. A notification opens the corresponding order for its owner. Guests can receive updates for their current order.

Deploy the updated Firestore rules, restart the updated PDF server, and use the updated APK on the staff and customer devices. The server delivers queued updates using Firebase Cloud Messaging with its existing Firebase Admin credentials. The customer should allow notifications when prompted on Android. See [Firebase Cloud Messaging setup](https://firebase.google.com/docs/cloud-messaging/flutter/get-started).

## Use hosted Firebase with Firebase Storage

1. In the [Firebase console](https://console.firebase.google.com/), register Android package `com.printpal.print_pal` and download its `google-services.json`. Enable Email/Password sign-in, create the default Firestore database, and set up the default Storage bucket. Hosted Cloud Storage requires the [Blaze plan](https://firebase.google.com/docs/storage/flutter/start#before_you_begin).
2. Copy `firebase.local.example.json` to `firebase.local.json`. Use `project_info.project_id`, `project_info.project_number`, and `project_info.storage_bucket` for the project ID, sender ID, and bucket. Use the matching Android client's `client_info.mobilesdk_app_id` and `api_key[0].current_key` for the app ID and API key. If switching from Cloudinary, set the string value of `settings/pdfStorage.backend` in Firestore to `firebase` before placing new orders. Keep the PDF service running and its URL configured on builds that need to access existing Cloudinary orders.
3. Deploy the included rules with `firebase deploy --only firestore:rules,storage --project YOUR_PROJECT_ID`. If Firebase asks for permission for Storage rules to read Firestore, grant that access. Enable **Anonymous** under **Authentication → Sign-in method** for guest checkout, then grant individual staff access as described above.
4. Run `flutter run --dart-define-from-file=firebase.local.json`. Use the same configuration on the customer and shop devices so their orders sync. Firestore stores order data and rates. Storage stores PDFs up to 20 MB.

## Run on one device

Run `flutter run` without Firebase options to use the local demo. Switch between **My orders** and **Shop** to try both roles on the same device. Local demo orders and Firebase orders are stored independently.

If OneDrive blocks Flutter from writing generated files, copy the project to a local folder outside OneDrive and run the same commands there.

## Walk through the proposal

1. Open **New order** and select a 10-page PDF. Choose A4, Mixed, color pages `9, 10`, and two copies. The estimate is ₱112. Double-sided printing charges the same amount because the rates apply per printed side.
2. Review the cost, add contact details, choose a future pickup time, and place the order. Note the order number and Pending status.
3. Switch to the shop account or the local demo's **Shop** tab. Find the order in the active queue and review the PDF and print settings. Confirm a pickup time. To demonstrate a price change, submit a revised total with a reason before starting to print.
4. As the customer, open the order and approve the new total. As staff, start printing and mark the order ready. Open the **Ready for pickup** queue and record the payment to complete the order.
5. Use **Edit rates** to change future prices. Existing orders keep the rates that applied when they were submitted.
6. As staff, find the completed order in **History**. Select **Delete order** and confirm. The order and PDF are removed.

The updated staff app saves a separate payment when recording collection at pickup. Deploy the bundled Firestore rules before using the updated staff app with hosted Firebase. Analytics uses the actual collection date for new payments and the order date for older paid orders with an unknown collection date. Deleting an order and its PDF preserves its payment history.

Run `flutter analyze` and `flutter test` to verify the project. Build an installable demo with `flutter build apk --debug` and pass the same Firebase flag you used with `flutter run`.
