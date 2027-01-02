import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Why the sign-in on this device waits (one of gateCodes in cloud_api.dart:
/// the week's code, an update, the office's hours), or null. Then
/// SignInGateCover lies over the app.
final signInGateProvider = NotifierProvider<SignInGate, String?>(
  SignInGate.new,
);

class SignInGate extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? why) => state = why;
}
