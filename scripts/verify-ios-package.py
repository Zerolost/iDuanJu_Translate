import hashlib
import json
import os
import plistlib
import re
import stat
import struct
import sys
import zipfile
from pathlib import Path
from typing import Any


def require(condition: bool, reason: str) -> None:
  if not condition:
    raise RuntimeError(reason)


def verify_ipa(path: Path) -> None:
  root: Path = Path(__file__).resolve().parents[1]
  project: str = (root / 'project.yml').read_text()
  version: str = re.search(r'MARKETING_VERSION: \"([^\"]+)\"', project).group(1)
  build: str = re.search(r'CURRENT_PROJECT_VERSION: \"([^\"]+)\"', project).group(1)
  app: str = 'Payload/STV.app/'
  with zipfile.ZipFile(path) as archive:
    require(archive.testzip() is None, 'IPA ZIP CRC verification failed.')
    names: set[str] = set(archive.namelist())
    require({name for name in names if re.fullmatch(r'Payload/[^/]+\.app/Info\.plist', name)} == {app + 'Info.plist'}, 'Expected only the STV application.')
    info: dict[str, Any] = plistlib.loads(archive.read(app + 'Info.plist'))
    require((info.get('CFBundleIdentifier'), info.get('CFBundleShortVersionString'), info.get('CFBundleVersion')) == ('com.local.STV', version, build), 'Incorrect application or version.')
    require(info.get('NSAppTransportSecurity', {}).get('NSAllowsArbitraryLoads') is True, 'Missing configured ATS behavior.')
    require('audio' in info.get('UIBackgroundModes', []), 'Background audio mode is missing.')
    require(app + 'Assets.car' in names and app + 'Frameworks/Python.framework/Python' in names and any(name.startswith(app + 'tvbox/') and not name.endswith('/') for name in names), 'Original compiled assets, runtime, or script libraries are missing.')
    executable: str = app + info['CFBundleExecutable']
    require(archive.getinfo(executable).external_attr >> 16 & stat.S_IXUSR != 0, 'Bundle executable has no executable mode bit.')
    binary: bytes = archive.read(executable)
    magic, cpu, _, kind, load_count, load_size = struct.unpack_from('<IIIIII', binary)
    require((magic, cpu, kind) == (0xfeedfacf, 0x0100000c, 2), 'Bundle executable is not an arm64 Mach-O.')
    position: int = 32
    end: int = position + load_size
    require(end <= len(binary), 'Mach-O load commands are truncated.')
    device: bool = False
    signed: bool = False
    dependencies: list[str] = []
    for _ in range(load_count):
      command, size = struct.unpack_from('<II', binary, position)
      require(size >= 8 and position + size <= end, 'Malformed Mach-O load command.')
      if command == 0x32:
        require(size >= 24, 'Malformed LC_BUILD_VERSION.')
        device = struct.unpack_from('<I', binary, position + 8)[0] == 2
      elif command == 0x1d:
        signed = True
      elif command in (0xc, 0x80000018, 0x8000001f, 0x80000023):
        require(size >= 24, 'Malformed dylib load command.')
        offset: int = struct.unpack_from('<I', binary, position + 8)[0]
        require(offset < size, 'Malformed dylib name offset.')
        dependencies.append(binary[position + offset:position + size].split(b'\0', 1)[0].decode())
      position += size
    require(device and position == end, 'Mach-O platform is not iOS device or load table is malformed.')
    require(not signed and app + 'embedded.mobileprovision' not in names, 'Output is not the intended unsigned IPA.')
    missing: list[str] = [name for name in dependencies if name.startswith('@rpath/') and not name.startswith('@rpath/libswift') and app + 'Frameworks/' + name.removeprefix('@rpath/') not in names]
    require(not missing, 'Missing embedded libraries: ' + ', '.join(missing))
    markers: tuple[str, ...] = ('NovelTranslationStore', 'MangaTranslationController', 'translation.settings.mangaMode', 'translation.settings.visionPrompt', 'translation.settings.speechVoice')
    require(all(marker.encode() in binary for marker in markers), 'Expected translation symbols or settings strings are missing.')
  digest: Any = hashlib.sha256()
  with path.open('rb') as stream:
    for block in iter(lambda: stream.read(1024 * 1024), b''):
      digest.update(block)
  result: dict[str, Any] = {'file': path.name, 'bytes': path.stat().st_size, 'sha256': digest.hexdigest(), 'version': version, 'build': build, 'bundle_id': 'com.local.STV', 'platform': 'iOS device', 'architecture': 'arm64', 'unsigned': True, 'device_installation_tested': False, 'zip_integrity': 'passed'}
  result['source_commit'] = os.environ.get('GITHUB_SHA')
  path.with_name('SHA256SUMS.txt').write_text(f'{digest.hexdigest()}  {path.name}\n')
  with path.with_suffix('.verification.json').open('w') as report:
    json.dump(result, report, ensure_ascii=False, indent=2)
    report.write('\n')
  print(json.dumps(result, indent=2))


if __name__ == '__main__':
  require(len(sys.argv) == 2, 'Usage: verify-ios-package.py <ipa>')
  verify_ipa(Path(sys.argv[1]))
