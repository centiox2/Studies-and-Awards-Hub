/// Endings that can run code when opened: programs, scripts, shortcuts,
/// macro-enabled Office files and web pages.
/// The same list as the database (private.risky_file_name) and the Drive
/// function (riskyFileName), which refuse to store them.
final _trailing = RegExp(
  r'[\s.\u180e\u200b-\u200f\u202a-\u202e\u2060-\u2064\ufeff]+$',
);

const _riskyEndings = {
  'exe', 'com', 'scr', 'pif', 'cpl', 'msi', 'msp', 'mst', 'msc', 'dll', //
  'sys', 'drv', 'bat', 'cmd', 'ps1', 'ps1xml', 'ps2', 'psc1', 'psm1',
  'psd1', 'vb', 'vbs', 'vbe', 'js', 'jse', 'ws', 'wsf', 'wsc', 'wsh', 'hta',
  'lnk', 'url', 'scf', 'inf', 'reg', 'jar', 'application', 'appref-ms',
  'appx', 'appxbundle', 'msix', 'msixbundle', 'gadget', 'chm', 'iso', 'img',
  'vhd', 'vhdx', 'apk', 'sh', 'settingcontent-ms', 'library-ms',
  'search-ms', 'xll', 'xlam', 'ppam', 'xla', 'xlm', 'msh', 'msh1', 'msh2',
  'mshxml', 'appinstaller', 'wsb', 'diagcab', 'jnlp',
  // Scripts for a language that may be installed, and Access databases
  // (they run their macros when opened).
  'py', 'pyw', 'pyc', 'pyz', 'mdb', 'mde', 'accdb', 'accde', 'accdr', 'ade',
  'adp',
  // Connections, queries, themes and installers that fetch or run something.
  'rdp', 'iqy', 'oqy', 'dqy', 'rqy', 'slk', 'theme', 'themepack', 'cab',
  'sct', 'website', 'searchconnector-ms', 'contact', 'hlp', 'wll', 'vsto',
  'xbap', 'diagpkg', 'pyzw',
  // Office files that can carry macros, and pages or drawings that can run
  // scripts in the browser.
  'docm', 'dotm', 'xlsm', 'xltm', 'xlsb', 'pptm', 'potm', 'ppsm', 'sldm',
  'html', 'htm', 'xhtml', 'shtml', 'mht', 'mhtml', 'svg', 'svgz',
};

/// A program or script rather than a document, so never attached or opened.
/// Trailing dots and spaces are dropped first, as Windows does, and so are
/// any other spaces or invisible characters at the end ("x.exe\u00a0").
bool riskyFileName(String name) {
  final n = name.replaceFirst(_trailing, '');
  final dot = n.lastIndexOf('.');
  return dot >= 0 && _riskyEndings.contains(n.substring(dot + 1).toLowerCase());
}
