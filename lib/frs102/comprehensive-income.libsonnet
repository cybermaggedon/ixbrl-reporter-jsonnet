{
    element(c):: {

	with_id(id):: self + { id: id },

        "kind": "page",
        "elements": [
            {
                "kind": "html",
                "root": {
                    "tag": "div",
                    "content": [
                        {
                            "tag": "div",
                            "attributes": {
                                "class": "header"
                            },
                            "content": [
                                {
                                    "tag": "div",
                                    "content": "expand:~[company-name]"
                                },
                                {
                                    "tag": "div",
                                    "content": "Statement of Comprehensive Income"
                                },
                                {
                                    "tag": "div",
                                    "content": "template:reporting-period"
                                },
                                {
                                    "tag": "hr"
                                }
                            ]
                        }
                    ]
                }
            },
            {
                "kind": "worksheet",
                "worksheet": "profit-and-loss"
            }
        ]
    }
}
