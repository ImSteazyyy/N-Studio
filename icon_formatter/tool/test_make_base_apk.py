"""Tests for the slot layout of the base APKs (no Gradle run): python -m unittest tool/test_make_base_apk.py"""
import os
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_base_apk as m  # noqa: E402


class SlotLayoutTest(unittest.TestCase):
    def test_day_base_counts(self):
        # 2000 slots + 12 calendar groups x 31 days, in 5 densities
        self.assertEqual(len(m.required_entries(False)), 5 * (2000 + 12 * 31))

    def test_night_base_adds_one_set_of_night_slots_only(self):
        extra = m.required_entries(True)[len(m.required_entries(False)):]
        self.assertEqual(len(extra), 5 * 2000)
        self.assertTrue(all(night and name.startswith('slot_') for night, _, name in extra))

    def test_parse_entry_reads_day_night_and_version_suffixes(self):
        self.assertEqual(m.parse_entry('res/drawable-xhdpi-v4/slot_0000.png'), (False, 'xhdpi', 'slot_0000.png'))
        self.assertEqual(m.parse_entry('res/drawable-night-xxxhdpi-v8/slot_0007.png'), (True, 'xxxhdpi', 'slot_0007.png'))
        self.assertEqual(m.parse_entry('res/drawable-night-mdpi/slot_0001.png'), (True, 'mdpi', 'slot_0001.png'))
        self.assertIsNone(m.parse_entry('res/xml/appfilter.xml'))
        self.assertIsNone(m.parse_entry('res/drawable-nodpi-v4/slot_0000.png'))

    def test_missing_entries_flags_absent_night_slots(self):
        day_names = ['res/drawable-%s-v4/%s' % (q, n) for q in m.DENSITIES for n in m.slot_names() + m.cal_names()]
        self.assertEqual(m.missing_entries(day_names, False), [])
        self.assertEqual(len(m.missing_entries(day_names, True)), 5 * 2000)
        night_names = ['res/drawable-night-%s-v8/%s' % (q, n) for q in m.DENSITIES for n in m.slot_names()]
        self.assertEqual(m.missing_entries(day_names + night_names, True), [])

    def test_build_template_writes_night_slots_only_for_the_night_base(self):
        with tempfile.TemporaryDirectory() as t:
            template = os.path.join(t, 'tpl')
            os.makedirs(os.path.join(template, 'app', 'src', 'main'))
            with open(os.path.join(template, 'app', 'src', 'main', 'AndroidManifest.xml'), 'w') as f:
                f.write('<manifest/>')
            day = os.path.join(t, 'day')
            m.build_template(template, day, night=False)
            self.assertFalse(os.path.exists(os.path.join(day, 'app', 'src', 'main', 'res', 'drawable-night-mdpi')))
            night = os.path.join(t, 'night')
            m.build_template(template, night, night=True)
            for q in m.DENSITIES:
                folder = os.path.join(night, 'app', 'src', 'main', 'res', 'drawable-night-' + q)
                self.assertEqual(len(os.listdir(folder)), 2000)
                self.assertEqual(len(os.listdir(os.path.join(night, 'app', 'src', 'main', 'res', 'drawable-' + q))), 2000 + 12 * 31)


if __name__ == '__main__':
    unittest.main()
