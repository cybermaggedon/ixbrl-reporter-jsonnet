function(accts, metadata={})

// Percentages default to the historical 19%. "auto" selects the standard
// small profits or main rate and marginal relief together.
local fy1_rate = if std.objectHas(metadata, "tax")
    && std.objectHas(metadata.tax, "fy1")
    && std.objectHas(metadata.tax.fy1, "rate")
    then metadata.tax.fy1.rate else 19;
local fy2_rate = if std.objectHas(metadata, "tax")
    && std.objectHas(metadata.tax, "fy2")
    && std.objectHas(metadata.tax.fy2, "rate")
    then metadata.tax.fy2.rate else 19;

// Automatic rates and relief depend on the final box 315 computation.
// The preparer supplies one set of results per period end, including
// comparatives. Missing references prevent rendering an unprepared claim.
local automatic = fy1_rate == "auto";
assert automatic || fy2_rate != "auto" : "Set fy1.rate to auto as well as fy2.rate";
local ref = "//ref metadata.tax.marginal-relief.";
local preparedProfits(key, title) = [
    accts.factor("ct-profit-before-tax-" + key + "-raw", title + " (raw)")
        .with_factor(ref + key + ".shares").in_year().segment("business-type", "company"),
    accts.computation("ct-profit-before-tax-" + key, title)
        .in_year().segment("business-type", "company")
        + { kind: "constant", values: ref + key + ".profits" },
];
local charge(key, title, rate) =
    accts.factor("ct-tax-" + key,
        if automatic then ref + key + ".description" else title + " (" + std.toString(rate) + "%)")
        .with_factor(if automatic then ref + key + ".factors" else -rate / 100)
        .in_year().reverse_sign().segment("business-type", "company");

