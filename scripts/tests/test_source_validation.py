import datetime
import importlib.util
import pathlib
import unittest

path = pathlib.Path(__file__).resolve().parents[1] / 'summarize-source-validation.py'
spec = importlib.util.spec_from_file_location('source_validation', path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def sample(**values):
    row = dict(ruleID='synthetic', source='Synthetic', sourceSubjectID='subject-1', title='T', episode=1,
               stage='played', timestamp='2026-11-04T12:00:00Z', played=310, duration=1440,
               stalledSeconds=0, startup=3, seekPassed=True, success=True, ruleFingerprint='r1', implementation='i1')
    row.update(values)
    return row


class QualificationTests(unittest.TestCase):
    def test_short_and_inflight_trials_cannot_qualify(self):
        for row in [sample(played=31), sample(stage='in_progress', success=False)]:
            result = module.summarize([row])[0]
            self.assertEqual(result['qualification'], 'implemented_unverified')
            self.assertEqual(result['fiveMinutePasses'], 0)

    def test_rule_and_implementation_versions_are_separate(self):
        self.assertEqual(len(module.summarize([sample(), sample(ruleFingerprint='r2'), sample(implementation='i2')])), 3)

    def test_duplicate_and_inflight_copies_do_not_inflate_samples(self):
        result = module.summarize([sample(stage='in_progress'), sample(), sample()])[0]
        self.assertEqual(result['samples'], 1)
        self.assertEqual(result['fiveMinutePasses'], 1)

    def test_aliases_of_one_subject_do_not_inflate_coverage(self):
        rows = [sample(title=str(i), episode=j, timestamp=f'2026-11-{4+i:02}T12:00:00Z') for i in range(5) for j in [1, 2]]
        result = module.summarize(rows)[0]
        self.assertEqual(result['titlesWithTwoEpisodes'], 1)
        self.assertIn('five_titles_two_episodes', result['missing'])

    def test_complete_synthetic_observation_qualifies_but_missing_end_or_slow_start_does_not(self):
        rows = []
        for day in [0, 4, 8]:
            for title in range(5):
                for ep in [1, 2]:
                    timestamp = datetime.datetime(2026, 11, 4, 12, tzinfo=datetime.timezone.utc) + datetime.timedelta(days=day)
                    rows.append(sample(sourceSubjectID=str(title), title=str(title), episode=ep,
                                       timestamp=timestamp.isoformat(), played=1440, reachedEnd=True))
        self.assertEqual(module.summarize(rows)[0]['qualification'], 'verified')
        self.assertEqual(module.summarize([r | {'reachedEnd': False} for r in rows])[0]['qualification'], 'implemented_unverified')
        self.assertEqual(module.summarize([r | {'startup': 40} for r in rows])[0]['qualification'], 'implemented_unverified')
        self.assertEqual(module.summarize([r | {'seekPassed': None} for r in rows])[0]['qualification'], 'implemented_unverified')

    def test_preparation_failures_remain_in_success_denominator(self):
        result = module.summarize([sample(), sample(stage='failed', success=False, timestamp='2026-11-05T12:00:00Z')])[0]
        self.assertEqual(result['fiveMinutePassRate'], .5)


if __name__ == '__main__':
    unittest.main()
