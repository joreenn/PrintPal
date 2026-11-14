# PrintPal

PrintPal is a Flutter app for sending PDF print orders to one shop and paying at pickup. Customers create and read their orders. Staff update orders and can delete completed or rejected orders and their PDFs from **Shop queue → History**.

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

Register a customer account in PrintPal. For a staff account, open the Emulator Suite UI at `http://localhost:4000`, create an email and password user in Authentication, copy its UID, and create a Firestore document at `staff/<UID>`. The document itself grants staff access. Delete it to revoke access. Sign in with the staff account to open the shop queue.

## Connect a hosted Firebase project

1. In the [Firebase console](https://console.firebase.google.com/), register Android package `com.printpal.print_pal` and download its `google-services.json`. Enable Email/Password sign-in, create the default Firestore database, and set up the default Storage bucket. Hosted Cloud Storage requires the [Blaze plan](https://firebase.google.com/docs/storage/flutter/start#before_you_begin).
2. Copy `firebase.local.example.json` to `firebase.local.json`. Use `project_info.project_id`, `project_info.project_number`, and `project_info.storage_bucket` for the project ID, sender ID, and bucket. Use the matching Android client's `client_info.mobilesdk_app_id` and `api_key[0].current_key` for the app ID and API key.
3. Deploy the included rules with `firebase deploy --only firestore:rules,storage --project YOUR_PROJECT_ID`. If Firebase asks for permission for Storage rules to read Firestore, grant that access. Provision staff with a `staff/<UID>` document as above using the hosted console.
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

Run `flutter analyze` and `flutter test` to verify the project. Build an installable demo with `flutter build apk --debug` and pass the same Firebase flag you used with `flutter run`.