[

    // FIXME: CT vs FRS definition
    accts.line("main-income", "Main income").in_year(),

    accts.line("income", "Income from main trade")
	.in_year()
	.segment("detailed-analysis", "item1")
	.segment("countries-regions", "UK"),

    accts.group("ct-turnover", "Turnover / revenue").in_year(),

    // Keep pence in profit per accounts. Round taxable profit after adjustments.
    accts.sum("gross-profit-raw", "Gross profit").in_year(),

    accts.line("salaries", "Salaries")
	.in_year()
	.segment("expense-type", "administrative-expenses"),

    accts.line("pensions", "Pension contributions")
	.in_year()
	.segment("expense-type", "administrative-expenses"),

    accts.line("bank-charges", "Bank charges")
	.in_year()
	.segment("expense-type", "administrative-expenses"),

    accts.line("office", "Office costs")
	.in_year().
	segment("expense-type", "administrative-expenses"),

    accts.line("software-expenses", "Software")
	.in_year()
	.segment("expense-type", "administrative-expenses"),

    accts.line("sundries", "Sundries")
	.in_year()
	.segment("expense-type", "administrative-expenses"),

    accts.line("travel", "Travel")
	.in_year()
    	.segment("expense-type", "administrative-expenses"),

    accts.line("accountancy", "Accountancy services")
	.in_year()
	.segment("expense-type", "administrative-expenses"),

    accts.line("subscriptions-costs", "Subscriptions")
	.in_year()
	.segment("expense-type", "administrative-expenses"),

    accts.line("telecoms", "Telecoms")
	.in_year()
	.segment("expense-type", "administrative-expenses"),

    accts.group("total-costs", "Total costs").in_year(),

    accts.group("profit-before-tax", "Net profit before tax")
	.in_year(),

    accts.line("corporation-tax", "Corporation tax")
	.in_year(),

    accts.sum("tax-due", "Corporation tax")
	.in_year(),

    accts.sum("profit-after-tax", "Profit (Loss) after tax")
	.in_year(),

    accts.group("rnd-qualifying-expenditure", "SME R&D qualifying expenditure")
	.in_year()
	.segment("business-name", "metadata.business.company-name")
	.segment("business-type", "trade")
	.segment("loss-reform", "post-loss-reform")
	.segment("territory", "uk"),

    accts.factor(
	"rnd-enhanced-expenditure",
        "SME R&D enhanced expenditure (130%)"
    )
	.with_factor(1.3)
	.in_year()
	.segment("business-name", "metadata.business.company-name")
	.segment("business-type", "trade")
	.segment("loss-reform", "post-loss-reform")
	.segment("territory", "uk"),

    accts.sum(
	"rnd-creative-enhanced-expenditure",
	"SME R&D / Creative enhanced expenditure (130%)"
    ).
	in_year()
	.segment("business-name", "metadata.business.company-name")
	.segment("business-type", "trade")
	.segment("loss-reform", "post-loss-reform")
	.segment("territory", "uk"),

    accts.line("capital-investment", "Capital investment")
	.in_year()
	.reverse_sign()
    	.segment("business-type", "management-expenses"),

    accts.round(
	"ct-annual-investment-allowance",
        "Annual investment allowance"
    )
	.down()
	.in_year()
	.reverse_sign()
	.segment("business-type", "management-expenses"),

    accts.sum("profit-loss-per-accounts", "Profit (loss) per accounts")
	.in_year()
	.segment("business-name", "metadata.business.company-name")
	.segment("business-type", "trade")
	.segment("loss-reform", "post-loss-reform")
	.segment("territory", "uk"),

    accts.group("ct-trading-profits-raw", "Adjusted trading profit or loss")
	.in_year()
	.segment("business-type", "company"),

    accts.compare(
	"ct-trading-profits-if-pos",
	"Profits (if positive)"
    )
	.greater()
	.in_year(),

    accts.compare(
	"ct-trading-profits-if-neg",
	"Profits (if negative)"
    )
	.less()
	.in_year(),

    accts.round("ct-trading-profits", "Taxable trading profits")
	.down()
	.in_year()
	.segment("business-type", "company"),

    accts.sum("ct-trading-losses", "Trading losses")
	.in_year()
	.segment("business-type", "company"),

    accts.line(
        "ct-trading-losses-brought-forward",
        "Trading losses brought forward"
    )
	.in_year()
	.segment("business-type", "company"),

    accts.sum(
	"ct-net-trading-profits",
        "Net trading profits"
    )
	.in_year()
	.segment("business-type", "company"),

    accts.group(
	"profits-before-other-deductions-and-reliefs",
        "Profits before other deductions and reliefs"
    )
	.in_year()
    	.segment("business-type", "company"),

    accts.group(
	"profits-before-charges-and-group-relief",
        "Profits before donations and group relief"
    )
	.in_year()
    	.segment("business-type", "company"),

    accts.group(
	"total-profits-chargeable-to-corporation-tax-raw",
	"Profits chargeable to Corporation Tax (unrounded)"
    )
	.in_year()
        .segment("business-type", "company"),

    // Box 315 and the financial-year total tag the same concept. Remove
    // pence before apportionment to avoid inconsistent duplicate facts.
    accts.round(
	"total-profits-chargeable-to-corporation-tax",
	"Profits chargeable to Corporation Tax"
    )
	.down()
	.in_year()
        .segment("business-type", "company"),

] + (if automatic then preparedProfits("fy1", "FY1") + preparedProfits("fy2", "FY2") else [
    accts.apportion(
	"ct-profit-before-tax-fy1-raw",
	"FY1 (raw)"
    )
	.whole_period("metadata.tax.period")
	.proportion_period("metadata.tax.fy1")
	.in_year()
    	.segment("business-type", "company"),

    accts.round("ct-profit-before-tax-fy1", "FY1")
	.in_year()
	.nearest()
    	.segment("business-type", "company"),

    accts.apportion(
	"ct-profit-before-tax-fy2-raw",
	"FY2 (raw)"
    )
	.whole_period("metadata.tax.period")
	.proportion_period("metadata.tax.fy2")
	.in_year()
    	.segment("business-type", "company"),

    accts.round("ct-profit-before-tax-fy2", "FY2")
	.in_year()
	.nearest()
    	.segment("business-type", "company"),
]) + [

    accts.group("ct-profit-before-tax-total", "Profits chargeable to corporation tax by financial year")
	.in_year()
    	.segment("business-type", "company"),

    charge("fy1", "FY1", fy1_rate),
    charge("fy2", "FY2", fy2_rate),

    accts.group("ct-tax-total", "Corporation tax chargeable")
	.in_year()
    	.segment("business-type", "company"),

    // Box 435 retains its historical ring-fence taxonomy name. A positive
    // relief reduces the signed liability. Without automatic preparation
    // the empty line still defaults to zero and accepts manual overrides.
    (if automatic then
        accts.computation("marginal-rate-relief-for-ring-fence-trades-payable", "Marginal relief")
        + { kind: "constant", values: ref + "amounts" }
    else accts.line("marginal-rate-relief-for-ring-fence-trades-payable", "Marginal relief"))
        .in_year().segment("business-type", "company"),

    accts.sum(
	"corporation-tax-chargeable-payable",
	"Corporation tax chargeable payable"
    )
	.in_year()
    	.segment("business-type", "company"),

    accts.sum(
	"net-corporation-tax-payable",
	"Net corporation tax payable"
    )
	.in_year()
    	.segment("business-type", "company"),

    accts.sum(
	"ct-tax-owed",
	"Corporation tax owed"
    )
	.in_year()
    	.segment("business-type", "company"),

    accts.sum(
	"tax-chargeable",
	"Corporation tax chargeable"
    )
	.in_year()
    	.segment("business-type", "company"),

    accts.sum(
	"tax-payable",
	"Corporation tax payable"
    )
	.in_year()
    	.segment("business-type", "company"),

]

