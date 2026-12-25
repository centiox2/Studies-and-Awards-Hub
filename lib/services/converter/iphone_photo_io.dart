import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../windows_ocr.dart' show windowsPowerShell;

String get iphonePhotoProblem => Platform.isWindows
    ? 'This PC can’t open iPhone HEIC photos yet. Get “HEIF Image '
          'Extensions” (and “HEVC Video Extensions”) from the Microsoft '
          'Store, or save the photo as JPG on the phone.'
    : 'This device can’t open iPhone HEIC photos. Save the photo as JPG '
          'first.';

// The paths arrive in environment variables, never inside the script.
const _script = r'''
$ErrorActionPreference = 'Stop'
try {
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
  $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
$asAction = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
  $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' })[0]
function Await($op, [Type]$type) {
  $task = $asTask.MakeGenericMethod($type).Invoke($null, @($op))
  $task.Wait(-1) | Out-Null
  $task.Result
}
[Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics, ContentType = WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.BitmapEncoder, Windows.Graphics, ContentType = WindowsRuntime] | Out-Null
$file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($env:CT_HEIC_IN)) ([Windows.Storage.StorageFile])
$from = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
$decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($from)) ([Windows.Graphics.Imaging.BitmapDecoder])
$bitmap = Await ($decoder.GetSoftwareBitmapAsync(
  [Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8,
  [Windows.Graphics.Imaging.BitmapAlphaMode]::Ignore,
  [Windows.Graphics.Imaging.BitmapTransform]::new(),
  [Windows.Graphics.Imaging.ExifOrientationMode]::RespectExifOrientation,
  [Windows.Graphics.Imaging.ColorManagementMode]::ColorManageToSRgb)) ([Windows.Graphics.Imaging.SoftwareBitmap])
$out = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($env:CT_HEIC_OUT)) ([Windows.Storage.StorageFile])
$to = Await ($out.OpenAsync([Windows.Storage.FileAccessMode]::ReadWrite)) ([Windows.Storage.Streams.IRandomAccessStream])
$encoder = Await ([Windows.Graphics.Imaging.BitmapEncoder]::CreateAsync([Windows.Graphics.Imaging.BitmapEncoder]::JpegEncoderId, $to)) ([Windows.Graphics.Imaging.BitmapEncoder])
$encoder.SetSoftwareBitmap($bitmap)
$asAction.Invoke($null, @($encoder.FlushAsync())).Wait(-1) | Out-Null
$to.Dispose()
$from.Dispose()
} catch { exit 4 }
''';

/// [heic] as a JPEG, read by Windows itself (when it has the free HEIF
/// extension); null when it can't. The two temporary files are deleted.
Future<Uint8List?> iphonePhotoAsJpeg(Uint8List heic) async {
  if (!Platform.isWindows) return null;
  final dir = await Directory((await getTemporaryDirectory()).path)
      .createTemp('sa_hub_photo_');
  try {
    final from = File(p.join(dir.path, 'in.heic'));
    final to = File(p.join(dir.path, 'out.jpg'));
    await from.writeAsBytes(heic, flush: true);
    await to.create();
    final process = await Process.start(
      windowsPowerShell(Platform.environment),
      [
        '-WindowStyle', 'Hidden', '-NoProfile', '-NonInteractive', //
        '-ExecutionPolicy', 'Bypass', '-EncodedCommand',
        base64.encode([
          for (final u in _script.codeUnits) ...[u & 0xff, u >> 8],
        ]),
      ],
      environment: {
        'CT_HEIC_IN': from.absolute.path.replaceAll('/', r'\'),
        'CT_HEIC_OUT': to.absolute.path.replaceAll('/', r'\'),
      },
    );
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    final code = await process.exitCode.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    if (code != 0 || await to.length() == 0) return null;
    return await to.readAsBytes();
  } on IOException {
    return null;
  } finally {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Tried again by the system's own clean-up.
    }
  }
}
