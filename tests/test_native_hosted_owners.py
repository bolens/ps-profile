"""Keep compute cutover separate from native requirements and write authority."""
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
POLICY = json.loads((ROOT / 'tests/fixtures/native-hosted-owners.json').read_text())
WORKFLOWS = ROOT / '.github/workflows'


def jobs(name):
    source = (WORKFLOWS / name).read_text().split('\njobs:\n', 1)[1]
    starts = list(re.finditer(r'^  ([A-Za-z0-9_-]+):\s*$', source, re.M))
    result = {}
    for index, start in enumerate(starts):
        end = starts[index + 1].start() if index + 1 < len(starts) else len(source)
        section = source[start.start():end]
        condition = re.search(r'^    if: (.+)$', section, re.M)
        result[start.group(1)] = condition.group(1) if condition else None
    return result


class HostedOwnerTests(unittest.TestCase):
    def test_every_workflow_has_an_explicit_owner(self):
        expected = set(POLICY['workflows']) | set(POLICY['trusted_workflows'])
        self.assertEqual({p.name for p in WORKFLOWS.glob('*.yml')}, expected)

    def test_complete_compute_chains_keep_their_original_conditions(self):
        for name, owners in POLICY['workflows'].items():
            actual = jobs(name)
            self.assertEqual(set(actual), set(owners), name)
            for job, policy in owners.items():
                with self.subTest(workflow=name, job=job):
                    original = policy['original_if']
                    expected = original
                    if policy['gated']:
                        expected = f"({original}) && ({POLICY['gate']})" if original else POLICY['gate']
                    self.assertEqual(actual[job], expected)

    def test_trusted_authority_and_existing_manual_recovery_are_preserved(self):
        for name in POLICY['trusted_workflows']:
            self.assertNotIn('WOODPECKER_COMPUTE_PRIMARY', (WORKFLOWS / name).read_text(), name)
        for name in ('devenv', 'dependency-validation', 'performance', 'smoke-check',
                     'metrics-collection', 'editor-images', 'test-pester',
                     'dependency-vulnerability-scan', 'spec-kit'):
            self.assertRegex((WORKFLOWS / (name + '.yml')).read_text(), r'(?m)^  workflow_dispatch:', name)
        self.assertEqual(POLICY['gate'], "github.event_name == 'workflow_dispatch' || vars.WOODPECKER_COMPUTE_PRIMARY != 'true'")


if __name__ == '__main__':
    unittest.main()
