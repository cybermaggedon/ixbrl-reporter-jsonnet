{
    element(c):: {
	"kind": "page",
	"elements": [
	    {
		"kind": "facttable",
		"title": "Losses",
		"facts": [
		    {
			"id": "losses-of-trades-in-the-uk",
			"context": "report-period",
			"description": "Losses of trades in the UK",
			"field": "780",
			"computation": "ct-trading-losses",
			"kind": "computation",
			"period-config": "metadata.tax.period"
		    },
		    {
			"id": "losses-from-miscellaneous-transactions",
			"context": "report-period",
			"description": "Losses from miscellaneous transactions",
			"field": "820",
			"value": 0,
			"kind": "money",
			"period-config": "metadata.tax.period"
		    }
		]
	    }
	]
    }
}
