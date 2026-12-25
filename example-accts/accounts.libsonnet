function(filleted)
local l = import "lib/frs105.libsonnet";

local accts = {
    metadata: import "metadata.jsonnet",

    library:: l + {
        components +: {
            "local-notes"(c):: (import "local-notes.libsonnet").element(c),
        },
        accounts +: import "mapping.jsonnet",
    },

    accounts:: self.library.unaudited_accounts(
        self, filleted,
        accounts_file="example2.gnucash",
        accounts_kind="piecash",
        notes="local-notes",
        computations=(import "comps.jsonnet")(self)
    ),

    resource(x):: {
        "logo": import "logo.jsonnet",
        "signature": import "signature.jsonnet",
    }[x],
};

accts.accounts
