import 'package:client_tracker/services/cloud/supabase_cloud_api.dart';
import 'package:client_tracker/services/risky_files.dart';
import 'package:client_tracker/services/windows_ocr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('programs and scripts are never attached or opened', () {
    for (final bad in [
      'setup.exe',
      'Offer letter.pdf.exe',
      'X.EXE',
      'run.bat',
      'a.lnk',
      'page.hta',
      'evil.exe.',
      'evil.exe . ',
      's.ps1',
      'k.js',
      'invoice.docm',
      'Budget.XLSM',
      'page.html',
      'logo.svg',
      'evil.exe\u00a0',
      'evil.exe\u200b',
      'evil.exe\u3000.',
      'run.py',
      'app.jnlp',
      'data.accdb',
      'office.rdp',
      'prices.iqy',
      'Budget.SLK',
      'x.searchconnector-ms',
    ]) {
      expect(riskyFileName(bad), isTrue, reason: bad);
    }
    for (final ok in [
      'Passport.pdf',
      'photo.JPG',
      'budget.xlsx',
      'letter.docx',
      'notes.txt',
      'noext',
      '',
      'archive.zip',
      'exe',
    ]) {
      expect(riskyFileName(ok), isFalse, reason: ok);
    }
  });

  test('PowerShell is started by its full path', () {
    const end = r'\System32\WindowsPowerShell\v1.0\powershell.exe';
    expect(windowsPowerShell({'SystemRoot': r'D:\WINDOWS'}), 'D:\\WINDOWS$end');
    expect(windowsPowerShell({'SystemRoot': 'here'}), 'C:\\Windows$end');
    expect(windowsPowerShell(const {}), 'C:\\Windows$end');
  });

  test('the server’s own refusals keep their words', () {
    for (final code in [
      'blocked_file_type',
      'too_many_files',
      'file_too_big',
      'no_access',
      'ask_limit',
      'set_by_assigner',
      'address_locked',
    ]) {
      expect(SupabaseCloudApi.codeOf(code), code);
    }
    expect(SupabaseCloudApi.codeOf('something unexpected'), 'other');
  });
}
