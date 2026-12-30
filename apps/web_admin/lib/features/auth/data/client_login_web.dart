import 'package:web/web.dart' as web;

String? takeClientLoginTicket() {
  final url = Uri.base;
  if (url.path != '/client-login') return null;

  web.window.history.replaceState(null, '', '/login');
  final allowed = web.document.querySelector(
    'meta[name="webadmin-client-login"]',
  );
  if (url.scheme != 'https' || allowed == null) return null;

  final ticket = url.fragment;
  return RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(ticket) ? ticket : null;
}
