/// The way to the sign-in service (`accounts/` in this repository), and what
/// to tell people when there is no way.
library;

import 'dart:async';

import 'package:http/http.dart' as http;

import '../net/network_gate.dart';

/// Why signing in doesn't work right now. None of it touches the rest of the
/// app, which the message says too.
enum AccountTrouble {
  offlineMode(
    'Holdfast is set to offline',
    'Signing in needs the internet once. You can switch offline mode off in Settings.',
  ),
  noInternet(
    'No answer from the internet',
    'Signing in needs the internet once. Check your connection and try again.',
  ),

  /// The internet works, and the service doesn't.
  down(
    'Signing in is down right now',
    'The service behind it, Cloudflare, isn’t answering. Nothing is wrong with your device or your account.',
  ),
  busy(
    'Too many people are signing in',
    'The service behind it has reached its limit for now. Try again later today.',
  );

  const AccountTrouble(this.title, this.why);
  final String title, why;

  /// What goes on without it.
  static const meanwhile = 'Meanwhile you can use everything else: maps, directions and warnings don’t need an account.';

  /// Somebody may be here because they want to report something right now.
  static const danger = 'In danger? Don’t wait for this. Call your local emergency number.';
}

class AccountService {
  AccountService(
    this.address, {
    required http.Client client,
    required this.somethingElseAnswers,
    this.patience = const Duration(seconds: 8),
  }) : _client = client;

  final Uri address;

  /// Whether the internet works apart from this. The app asks its map server,
  /// which it talks to anyway, so nobody new hears about it.
  final Future<bool> Function() somethingElseAnswers;

  /// A weak signal is slow, and people wait for this one.
  final Duration patience;
  final http.Client _client;

  /// Where somebody deletes their account: a page in the browser, so that it
  /// also works without the app, and there is one way to do it.
  Uri get deletePage => address.resolve('/delete');

  /// Null when signing in can go ahead.
  ///
  /// Asked before the browser opens: with the service down, people would be
  /// left there with somebody else's error page.
  Future<AccountTrouble?> trouble() async {
    try {
      final answer = await _client.get(address.resolve('/ready')).timeout(patience);
      // Cloudflare's own page for a used-up day carries this number, under a
      // status that others use as well.
      if (answer.statusCode == 429 || answer.body.contains('1027')) return AccountTrouble.busy;
      // Not only 200: a Wi-Fi that wants you to log in answers everything, with a page of its own.
      if (answer.statusCode == 200 && answer.body.contains('"ready":true')) return null;
      if (answer.statusCode < 500) return AccountTrouble.noInternet;
      return AccountTrouble.down;
    } on OfflineModeException {
      return AccountTrouble.offlineMode;
    } on Object {
      // No answer at all. Is it them, or us?
      try {
        if (await somethingElseAnswers().timeout(patience)) return AccountTrouble.down;
      } on Object {
        // Nothing answers.
      }
      return AccountTrouble.noInternet;
    }
  }
}
