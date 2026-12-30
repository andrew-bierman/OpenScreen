"""Unit tests for the E2E lane plan and simulator choice. They run without Xcode."""
from importlib.machinery import SourceFileLoader
import importlib.util
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / '.github/workflows/e2e.yml').read_text()


def load_e2e():
    loader = SourceFileLoader('openscreen_e2e', str(ROOT / 'scripts/e2e'))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    assert spec is not None
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


e2e = load_e2e()


def runtime(version, *models, platform='iOS', available=True):
    return {
        'identifier': f'com.apple.CoreSimulator.SimRuntime.{platform}-{version.replace(".", "-")}',
        'platform': platform, 'version': version, 'isAvailable': available,
        'supportedDeviceTypes': [{'identifier': e2e.DEVICE_TYPE + model} for model in models],
    }


class LanePlanTests(unittest.TestCase):
    def count(self, file):
        return len(re.findall(r'^\s*func test\w+\(', (ROOT / 'Tests' / file).read_text(), re.M))

    def test_core_lane_keeps_the_phone_and_tv_suites(self):
        phone, tv = e2e.lane_plan(ROOT, 'core')
        self.assertEqual((phone.platform, phone.scheme, phone.models), ('iOS', 'OpenScreen', ('iPhone-16-Pro-Max',)))
        self.assertEqual(phone.suites, (
            'BrowserUITests/BrowserUITests', 'BrowserIntegrationTests/MediaFixturePlaybackTests',
            'BrowserIntegrationTests/PlaybackTests'))
        self.assertEqual(phone.expected, self.count('BrowserUITests/BrowserUITests.swift')
                         + self.count('PlaybackIntegrationTests/PlaybackTests.swift'))
        self.assertEqual((tv.platform, tv.scheme, tv.expected), ('tvOS', 'OpenScreenTV', 1))
        self.assertEqual(tv.suites, (
            'TVUITests/MultiviewUITests/testActualGridKeepsFourLiveStreamsPlayingAcrossExpandAndRestore',))

    def test_layouts_lane_expects_every_ipad_test(self):
        ipad = e2e.lane_plan(ROOT, 'layouts')[0]
        self.assertEqual(ipad.suites, (
            'BrowserUITests/RegularWidthUITests', 'BrowserIntegrationTests/AdaptivePanelTests'))
        self.assertEqual(ipad.expected, 3)
        self.assertTrue(all(model.startswith('iPad-') for model in ipad.models))

    def test_layouts_lane_checks_the_address_field_on_a_small_phone(self):
        phone = e2e.lane_plan(ROOT, 'layouts')[1]
        self.assertEqual(phone.models, ('iPhone-SE-3rd-generation', 'iPhone-13-mini', 'iPhone-16e'))
        self.assertEqual(phone.expected, len(phone.suites))
        source = (ROOT / 'Tests/BrowserUITests/BrowserUITests.swift').read_text()
        for suite in phone.suites:
            self.assertIn(f'func {suite.rsplit("/", 1)[1]}()', source)

    def test_no_lane_runs_both(self):
        self.assertEqual(e2e.lane_plan(ROOT), e2e.lane_plan(ROOT, 'core') + e2e.lane_plan(ROOT, 'layouts'))

    def test_every_run_has_its_own_name(self):
        names = [run.name for run in e2e.lane_plan(ROOT)]
        self.assertEqual(len(names), len(set(names)))


class DeviceChoiceTests(unittest.TestCase):
    def test_takes_the_first_supported_model(self):
        runtimes = [runtime('26.5', 'iPhone-16e', 'iPhone-13-mini')]
        self.assertEqual(
            e2e.choose_device(runtimes, 'iOS', ('iPhone-SE-3rd-generation', 'iPhone-13-mini', 'iPhone-16e')),
            (e2e.DEVICE_TYPE + 'iPhone-13-mini', runtimes[0]['identifier']))

    def test_uses_the_newest_available_runtime_that_supports_the_model(self):
        runtimes = [runtime('26.5', 'iPad-A16'), runtime('26.10', 'iPad-A16'),
                    runtime('27.0', 'iPad-A16', available=False), runtime('27.1', 'iPad-B1'),
                    runtime('28.0', 'iPad-A16', platform='tvOS')]
        self.assertEqual(e2e.choose_device(runtimes, 'iOS', ('iPad-A16',))[1], runtimes[1]['identifier'])

    def test_pinned_runtime_wins(self):
        runtimes = [runtime('26.5', 'iPad-A16'), runtime('27.0', 'iPad-A16')]
        pinned = runtimes[0]['identifier']
        self.assertEqual(e2e.choose_device(runtimes, 'iOS', ('iPad-A16',), pinned)[1], pinned)

    def test_no_supported_model_names_what_was_wanted(self):
        with self.assertRaisesRegex(RuntimeError, 'iOS.*iPhone-13-mini'):
            e2e.choose_device([runtime('26.5', 'iPhone-17')], 'iOS', ('iPhone-13-mini',))
        with self.assertRaisesRegex(RuntimeError, 'iPhone-17'):
            e2e.choose_device([runtime('26.5', 'iPhone-17')], 'iOS', ('iPhone-17',), 'missing-runtime')


class WorkflowTests(unittest.TestCase):
    def test_no_base_branch_is_excluded_and_every_lane_has_a_job(self):
        pull_request = re.search(r'^  pull_request:\n((?:    .*\n)*)', WORKFLOW, re.M)
        assert pull_request is not None
        self.assertNotRegex(pull_request[1], r'(?m)^    branches')
        self.assertRegex(WORKFLOW, r'(?m)^  e2e:$')
        for lane in e2e.LANES:
            self.assertIn(f'scripts/e2e --lane {lane}', WORKFLOW)

    def test_both_lanes_start_under_one_rule_and_wait_for_no_missing_job(self):
        # GitHub rejects the whole workflow when a job waits for one that does not exist.
        jobs = dict(re.findall(r'^  ([\w-]+):\n((?:    .*\n|\n)+)', WORKFLOW[WORKFLOW.index('\njobs:\n'):], re.M))
        self.assertEqual(set(jobs), {'changes', 'e2e', 'layouts'})
        self.assertIn('./.github/workflows/apple-changes.yml', jobs['changes'])
        lanes = {name: jobs[name] for name in ('e2e', 'layouts')}
        rules = {re.search(r'^    if: >-\n((?:      .*\n)+)', body, re.M)[1] for body in lanes.values()}
        self.assertEqual(len(rules), 1)
        rule = rules.pop()
        self.assertIn("needs.changes.outputs.apple != 'false'", rule)
        self.assertNotIn("github.event_name != 'pull_request'", rule)
        for body in lanes.values():
            needs = re.search(r'^    needs:\s*(\S+)', body, re.M)
            self.assertIsNotNone(needs)
            self.assertIn(needs[1], jobs)


if __name__ == '__main__':
    unittest.main()
