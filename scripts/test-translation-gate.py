import importlib.util
import json
import tempfile
from pathlib import Path
from typing import Any

ROOT: Path = Path(__file__).resolve().parents[1]
SPEC: Any = importlib.util.spec_from_file_location('gate', ROOT / 'scripts/verify-translation-results.py')
MODULE: Any = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
EXPECTED: set[str] = MODULE.expected_cases(ROOT)


def check(directory: Path, summary: dict[str, Any], identifiers: set[str], result: str) -> None:
  directory.mkdir()
  (directory / 'exit-code.txt').write_text('0')
  (directory / 'test-results-summary.json').write_text(json.dumps(summary))
  nodes: list[dict[str, Any]] = [{'nodeType': 'Test Case', 'nodeIdentifier': name + '()', 'result': result} for name in sorted(identifiers)]
  (directory / 'test-results-tests.json').write_text(json.dumps({'testNodes': nodes}))


with tempfile.TemporaryDirectory(prefix='native-gate-') as temp:
  root: Path = Path(temp)
  summary: dict[str, Any] = {'result': 'Passed', 'failedTests': 0, 'skippedTests': 0, 'expectedFailures': 0, 'totalTestCount': len(EXPECTED), 'passedTests': len(EXPECTED)}
  check(root / 'green', summary, EXPECTED, 'Passed')
  assert MODULE.verify(ROOT, root / 'green')['total'] == len(EXPECTED)
  for name, changed, identifiers, status in (
    ('skipped', {**summary, 'skippedTests': 1}, EXPECTED, 'Passed'),
    ('missing', summary, EXPECTED - {min(EXPECTED)}, 'Passed'),
    ('failed', {**summary, 'failedTests': 1}, EXPECTED, 'Failed'),
  ):
    directory: Path = root / name
    check(directory, changed, identifiers, status)
    try:
      MODULE.verify(ROOT, directory)
    except RuntimeError:
      pass
    else:
      raise AssertionError(f'Gate accepted {name}')
  print(f'PASS: native coverage gate requires {len(EXPECTED)} cases and rejects skip/missing/failure fixtures')
