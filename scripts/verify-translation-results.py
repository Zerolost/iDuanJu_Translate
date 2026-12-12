import json
import re
import sys
from pathlib import Path
from typing import Any, Iterator


def require(condition: bool, reason: str) -> None:
  if not condition:
    raise RuntimeError(reason)


def cases(node: Any) -> Iterator[dict[str, Any]]:
  if isinstance(node, dict):
    if node.get('nodeType') == 'Test Case':
      yield node
    for value in node.values():
      yield from cases(value)
  elif isinstance(node, list):
    for value in node:
      yield from cases(value)


def expected_cases(root: Path) -> set[str]:
  expected: set[str] = set()
  selection: str = (root / 'scripts/translation-regression.sh').read_text()
  for target, suite in re.findall(r'-only-testing:(\w+)/(\w+)', selection):
    source: Path = root / target / (suite + '.swift')
    require(source.is_file(), f'Missing selected test source: {source}')
    expected.update(f'{suite}/{name}' for name in re.findall(r'^\s*func (test\w+)\(', source.read_text(), re.M))
  require(len(expected) >= 119, 'Native regression selection lost required coverage.')
  return expected


def verify(root: Path, directory: Path) -> dict[str, Any]:
  require((directory / 'exit-code.txt').read_text().strip() == '0', 'Native test runner failed.')
  summary: dict[str, Any] = json.loads((directory / 'test-results-summary.json').read_text())
  tree: dict[str, Any] = json.loads((directory / 'test-results-tests.json').read_text())
  expected: set[str] = expected_cases(root)
  tested: list[dict[str, Any]] = list(cases(tree['testNodes']))
  actual: set[str] = {'/'.join(item['nodeIdentifier'].removesuffix('()').split('/')[-2:]) for item in tested}
  require(all(summary[key] == 0 for key in ('failedTests', 'skippedTests', 'expectedFailures')), f'Native test failure or skip: {summary.get("testFailures", [])}')
  require(actual == expected, f'Missing: {sorted(expected - actual)}. Unexpected: {sorted(actual - expected)}.')
  require(summary['totalTestCount'] == summary['passedTests'] == len(tested) == len(expected), 'Native test count mismatch.')
  require(all(item['result'] == 'Passed' for item in tested), 'A native test did not pass.')
  require(summary.get('result') == 'Passed', 'Native test summary did not pass.')
  report: dict[str, Any] = {'total': len(tested), 'passed': len(tested), 'failed': 0, 'skipped': 0, 'expected_failures': 0, 'test_identifiers': sorted(actual), 'devices': tree.get('devices', [])}
  (directory / 'native-check.json').write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
  return report


if __name__ == '__main__':
  require(len(sys.argv) == 2, 'Usage: verify-translation-results.py <translation-readable-directory>')
  print(json.dumps(verify(Path(__file__).resolve().parents[1], Path(sys.argv[1])), ensure_ascii=False, indent=2))
