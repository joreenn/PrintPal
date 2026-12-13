import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';

import 'order_store.dart' show OrderActionException;

const cloudinaryPdfLimit = 10000000;
const cloudinaryPdfLimitMessage = 'Choose a PDF that is 10 MB or smaller.';

class CloudinaryPdfService {
  CloudinaryPdfService(this.baseUrl, this.user);

  final Uri baseUrl;
  final User user;

  Future<void> upload(String id, Uint8List pdf) async {
    if (pdf.length > cloudinaryPdfLimit) {
      throw const OrderActionException(cloudinaryPdfLimitMessage);
    }
    await _request('PUT', id, pdf: pdf);
  }

  Future<Uint8List> read(String id) => _request('GET', id);

  Future<void> delete(String id) async {
    await _request('DELETE', id);
  }

  Future<Uint8List> _request(String method, String id, {Uint8List? pdf}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final token = await user.getIdToken();
      if (token == null) {
        throw const OrderActionException('Sign in again to access PDFs.');
      }
      final url = baseUrl.replace(
        pathSegments: [
          ...baseUrl.pathSegments.where((segment) => segment.isNotEmpty),
          'pdfs',
          id,
        ],
      );
      final request = await client.openUrl(method, url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (pdf != null) {
        request.headers.contentType = ContentType('application', 'pdf');
        request.contentLength = pdf.length;
        request.add(pdf);
      }
      const timeout = Duration(seconds: 60);
      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw OrderActionException(switch (response.statusCode) {
          401 => 'Sign in again to access PDFs.',
          403 => 'You do not have permission to access this PDF.',
          404 => 'This PDF could not be found.',
          413 => cloudinaryPdfLimitMessage,
          415 => 'Choose a readable PDF.',
          503 => 'The shop has not enabled its Cloudinary PDF service yet.',
          _ => 'The PDF service could not complete the request. Try again.',
        });
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (bytes.length + chunk.length > cloudinaryPdfLimit) {
          throw const OrderActionException(cloudinaryPdfLimitMessage);
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } on TimeoutException {
      throw const OrderActionException(
        'The PDF server took too long to respond. Try again.',
      );
    } on IOException {
      throw OrderActionException(
        baseUrl.scheme == 'http'
            ? 'Could not reach the PDF server. Check the shop computer and your connection.'
            : 'Could not reach the PDF server. Check your connection and try again.',
      );
    } finally {
      client.close(force: true);
    }
  }
}
