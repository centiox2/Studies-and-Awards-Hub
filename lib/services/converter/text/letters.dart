/// What a PDF font's codes and letter names stand for.
library;

const _winHigh = '€\u0000‚ƒ„…†‡ˆ‰Š‹Œ\u0000Ž\u0000\u0000‘’“”•–—˜™š›œ\u0000žŸ';

const _macHigh =
    'ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø'
    '¿¡¬√ƒ≈∆«»…\u00a0ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄€‹›ﬁﬂ‡·‚„‰ÂÊÁËÈÍÎÏÌÓÔ\uf8ffÒÚÛÙıˆ˜¯˘˙˚¸˝˛ˇ';

const _standard = {
  0x27: '’', 0x60: '‘', 0xa1: '¡', 0xa2: '¢', 0xa3: '£', 0xa4: '⁄', //
  0xa5: '¥', 0xa6: 'ƒ', 0xa7: '§', 0xa8: '¤', 0xa9: "'", 0xaa: '“',
  0xab: '«', 0xac: '‹', 0xad: '›', 0xae: 'ﬁ', 0xaf: 'ﬂ', 0xb1: '–',
  0xb2: '†', 0xb3: '‡', 0xb4: '·', 0xb6: '¶', 0xb7: '•', 0xb8: '‚',
  0xb9: '„', 0xba: '”', 0xbb: '»', 0xbc: '…', 0xbd: '‰', 0xbf: '¿',
  0xc1: '`', 0xc2: '´', 0xc3: 'ˆ', 0xc4: '˜', 0xc5: '¯', 0xc6: '˘',
  0xc7: '˙', 0xc8: '¨', 0xca: '˚', 0xcb: '¸', 0xcd: '˝', 0xce: '˛',
  0xcf: 'ˇ', 0xd0: '—', 0xe1: 'Æ', 0xe3: 'ª', 0xe8: 'Ł', 0xe9: 'Ø',
  0xea: 'Œ', 0xeb: 'º', 0xf1: 'æ', 0xf5: 'ı', 0xf8: 'ł', 0xf9: 'ø',
  0xfa: 'œ', 0xfb: 'ß',
};

/// What [code] is in the encoding [name] (WinAnsiEncoding ...), or null.
String? letterOf(String name, int code) {
  if (code < 32) return null;
  if (name == 'StandardEncoding') {
    return _standard[code] ?? (code < 127 ? String.fromCharCode(code) : null);
  }
  if (code < 127) return String.fromCharCode(code);
  if (name == 'MacRomanEncoding') {
    return code < 128 ? null : _macHigh[code - 128];
  }
  if (code >= 160) return String.fromCharCode(code);
  final c = code < 128 ? null : _winHigh[code - 128];
  return c == '\u0000' ? null : c;
}

const _named = {
  'space': ' ', 'exclam': '!', 'quotedbl': '"', 'numbersign': '#', //
  'dollar': r'$', 'percent': '%', 'ampersand': '&', 'quotesingle': "'",
  'parenleft': '(', 'parenright': ')', 'asterisk': '*', 'plus': '+',
  'comma': ',', 'hyphen': '-', 'period': '.', 'slash': '/', 'zero': '0',
  'one': '1', 'two': '2', 'three': '3', 'four': '4', 'five': '5',
  'six': '6', 'seven': '7', 'eight': '8', 'nine': '9', 'colon': ':',
  'semicolon': ';', 'less': '<', 'equal': '=', 'greater': '>',
  'question': '?', 'at': '@', 'bracketleft': '[', 'backslash': r'\',
  'bracketright': ']', 'asciicircum': '^', 'underscore': '_', 'grave': '`',
  'braceleft': '{', 'bar': '|', 'braceright': '}', 'asciitilde': '~',
  'exclamdown': '¡', 'cent': '¢', 'sterling': '£', 'currency': '¤',
  'yen': '¥', 'brokenbar': '¦', 'section': '§', 'dieresis': '¨',
  'copyright': '©', 'ordfeminine': 'ª', 'guillemotleft': '«',
  'logicalnot': '¬', 'softhyphen': '\u00ad', 'sfthyphen': '\u00ad',
  'registered': '®', 'macron': '¯', 'degree': '°', 'plusminus': '±',
  'twosuperior': '²', 'threesuperior': '³', 'acute': '´', 'mu': 'µ',
  'paragraph': '¶', 'periodcentered': '·', 'middot': '·', 'cedilla': '¸',
  'onesuperior': '¹', 'ordmasculine': 'º', 'guillemotright': '»',
  'onequarter': '¼', 'onehalf': '½', 'threequarters': '¾',
  'questiondown': '¿', 'AE': 'Æ', 'ae': 'æ', 'OE': 'Œ', 'oe': 'œ',
  'Eth': 'Ð', 'eth': 'ð', 'Thorn': 'Þ', 'thorn': 'þ', 'germandbls': 'ß',
  'Oslash': 'Ø', 'oslash': 'ø', 'Lslash': 'Ł', 'lslash': 'ł',
  'Dcroat': 'Đ', 'dcroat': 'đ', 'dotlessi': 'ı', 'multiply': '×',
  'divide': '÷', 'florin': 'ƒ', 'circumflex': 'ˆ', 'caron': 'ˇ',
  'breve': '˘', 'dotaccent': '˙', 'ring': '˚', 'ogonek': '˛',
  'tilde': '˜', 'hungarumlaut': '˝', 'endash': '–', 'emdash': '—',
  'quoteleft': '‘', 'quoteright': '’', 'quotesinglbase': '‚',
  'quotedblleft': '“', 'quotedblright': '”', 'quotedblbase': '„',
  'dagger': '†', 'daggerdbl': '‡', 'bullet': '•', 'ellipsis': '…',
  'perthousand': '‰', 'guilsinglleft': '‹', 'guilsinglright': '›',
  'fraction': '⁄', 'Euro': '€', 'euro': '€', 'trademark': '™',
  'minus': '−', 'fi': 'fi', 'fl': 'fl', 'ff': 'ff', 'ffi': 'ffi',
  'ffl': 'ffl', 'nbspace': '\u00a0', 'nonbreakingspace': '\u00a0',
  'notequal': '≠', 'lessequal': '≤', 'greaterequal': '≥',
  'infinity': '∞', 'arrowright': '→', 'arrowleft': '←', 'checkmark': '✓',
  'a20': '✔', 'a19': '✓', 'filledbox': '■', 'H18073': '□', 'square': '□',
};

