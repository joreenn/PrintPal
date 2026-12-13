import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/cloudinary_pdf_service.dart';
import 'package:print_pal/order_store.dart';

void main() {
  test(
    'PDF upload reports a disconnected server and retries after it returns',
    () async {
      final address = InternetAddress.loopbackIPv4;
      final socket = await ServerSocket.bind(address, 0);
      final url = Uri(scheme: 'http', host: address.address, port: socket.port);
      await socket.close();

      final service = CloudinaryPdfService(url, _TestUser());
      const orderId = 'PP-23456789';
      final pdf = Uint8List.fromList('%PDF-1.7'.codeUnits);
      await expectLater(
        service.upload(orderId, pdf),
        throwsA(
          isA<OrderActionException>().having(
            (error) => error.message,
            'message',
            'Could not reach the PDF server. Check the shop computer and your connection.',
          ),
        ),
      );

      final server = await HttpServer.bind(address, url.port);
      addTearDown(() => server.close(force: true));
      final receiveUpload = server.first.then((request) async {
        expect(request.method, 'PUT');
        expect(request.uri.path, '/pdfs/$orderId');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer test-token',
        );
        expect(request.headers.contentType?.mimeType, 'application/pdf');
        expect(await request.expand((chunk) => chunk).toList(), pdf);
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
      });
      await Future.wait([receiveUpload, service.upload(orderId, pdf)]);
    },
  );
}

class _TestUser extends Fake implements User {
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'test-token';
}
