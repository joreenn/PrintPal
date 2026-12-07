import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show kDebugMode;

const _emulator = bool.fromEnvironment('PRINTPAL_FIREBASE_EMULATOR');
bool get useFirebaseEmulator => _emulator;
const _host = String.fromEnvironment(
  'PRINTPAL_FIREBASE_HOST',
  defaultValue: '10.0.2.2',
);
const _project = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _sender = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
const _bucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
const googleServerClientId = String.fromEnvironment(
  'FIREBASE_GOOGLE_WEB_CLIENT_ID',
);
const pdfServiceUrl = String.fromEnvironment('PRINTPAL_PDF_SERVICE_URL');

Uri? get cloudinaryServiceUri {
  if (_emulator || pdfServiceUrl.isEmpty) return null;
  final uri = Uri.parse(pdfServiceUrl);
  final local =
      kDebugMode &&
      uri.scheme == 'http' &&
      const {'10.0.2.2', '127.0.0.1', 'localhost'}.contains(uri.host);
  if ((!local && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException('Set a valid PDF service URL.');
  }
  return uri;
}

bool get useFirebase =>
    _emulator ||
    pdfServiceUrl.isNotEmpty ||
    const bool.fromEnvironment('PRINTPAL_FIREBASE') ||
    _project.isNotEmpty;

Future<FirebaseApp> initializePrintPalFirebase() async {
  final pdfService = cloudinaryServiceUri;
  if (!_emulator &&
      [_project, _apiKey, _appId, _sender].any((value) => value.isEmpty)) {
    throw const FormatException(
      'Firebase project configuration is incomplete.',
    );
  }
  if (!_emulator && pdfService == null && _bucket.isEmpty) {
    throw const FormatException('Set a Storage bucket or PDF service URL.');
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
            storageBucket: _bucket == '' ? null : _bucket,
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
