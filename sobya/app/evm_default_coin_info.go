//go:build !test

package app

import (
	evmkeeper "github.com/cosmos/evm/x/vm/keeper"
	evmtypes "github.com/cosmos/evm/x/vm/types"
)

// withDefaultEvmCoinInfo installs the production fallback used by historical
// EVM queries before the module's persisted coin configuration is available.
func withDefaultEvmCoinInfo(keeper *evmkeeper.Keeper, info evmtypes.EvmCoinInfo) *evmkeeper.Keeper {
	return keeper.WithDefaultEvmCoinInfo(info)
}