/// Per accent: the plain letters, and the same with it.
const _accents = {
  'acute': ('AEIOUYaeiouyCcNnSsZzLlRr', 'ÁÉÍÓÚÝáéíóúýĆćŃńŚśŹźĹĺŔŕ'),
  'grave': ('AEIOUaeiou', 'ÀÈÌÒÙàèìòù'),
  'circumflex': ('AEIOUaeiouCcGgSsWwYy', 'ÂÊÎÔÛâêîôûĈĉĜĝŜŝŴŵŶŷ'),
  'dieresis': ('AEIOUYaeiouy', 'ÄËÏÖÜŸäëïöüÿ'),
  'tilde': ('ANOIUanoiu', 'ÃÑÕĨŨãñõĩũ'),
  'ring': ('AaUu', 'ÅåŮů'),
  'caron': ('CcSsZzRrNnEeDdTt', 'ČčŠšŽžŘřŇňĚěĎďŤť'),
  'cedilla': ('CcSs', 'ÇçŞş'),
  'commaaccent': ('SsTtGgKkLlNnRr', 'ȘșȚțĢģĶķĻļŅņŖŗ'),
  'ogonek': ('AaEeIiUu', 'ĄąĘęĮįŲų'),
  'macron': ('AEIOUaeiou', 'ĀĒĪŌŪāēīōū'),
  'breve': ('AaGgUu', 'ĂăĞğŬŭ'),
  'dotaccent': ('ZzEeIGgCc', 'ŻżĖėİĠġĊċ'),
  'dot': ('ZzEeIGgCc', 'ŻżĖėİĠġĊċ'),
  'hungarumlaut': ('OoUu', 'ŐőŰű'),
};

/// What the letter called [name] in a font is ("eacute"), or null.
String? letterNamed(String name) {
  final known = _named[name];
  if (known != null) return known;
  if (name.length == 1) return name;
  final uni = RegExp(r'^(?:uni([0-9A-F]{4})|u([0-9A-F]{4,6}))')
      .firstMatch(name);
  if (uni != null) {
    final v = int.parse(uni[1] ?? uni[2]!, radix: 16);
    if (v > 0 && v <= 0x10ffff && (v < 0xd800 || v > 0xdfff)) {
      return String.fromCharCode(v);
    }
    return null;
  }
  // "one.lining", "f_i".
  final dot = name.indexOf('.');
  if (dot > 0) return letterNamed(name.substring(0, dot));
  if (name.contains('_')) {
    final parts = [for (final p in name.split('_')) letterNamed(p)];
    return parts.contains(null) ? null : parts.join();
  }
  final accent = _accents[name.substring(1)];
  if (accent != null) {
    final i = accent.$1.indexOf(name[0]);
    if (i >= 0) return accent.$2[i];
  }
  return null;
}
