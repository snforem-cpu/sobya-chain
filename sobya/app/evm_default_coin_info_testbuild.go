//go:build test

package app

import (
	evmkeeper "github.com/cosmos/evm/x/vm/keeper"
	evmtypes "github.com/cosmos/evm/x/vm/types"
)

// Cosmos EVM v0.6.0 maps SetDefaultEvmCoinInfo to the same test-global
// variable that SetGlobalConfigVariables initializes during InitGenesis.
// Skipping the fallback setter in test builds avoids double initialization;
// the test app still initializes and reads the persisted genesis coin info.
//
// This file deliberately does not use the _test.go suffix: app is also built
// as a dependency of cmd/sobyad during go test ./..., and build-tagged
// non-test source files must be available to that dependency compilation.
func withDefaultEvmCoinInfo(keeper *evmkeeper.Keeper, _ evmtypes.EvmCoinInfo) *evmkeeper.Keeper {
	return keeper
}
