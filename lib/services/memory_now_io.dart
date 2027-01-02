import 'dart:io';

/// The app's memory and the processor's cores.
int? nowMb() => ProcessInfo.currentRss ~/ (1024 * 1024);
int? peakMb() => ProcessInfo.maxRss ~/ (1024 * 1024);
int? cores() => Platform.numberOfProcessors;
