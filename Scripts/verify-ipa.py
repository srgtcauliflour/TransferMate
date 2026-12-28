"""Verify the actual packaged app, including its file import declarations."""
from pathlib import Path
import plistlib
import struct
import zipfile

root = Path(__file__).resolve().parents[1]
source = plistlib.loads((root / 'App/Info.plist').read_bytes())
folder = 'Payload/TransferMate.app/'
with zipfile.ZipFile(root / 'build/TransferMate.ipa') as ipa:
    assert ipa.testzip() is None, 'Damaged IPA'
    info = plistlib.loads(ipa.read(folder + 'Info.plist'))
    assert info == source, 'App metadata out of sync'
    assert info['MinimumOSVersion'] == '12.0'
    assert info.get('LSSupportsOpeningDocumentsInPlace') is False
    assert not info.get('UIFileSharingEnabled'), 'Test-only file exposure must stay disabled'
    assert any('public.data' in doc.get('LSItemContentTypes', [])
               and doc.get('LSHandlerRank') == 'Alternate'
               for doc in info['CFBundleDocumentTypes'])
    assert [k for k in info if k.endswith('UsageDescription')] == ['NSCameraUsageDescription']
    name = folder + info['CFBundleExecutable']
    assert ipa.getinfo(name).external_attr >> 16 & 0o111
    exe = ipa.read(name)
    assert struct.unpack_from('<II',exe) == (0xfeedfacf, 0x100000c)
    assert b'initForOpeningContentTypes:asCopy:' in exe
    assert b'documentPicker:didPickDocumentsAtURLs:' in exe
    assert b'application:openURL:options:' in exe
    assert b'tmFrame' in ipa.read(folder+'Glyph.js')
    print('PASS arm64 IPA, copy import and Files open-in declarations', info['CFBundleShortVersionString'])
