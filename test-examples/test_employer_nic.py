"""Render payroll with employee deductions and a separate employer contribution."""

import subprocess
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree


REPORT = '''
    local lib = (import "lib/uk-corptax.libsonnet") + { accounts +: std.extVar("mapping") };
    local sample = import "test-examples/metadata-ct.jsonnet";
    local c = {metadata: sample + {accounting +: {periods: sample.accounting.periods[:1]}}};
    lib.from_element_def({
        element: "corptax", title: "Payroll", accounts_kind: "csv", accounts_file: "book.csv",
        elements: [{element: "composite", id: "report", elements: [
            {element: "detailed-profit-and-loss"}, {element: "tax-calculation"},
        ]}],
    }, c).with_metadata(c.metadata)
'''


def config(mapping="{}"):
    return subprocess.check_output([
        "jsonnet", "-J", ".", "--ext-code", "mapping=" + mapping, "-e", REPORT,
    ], stderr=subprocess.PIPE)


class EmployerNIC(unittest.TestCase):
    def test_employee_nic_stays_in_gross_pay(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "report.json").write_bytes(config())
            (folder / "book.csv").write_text(
                "Date,Transaction ID,Description,Full Account Name,Amount Num.\n"
                "01/06/20,1,Sales,Income:Sales,-3151\n,,,Bank,3151\n"
                "02/06/20,2,Payroll,Expenses:Emoluments:Employees:Net Salaries,900\n"
                ",,,Expenses:Emoluments:Employees:NICs,100\n"
                ",,,Expenses:Emoluments:Employer's NICs,150.50\n,,,Bank,-1150.50\n"
            )
            xml = subprocess.check_output(["ixbrl-reporter", "report.json", "report", "ixbrl"], cwd=tmp)
        report = ElementTree.fromstring(xml)
        for concept, expected in [
            ("uk-core:WagesSalaries", "1000"),
            ("uk-core:SocialSecurityCosts", "150.50"),
            ("uk-core:ProfitLossBeforeTax", "2000.50"),
            ("ct-comp:CorporationTaxChargeable", "380"),
        ]:
            with self.subTest(concept=concept):
                facts = report.findall(f".//*[@name='{concept}']")
                amounts = [Decimal(f.get("sign", "") + f.text.replace(",", "")) for f in facts]
                self.assertEqual(amounts, [Decimal(expected)])
                if concept in ("uk-core:WagesSalaries", "uk-core:SocialSecurityCosts"):
                    ref = facts[0].get("contextRef")
                    context = report.find(f".//{{*}}context[@id='{ref}']")
                    member = context.find(".//{*}explicitMember[@dimension='dpl:ExpenseTypeDimension']")
                    self.assertEqual(member.text, "dpl:AdministrativeExpenses")

    def assert_mapping_error(self, mapping, message):
        with self.assertRaises(subprocess.CalledProcessError) as error:
            config(mapping)
        self.assertIn(message, error.exception.stderr)

    def test_replaced_cost_list_cannot_omit_or_duplicate_employer_nic(self):
        for costs in ['["salaries"]', '["salaries", "social-security-costs", "social-security-costs"]']:
            with self.subTest(costs=costs):
                self.assert_mapping_error(
                    '{compound_inputs +: {"total-costs": ' + costs + '}}',
                    b"Include social-security-costs exactly once",
                )

    def test_combined_payroll_accounts_would_count_employer_nic_twice(self):
        for mapping in [
            '''{line_inputs +: {salaries +: ["Expenses:Emoluments:Employer's NICs"]}}''',
            '{line_inputs +: {salaries: ["Expenses:Emoluments"]}}',
            '{line_inputs +: {"social-security-costs": ["Expenses:Emoluments:Employees:NICs"]}}',
        ]:
            with self.subTest(mapping=mapping):
                self.assert_mapping_error(mapping, b"Use separate accounts")


if __name__ == "__main__":
    unittest.main()
