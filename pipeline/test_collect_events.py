import datetime as dt
import json
import pathlib
import tempfile
import unittest

import collect_events as ce

NOW = dt.datetime(2026, 11, 2, 12, tzinfo=dt.timezone.utc)
HEAD = "date,time,title,venue,spot,link,note\n"
CAL = (
    "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nSUMMARY:Teszt\r\nDTSTART;VALUE=DATE:20261201\r\nEND:VEVENT\r\n"
    "BEGIN:VEVENT\r\nSUMMARY:Hosszú\r\n  cím\\, koncert\r\nDTSTART:20261105T180000Z\r\n"
    "URL:https://auroraonline.hu/e/1\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
)


class Events(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, rows, feeds=None):
        (self.dir / "events.csv").write_text(HEAD + rows, encoding="utf-8")
        if feeds:
            (self.dir / "event_feeds.json").write_text(json.dumps(feeds), encoding="utf-8")

    def run_it(self, get=None, now=NOW):
        return ce.run(now, get, self.dir, self.dir)

    def items(self):
        return json.loads((self.dir / "events.json").read_text(encoding="utf-8"))["items"]

    def test_list_row_publishes_in_budapest_time(self):
        self.write("2026-11-04,19:00,Jü,Gólya,golya,https://facebook.com/events/1,Free\n")
        self.run_it()
        event = self.items()[0]
        self.assertEqual(event["start"], "2026-11-04T19:00+01:00")
        self.assertEqual((event["spot"], event["note"]), ("golya", "Free"))

    def test_summer_date_uses_summer_time(self):
        self.write("2027-07-04,19:00,Kert,Gólya,,,\n")
        self.run_it()
        self.assertEqual(self.items()[0]["start"], "2027-07-04T19:00+02:00")

    def test_past_events_drop_but_today_stays(self):
        self.write("2026-11-01,19:00,Tegnap,Gólya,,,\n2026-11-02,09:00,Ma,Gólya,,,\n")
        self.run_it()
        self.assertEqual([e["title"] for e in self.items()], ["Ma"])

    def test_bad_rows_are_reported_not_published(self):
        self.write("4 Nov,19:00,Rossz dátum,Gólya,,,\n2026-11-04,19:00,,Gólya,,,\n"
                   "2026-11-04,19:00,Rossz link,Gólya,,http://x.hu,\n2026-11-05,,Jó,Gólya,,,\n")
        report = self.run_it()
        self.assertEqual(len(report["problems"]), 3)
        self.assertEqual([e["title"] for e in self.items()], ["Jó"])

    def test_calendar_feed_skips_test_entries_and_converts_time(self):
        self.write("", [{"venue": "Auróra", "spot": "aurora", "url": "https://x/ical"}])
        self.run_it(lambda url: CAL)
        event = self.items()[0]
        self.assertEqual(len(self.items()), 1)
        self.assertEqual(event["title"], "Hosszú cím, koncert")
        self.assertEqual(event["start"], "2026-11-05T19:00+01:00")

    def test_failed_calendar_keeps_its_published_events(self):
        self.write("", [{"venue": "Auróra", "url": "https://x/ical"}])
        self.run_it(lambda url: CAL)

        def down(url):
            raise OSError("down")
        report = self.run_it(down)
        self.assertEqual(len(self.items()), 1)
        self.assertIn("failed", report["sources"]["Auróra"])

    def test_same_event_in_list_and_calendar_appears_once(self):
        self.write("2026-11-05,20:00,Hosszú cím koncert,Auróra,aurora,https://fb.com/1,Hand note\n",
                   [{"venue": "Auróra", "url": "https://x/ical"}])
        self.run_it(lambda url: CAL)
        self.assertEqual(len(self.items()), 1)
        self.assertEqual(self.items()[0]["note"], "Hand note")

    def test_unreachable_sheet_keeps_list_events(self):
        self.write("2026-11-05,20:00,Koncert,Gólya,,,\n")
        self.run_it()

        def down(url):
            raise OSError("down")
        report = ce.run(NOW, down, self.dir, self.dir, sheet="https://sheet")
        self.assertEqual(len(self.items()), 1)
        self.assertIn("failed", report["sources"]["list"])

    def test_google_weekly_event_repeats_skips_exceptions_and_keeps_edits(self):
        cal = (
            "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:jam@google.com\r\n"
            "DTSTART;TZID=Europe/Budapest:20261029T200000\r\nRRULE:FREQ=WEEKLY;BYDAY=TH;COUNT=6\r\n"
            "EXDATE;TZID=Europe/Budapest:20261112T200000\r\nSUMMARY:Kecske jam\r\n"
            "DESCRIPTION:Tagoknak.<br>FB: <a href=\"https://www.facebook.com/events/9\">esemény</a>\r\n"
            "END:VEVENT\r\n"
            "BEGIN:VEVENT\r\nUID:jam@google.com\r\nRECURRENCE-ID;TZID=Europe/Budapest:20261119T200000\r\n"
            "DTSTART;TZID=Europe/Budapest:20261119T210000\r\nSUMMARY:Kecske jam (late)\r\nEND:VEVENT\r\n"
            "BEGIN:VEVENT\r\nUID:jam@google.com\r\nRECURRENCE-ID;TZID=Europe/Budapest:20261126T200000\r\n"
            "DTSTART;TZID=Europe/Budapest:20261126T200000\r\nSTATUS:CANCELLED\r\nSUMMARY:Kecske jam\r\nEND:VEVENT\r\n"
            "END:VCALENDAR\r\n"
        )
        self.write("", [{"venue": "Kerge", "spot": "kerge", "url": "https://x/basic.ics"}])
        self.run_it(lambda url: cal)
        got = [(e["start"], e["title"]) for e in self.items()]
        self.assertEqual(got, [
            ("2026-11-05T20:00+01:00", "Kecske jam"),
            ("2026-11-19T21:00+01:00", "Kecske jam (late)"),
            ("2026-12-03T20:00+01:00", "Kecske jam"),
        ])
        first = self.items()[0]
        self.assertEqual(first["note"], "Tagoknak. FB: esemény")
        self.assertEqual(first["link"], "https://www.facebook.com/events/9")
        self.assertEqual(first["spot"], "kerge")

    def test_monthly_by_weekday_and_horizon(self):
        cal = ("BEGIN:VEVENT\r\nUID:m\r\nDTSTART:20260102T190000Z\r\nRRULE:FREQ=MONTHLY;BYDAY=1FR\r\n"
               "SUMMARY:Első péntek\r\nEND:VEVENT\r\n")
        starts = [e["start"][:10] for e in ce.parse_calendar(cal, "Kerge", now=NOW)]
        self.assertIn("2026-11-06", starts)
        self.assertIn("2026-12-04", starts)
        self.assertLessEqual(max(starts), "2027-03-02")

    def test_booking_sheet_reads_only_public_nights(self):
        head = '"","November ","Program ","Main info Event link","contact","gázsi","Jegyszedés","Kapunyitás","Showtime"\n'
        nov = head + (
            '"3","kedd","Karaokedd","","","","","",""\n'
            '"6","péntek","Savaló x keklo","https://fb.me/e/1","06301234567","70-30","22:00","",""\n'
            '"10","kedd","Karaokedd/ Vikinek a szuletesnapja","","","","","",""\n'
            '"14","szombat","Depart https://fb.me/e/2","kaius leppah https://fb.me/e/3","","","","",""\n'
            '"27","péntek","Massalhangzok buli","","","","20:00","20:00","21:00"\n'
            '"30","hétfő","","","","","","",""\n'
            '"","","Okt 24 mostnost (cz)","","","","","",""\n'
        )
        other = '" ","Program"\n"május 1.",""\n'  # Google's answer for a tab that doesn't exist
        self.write("", [{"venue": "Kék Ló", "type": "sheet", "url": "https://docs.google.com/spreadsheets/d/abc/edit"}])
        seen = []
        self.run_it(lambda url: seen.append(url) or (nov if "November%202026" in url else other))
        self.assertIn("/d/abc/gviz/tq?tqx=out:csv&sheet=November%202026", seen[0])
        self.assertTrue(any("Janu%C3%A1r%202027" in u for u in seen))
        got = [(e["start"], e["title"], e.get("link", "")) for e in self.items()]
        self.assertEqual(got, [
            ("2026-11-03T00:00+01:00", "Karaokedd", ""),
            ("2026-11-06T22:00+01:00", "Savaló x keklo", "https://fb.me/e/1"),
            ("2026-11-14T00:00+01:00", "Depart", "https://fb.me/e/2"),
            ("2026-11-14T00:00+01:00", "kaius leppah", "https://fb.me/e/3"),
            ("2026-11-27T21:00+01:00", "Massalhangzok buli", ""),
        ])
        published = json.dumps(self.items())
        self.assertNotIn("0630", published)
        self.assertNotIn("70-30", published)
        self.assertEqual(self.items()[0]["source"], "sheet:Kék Ló")

    def test_private_calendar_address_comes_from_a_secret(self):
        self.write("", [{"venue": "Kerge", "spot": "kerge", "url_env": "TEST_KERGE_ICS"}])
        report = self.run_it(lambda url: CAL)
        self.assertIn("skipped", report["sources"]["Kerge"])
        import os
        os.environ["TEST_KERGE_ICS"] = "https://calendar.google.com/x/private-abc/basic.ics"
        try:
            seen = []
            self.run_it(lambda url: seen.append(url) or CAL)
            self.assertEqual(seen, ["https://calendar.google.com/x/private-abc/basic.ics"])
        finally:
            del os.environ["TEST_KERGE_ICS"]


if __name__ == "__main__":
    unittest.main()
