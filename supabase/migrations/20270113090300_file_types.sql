-- More kinds of file that aren't documents, so aren't attached: the same
-- list as the app's (lib/services/risky_files.dart) and the Drive
-- function's (drive.ts). Files already there stay.
create or replace function private.risky_file_name(p_name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(lower(substring(
      regexp_replace(coalesce(p_name, ''),
        E'[\\s.\u00a0\u1680\u180e\u2000-\u200f\u2028-\u202f\u205f-\u2064\u3000\ufeff]+$', '')
      from '\.([^.]+)$'))
    = any (array[
      'exe','com','scr','pif','cpl','msi','msp','mst','msc','dll','sys','drv',
      'bat','cmd','ps1','ps1xml','ps2','psc1','psm1','psd1','vb','vbs','vbe',
      'js','jse','ws','wsf','wsc','wsh','hta','lnk','url','scf','inf','reg',
      'jar','application','appref-ms','appx','appxbundle','msix','msixbundle',
      'gadget','chm','iso','img','vhd','vhdx','apk','sh','settingcontent-ms',
      'library-ms','search-ms','xll','xlam','ppam',
      'docm','dotm','xlsm','xltm','xlsb','pptm','potm','ppsm','sldm',
      'html','htm','xhtml','shtml','mht','mhtml','svg','svgz',
      'xla','xlm','msh','msh1','msh2','mshxml','appinstaller','wsb',
      'diagcab','jnlp','py','pyw','pyc','pyz','mdb','mde','accdb','accde',
      'accdr','ade','adp',
      'rdp','iqy','oqy','dqy','rqy','slk','theme','themepack','cab','sct',
      'website','searchconnector-ms','contact','hlp','wll','vsto','xbap',
      'diagpkg','pyzw'
    ]), false);
$$;
revoke all on function private.risky_file_name(text) from public, anon, authenticated;
