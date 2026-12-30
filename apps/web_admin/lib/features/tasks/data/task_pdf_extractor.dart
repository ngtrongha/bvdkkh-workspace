import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:pdfrx/pdfrx.dart';

const taskPdfMaxBytes = 10 * 1024 * 1024;

MultipartFile taskPdfMultipartFile(Uint8List bytes) => MultipartFile.fromBytes(
      bytes,
      filename: 'document.pdf',
      contentType: DioMediaType('application', 'pdf'),
    );

Future<({Uint8List bytes, int sourcePages, int sentPages})>
    extractTaskPdfExcerpt(
  Uint8List bytes, {
  bool Function()? isCancelled,
}) async {
  void checkCancelled() {
    if (isCancelled?.call() == true) {
      throw StateError('PDF extraction cancelled');
    }
  }

  PdfDocument? source;
  try {
    await pdfrxFlutterInitialize();
    checkCancelled();
    source = await PdfDocument.openData(bytes);
    checkCancelled();
    final sourcePages = source.pages.length;
    if (sourcePages == 0) throw const FormatException('PDF không có trang.');
    final excerpt = await _extractFirstPage(source, isCancelled);
    if (excerpt.length > taskPdfMaxBytes) {
      throw const FormatException('Trang đầu PDF vượt quá giới hạn 10 MiB.');
    }
    checkCancelled();
    return (bytes: excerpt, sourcePages: sourcePages, sentPages: 1);
  } finally {
    await source?.dispose();
  }
}

Future<Uint8List> _extractFirstPage(
  PdfDocument source,
  bool Function()? isCancelled,
) async {
  void checkCancelled() {
    if (isCancelled?.call() == true) {
      throw StateError('PDF extraction cancelled');
    }
  }

  PdfDocument? output;
  try {
    checkCancelled();
    output = await PdfDocument.createNew(sourceName: 'task-document.pdf');
    output.pages = source.pages.take(1).toList();
    final result = await output.encodePdf();
    checkCancelled();
    final check = await PdfDocument.openData(result);
    try {
      if (check.pages.length != 1) {
        throw const FormatException('Unable to extract PDF pages.');
      }
    } finally {
      await check.dispose();
    }
    return result;
  } finally {
    await output?.dispose();
  }
}
