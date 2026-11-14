import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';

const _emulator = bool.fromEnvironment('PRINTPAL_FIREBASE_EMULATOR');
const _host = String.fromEnvironment(
  'PRINTPAL_FIREBASE_HOST',
  defaultValue: '10.0.2.2',
);
const _project = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _sender = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
const _bucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');

bool get useFirebase =>
    _emulator ||
    const bool.fromEnvironment('PRINTPAL_FIREBASE') ||
    _project.isNotEmpty;

Future<FirebaseApp> initializePrintPalFirebase() async {
  if (!_emulator &&
      [
        _project,
        _apiKey,
        _appId,
        _sender,
        _bucket,
      ].any((value) => value.isEmpty)) {
    throw const FormatException(
      'Firebase project configuration is incomplete.',
    );
  }
  final app = await Firebase.initializeApp(
    options: _emulator
        ? const FirebaseOptions(
            projectId: 'demo-printpal',
            apiKey: 'demo-printpal-key',
            appId: '1:1234567890:android:1234567890abcdef',
            messagingSenderId: '1234567890',
            storageBucket: 'demo-printpal.appspot.com',
          )
        : const FirebaseOptions(
            projectId: _project,
            apiKey: _apiKey,
            appId: _appId,
            messagingSenderId: _sender,
            storageBucket: _bucket,
          ),
  );
  final firestore = FirebaseFirestore.instanceFor(app: app);
  firestore.settings = const Settings(persistenceEnabled: false);
  if (_emulator) {
    firestore.useFirestoreEmulator(_host, 8080);
    await FirebaseAuth.instanceFor(app: app).useAuthEmulator(_host, 9099);
    await FirebaseStorage.instanceFor(app: app).useStorageEmulator(_host, 9199);
  }
  return app;
}
