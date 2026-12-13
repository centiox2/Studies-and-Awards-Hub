/// Endings Windows runs instead of opening: programs, scripts, shortcuts.
/// The same list as the database (private.risky_file_name) and the Drive
/// function (riskyFileName), which refuse to store them.
const _riskyEndings = {
  'exe', 'com', 'scr', 'pif', 'cpl', 'msi', 'msp', 'mst', 'msc', 'dll', //
  'sys', 'drv', 'bat', 'cmd', 'ps1', 'ps1xml', 'ps2', 'psc1', 'psm1',
  'psd1', 'vb', 'vbs', 'vbe', 'js', 'jse', 'ws', 'wsf', 'wsc', 'wsh', 'hta',
  'lnk', 'url', 'scf', 'inf', 'reg', 'jar', 'application', 'appref-ms',
  'appx', 'appxbundle', 'msix', 'msixbundle', 'gadget', 'chm', 'iso', 'img',
  'vhd', 'vhdx', 'apk', 'sh', 'settingcontent-ms', 'library-ms',
  'search-ms', 'xll', 'xlam', 'ppam',
};

/// A program or script rather than a document, so never attached or opened.
/// Trailing dots and spaces are dropped first, as Windows does.
bool riskyFileName(String name) {
  final n = name.replaceFirst(RegExp(r'[. ]+$'), '');
  final dot = n.lastIndexOf('.');
  return dot >= 0 && _riskyEndings.contains(n.substring(dot + 1).toLowerCase());
}
