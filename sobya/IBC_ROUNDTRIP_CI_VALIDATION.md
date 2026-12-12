# SOBYA IBC round-trip CI validation

This branch mirrors the IBC integration test work in PR #129 so the repository's
existing feature-validation workflow can run the complete Go test and build
against the exact source without changing the default branch.

The targeted test is:
`go test -mod=readonly ./app -run '^TestSOBYAExternalERC20IBCRoundTrip$' -count=1 -v`

The ERC-20 contracts deployed by this test are upstream test fixtures. The test
validates Cosmos EVM ERC-20/ICS-20 middleware behavior and is not a bytecode-level
audit of the deployed WSOBY or vault-controlled SUSD contracts.
