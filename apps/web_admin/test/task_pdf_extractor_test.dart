import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:bvdkkh_workspace_admin/features/tasks/data/task_pdf_extractor.dart';

import 'task_pdf_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('bvdkkh_pdfrx_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempDir.path;
    });
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });
  test('posts only the first page for one, two, and three page PDFs', () async {
    for (final sourcePageCount in [1, 2, 3]) {
      final source = textPdfFixture(sourcePageCount);
      final excerpt = await extractTaskPdfExcerpt(source);
      expect(excerpt.sourcePages, sourcePageCount);
      expect(excerpt.sentPages, 1);
      final form =
          FormData.fromMap({'file': taskPdfMultipartFile(excerpt.bytes)});
      final multipart = BytesBuilder();
      await for (final chunk in form.finalize()) {
        multipart.add(chunk);
      }
      final outbound = latin1.decode(multipart.takeBytes());
      expect(outbound, contains('filename="document.pdf"'));
      expect(outbound.toLowerCase(), contains('content-type: application/pdf'));
      final pdfStart = outbound.indexOf('%PDF-');
      final pdfEnd = outbound.indexOf('\r\n--${form.boundary}', pdfStart);
      expect(pdfStart, greaterThanOrEqualTo(0));
      expect(pdfEnd, greaterThan(pdfStart));
      expect(
          latin1.encode(outbound.substring(pdfStart, pdfEnd)), excerpt.bytes);
      final document = await PdfDocument.openData(excerpt.bytes);
      try {
        expect(document.pages, hasLength(1));
        final text = (await document.pages.single.loadText())?.fullText ?? '';
        expect(text, contains('PAGE_1_MARKER'));
        expect(text, isNot(contains('PAGE_2_MARKER')));
        expect(text, isNot(contains('PAGE_3_MARKER')));
      } finally {
        await document.dispose();
      }
    }
  });

  test('rejects a first page larger than 10 MiB', () async {
    final source =
        textPdfFixture(2, oversizedPages: {1: taskPdfMaxBytes + 1024});
    await expectLater(
      extractTaskPdfExcerpt(source),
      throwsA(isA<FormatException>()),
    );
  });
}
