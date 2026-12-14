import re
import plistlib
from pathlib import Path
from xml.etree import ElementTree as ET
root = Path(__file__).resolve().parents[1]
assert plistlib.loads((root/'Config/Info.plist').read_bytes())['UIBackgroundModes'] == ['audio','bluetooth-central','screen-capture']
assert plistlib.loads((root/'Config/ScreenRecording.entitlements').read_bytes())['com.apple.developer.screen-recording']
kb_plist = plistlib.loads((root/'KeyboardExtension/Info.plist').read_bytes())
assert kb_plist['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.keyboard-service'
assert kb_plist['NSExtension']['NSExtensionAttributes']['RequestsOpenAccess'] is True
assert kb_plist['NSAppTransportSecurity']['NSAllowsLocalNetworking'] is True
project=(root/'AdvPilot.xcodeproj/project.pbxproj').read_text()
defs=re.findall(r'(?m)^  ([0-9A-F]{24}) =', project)
assert len(defs)==len(set(defs))>15
assert set(re.findall(r'\b[0-9A-F]{24}\b',project)) == set(defs)
# Sources/ is one synchronized folder: every Swift file under it is compiled without a per-file reference.
synced=re.search(r'([0-9A-F]{24}) = \{isa = PBXFileSystemSynchronizedRootGroup;[^}]*path = Sources;', project)
assert synced and f'fileSystemSynchronizedGroups = ({synced.group(1)})' in project
assert list((root/'Sources').rglob('*.swift'))
# Core must stay buildable on macOS for Scripts/test.sh: no UI or device frameworks.
for source in (root/'Sources/Core').glob('*.swift'):
    for line in source.read_text().splitlines():
        m=re.match(r'\s*(?:@preconcurrency\s+)?import\s+(\w+)', line)
        assert not m or m.group(1) in ('Foundation','CoreGraphics','CryptoKit'), f'{source.name}: import {m.group(1)}'
scheme=ET.parse(root/'AdvPilot.xcodeproj/xcshareddata/xcschemes/AdvPilot.xcscheme')
for ref in scheme.iter('BuildableReference'):
    assert ref.attrib['BlueprintIdentifier'] in defs
print('App permissions, synchronized sources, Core imports and scheme: PASS')
