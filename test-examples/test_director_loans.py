"""Exercise the disclosure through ixbrl-reporter's actual reference resolution."""

import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from xml.etree import ElementTree


class DirectorLoans(unittest.TestCase):
    def test_saved_pages_use_final_disclosure(self):
        # Save pages built before the loan was added. Reuse the same pages
        # when changing the terms, and remove the note without renumbering.
        configs = json.loads(subprocess.check_output(["jsonnet", "-J", ".", "-e", '''
            local base = import "test-examples/unaud-micro.jsonnet";
            local md = base.metadata + { directors +: { loans: {
                advances: { "2020-12-31": 300, "2019-12-31": 200 },
                repayments: { "2020-12-31": 500, "2019-12-31": 0 },
                outstanding: { "2020-12-31": 0, "2019-12-31": 200 },
                terms: "Interest at 3%.",
            } } };
            local first = base.with_metadata(md);
            local revised = first.with_metadata(md + { directors +: {
                loans +: { terms: "Interest at 5%." },
            } });
            [base.report.elements, first, revised, revised.with_metadata(base.metadata)]
        ''']))
        pages, *copies = configs
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "accounts.json"
            saved = Path(directory) / "pages.json"
            saved.write_text(json.dumps(pages))
            for config, terms in zip(copies, ["Interest at 3%.", "Interest at 5%.", None]):
                with self.subTest(terms=terms):
                    config["report"]["elements"] = "//import " + str(saved)
                    source.write_text(json.dumps(config))
                    report = ElementTree.fromstring(subprocess.check_output(
                        ["ixbrl-reporter", str(source), "report", "ixbrl"]
                    ))
                    heading = report.find(".//{*}h3[@class='noteheading']")
                    self.assertEqual(heading.text, "1. Advances to directors" if terms else "1. Company information")
                    for concept, amounts in [
                        ("AdvancesCreditsMadeInPeriodDirectors", ["300", "200"]),
                        ("AdvancesCreditsRepaidInPeriodDirectors", ["500", "0"]),
                        ("AdvancesCreditsDirectors", ["0", "200"]),
                        ("GeneralDescriptionAdvancesCreditsToDirectorsIncludingTermsInterestRates", [terms]),
                    ]:
                        facts = report.findall(f".//*[@name='uk-direp:{concept}']")
                        self.assertEqual(["".join(f.itertext()).strip() for f in facts], amounts if terms else [])


if __name__ == "__main__":
    unittest.main()
