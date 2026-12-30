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
    scenes = info['UIApplicationSceneManifest']['UISceneConfigurations']
    assert scenes['UIWindowSceneSessionRoleApplication'][0]['UISceneDelegateClassName']=='TransferScene'
    assert b'scene:openURLContexts:' in exe and b'scene:willConnectToSession:options:' in exe
    script = ipa.read(folder+'Glyph.js')
    for entry in (b'tmGrid', b'tmPalette', b'tmSymbols', b'tmRead'):
        assert entry in script and entry in exe, 'Missing optical bridge function'
    assert b'_tm_sample' in exe and b'_tm_render' in exe
    print('PASS arm64 IPA, scene and legacy Files declarations', info['CFBundleShortVersionString'])
