#!/usr/bin/env python3
"""Offline Unicode metric and frozen corpus denominator contracts."""
import importlib.util,json,unittest
from pathlib import Path
spec=importlib.util.spec_from_file_location('ocr_review',Path(__file__).with_name('review-multilingual-ocr.py'));module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)

class UnicodeMetricContracts(unittest.TestCase):
    def test_known_edit_distances(self):
        for a,b,value in [('','',0),('','abc',3),('kitten','sitting',3),('abc','ac',1),('abc','axc',1),('abc','abcd',1)]:
            with self.subTest(a=a,b=b):self.assertEqual(module.distance(a,b),value)
    def test_canonical_equivalence_preserves_raw_byte_difference(self):
        value=module.metrics('café','cafe\u0301')
        self.assertTrue(value['visible']['exact']);self.assertFalse(value['exactUTF8'])
    def test_diacritics_case_and_punctuation_remain_evidence(self):
        for a,b in [('café','cafe'),('May','may'),('42.','42')]:
            with self.subTest(a=a,b=b):self.assertEqual(module.metrics(a,b)['visible']['edits'],1)
    def test_word_boundary_loss_is_reported_separately(self):
        value=module.metrics('A B','AB')
        self.assertEqual(value['visible']['CER'],0);self.assertEqual(value['spaceCollapsed']['edits'],1)
    def test_zero_width_characters_are_not_discarded_as_spaces(self):
        self.assertEqual(module.metrics('AB','A\u200bB')['visible']['edits'],1)
    def test_missing_script_is_not_a_successful_empty_answer(self):
        value=module.metrics('設計確認','');self.assertEqual(value['visible']['CER'],1);self.assertFalse(value['visible']['exact'])
    def test_insertions_can_produce_error_rates_above_one(self):
        self.assertEqual(module.metrics('a','aaa')['visible']['CER'],2)
    def test_corpus_has_all_fixed_styles_and_declared_alias_duplicates(self):
        p=Path(__file__).resolve().parents[1]/'benchmarks/fixtures/multilingual-ocr-v1.json';o=json.loads(p.read_text());self.assertEqual(len(o['items']),35);self.assertEqual(len(o['styles']),3)
        cases={v['id']+'-'+s['id'] for v in o['items'] for s in o['styles']};self.assertEqual(len(cases),105)
        items={v['id']:v for v in o['items']};self.assertEqual(items['ar-SA']['lines'],items['ars-SA']['lines']);self.assertEqual(items['no-NO']['lines'],items['nb-NO']['lines'])
        for code in ['el-GR','hi-IN','he-IL','mixed-en-ar','mixed-en-ja']:self.assertIn(code,items)
if __name__=='__main__':unittest.main(verbosity=2)
