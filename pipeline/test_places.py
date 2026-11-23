import json
import pathlib
import unittest

import places

ALIASES = [("Lumen", "lumen"), ("Kis Lumen", "kislumen"), ("KisLumen", "kislumen"), ("Gólya", "golya"),
           ("Teleki tér", "teleki"), ("Turbina", "turbina"), ("ISBN+", "isbn")]


class PlacesTest(unittest.TestCase):
    def setUp(self):
        self.matcher = places.Matcher(ALIASES)

    def test_hungarian_endings_match(self):
        self.assertEqual(self.matcher.spots("Koncert a Gólyában és a Teleki téren"), ["golya", "teleki"])

    def test_lowercase_word_is_not_a_place(self):
        self.assertEqual(self.matcher.spots("Megjött a gólya"), [])

    def test_longer_name_wins(self):
        self.assertEqual(self.matcher.spots("Nyári est a Kis Lumen teraszán"), ["kislumen"])
        self.assertEqual(self.matcher.spots("KisLumen és Lumen"), ["kislumen", "lumen"])

    def test_name_inside_a_word_does_not_match(self):
        self.assertEqual(self.matcher.spots("Szuperturbinák"), [])

    def test_symbols_in_names(self):
        self.assertEqual(self.matcher.spots("Zines at ISBN+ this week"), ["isbn"])

    def test_story_tags_follow_the_headline(self):
        story = {"id": "a", "title": "Új program a Turbinában", "spots": ["golya"]}
        self.assertEqual(places.tag_story(story, self.matcher)["spots"], ["turbina"])
        self.assertNotIn("spots", places.tag_story({"id": "b", "title": "Semmi"}, self.matcher))

    def test_event_keeps_a_hand_set_spot(self):
        event = {"venue": "Turbina Kulturális Központ", "spot": "golya"}
        self.assertEqual(places.tag_event(event, self.matcher)["spot"], "golya")
        self.assertEqual(places.tag_event({"venue": "Turbina Kulturális Központ"}, self.matcher)["spot"], "turbina")

    def test_every_alias_points_at_a_real_spot(self):
        content = json.loads((places.ROOT / "Nyocker/content.json").read_text(encoding="utf-8"))
        ids = {s["id"] for s in content["spots"]}
        for alias, spot in places.load():
            self.assertIn(spot, ids, alias)
            self.assertTrue(alias[0].isupper() or not alias[0].isalpha(), alias)


if __name__ == "__main__":
    unittest.main()
