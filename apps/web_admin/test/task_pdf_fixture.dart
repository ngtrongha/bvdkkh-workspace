import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

Uint8List textPdfFixture(int pageCount,
    {Map<int, int> oversizedPages = const {}}) {
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [${List.generate(pageCount, (i) => '${3 + i * 2} 0 R').join(' ')}] /Count $pageCount >>',
  ];
  for (var page = 1; page <= pageCount; page++) {
    final contentId = 4 + (page - 1) * 2;
    final payloadBytes = oversizedPages[page];
    final content = 'BT /F1 12 Tf 40 740 Td (PAGE_${page}_MARKER) Tj ET'
        '${payloadBytes == null ? '' : '\n%${_payload(payloadBytes)}\n'}';
    objects.add('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
        '/Resources << /Font << /F1 ${3 + pageCount * 2} 0 R >> >> '
        '/Contents $contentId 0 R >>');
    objects.add('<< /Length ${content.length} >>\nstream\n$content\nendstream');
  }
  objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');

  final pdf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(utf8.encode(pdf.toString()).length);
    pdf.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xrefOffset = utf8.encode(pdf.toString()).length;
  pdf.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    pdf.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  pdf.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
      'startxref\n$xrefOffset\n%%EOF\n');
  return Uint8List.fromList(utf8.encode(pdf.toString()));
}

String _payload(int length) {
  final random = Random(42);
  final bytes = Uint8List(length);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = random.nextInt(256);
  }
  return base64Encode(bytes);
}
