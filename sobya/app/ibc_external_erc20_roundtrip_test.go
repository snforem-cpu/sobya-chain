package app

import (
	"encoding/json"
	"fmt"
	"math/big"
	"math/rand"
	"time"
	"testing"

	abci "github.com/cometbft/cometbft/abci/types"
	cmtproto "github.com/cometbft/cometbft/proto/tendermint/types"
	dbm "github.com/cosmos/cosmos-db"
	"github.com/cosmos/cosmos-sdk/client"
	"github.com/ethereum/go-ethereum/accounts/abi"
	"github.com/ethereum/go-ethereum/common"
	"github.com/ethereum/go-ethereum/crypto"
	"github.com/stretchr/testify/require"

	"cosmossdk.io/log"
	sdkmath "cosmossdk.io/math"
	"github.com/cosmos/cosmos-sdk/client/flags"
	sdk "github.com/cosmos/cosmos-sdk/types"
	simutils "github.com/cosmos/cosmos-sdk/testutil/sims"
	authtypes "github.com/cosmos/cosmos-sdk/x/auth/types"
	"github.com/cosmos/evm/contracts"
	"github.com/cosmos/evm/precompiles/ics20"
	erc20types "github.com/cosmos/evm/x/erc20/types"
	"github.com/cosmos/evm/x/vm/statedb"
	evmibctesting "github.com/cosmos/evm/testutil/ibc"
	transfertypes "github.com/cosmos/ibc-go/v10/modules/apps/transfer/types"
	clienttypes "github.com/cosmos/ibc-go/v10/modules/core/02-client/types"
	ibctesting "github.com/cosmos/ibc-go/v10/testing"
	feemarkettypes "github.com/cosmos/evm/x/feemarket/types"
)

// GetTxConfig adapts SOBYA's TxConfig accessor to ibc-go's TestingApp interface.
func (app *App) GetTxConfig() client.TxConfig {
	return app.TxConfig()
}

func setupSOBYAIBCApp() (ibctesting.TestingApp, map[string]json.RawMessage) {
	opts := simutils.AppOptionsMap{
		flags.FlagHome:      "",
		"evm.evm-chain-id": DefaultEVMChainID,
	}
	testApp := New(log.NewNopLogger(), dbm.NewMemDB(), nil, true, opts)
	genesis := testApp.DefaultGenesis()

	feeMarketGenesis := feemarkettypes.DefaultGenesisState()
	feeMarketGenesis.Params.NoBaseFee = true
	genesis[feemarkettypes.ModuleName] = testApp.AppCodec().MustMarshalJSON(feeMarketGenesis)

	return testApp, genesis
}

type sobyaIBCFixture struct {
	contract common.Address
	abi      abi.ABI
	amount   *big.Int
	denom    string
}

// deploySOBYAIBCFixture deploys an upstream-compatible ERC-20 fixture and
// registers it as an externally owned ERC-20 pair. It deliberately does not
// impersonate or alter either production contract.
func deploySOBYAIBCFixture(t *testing.T, chain *evmibctesting.TestChain, name, symbol string, owner sdk.AccAddress) sobyaIBCFixture {
	t.Helper()
	testApp := chain.App.(*App)
	ctx := chain.GetContext()
	tokenABI := contracts.ERC20MinterBurnerDecimalsContract.ABI

	constructor, err := tokenABI.Pack("", name, symbol, uint8(18))
	require.NoError(t, err)
	bytecode := append(append([]byte{}, contracts.ERC20MinterBurnerDecimalsContract.Bin...), constructor...)

	nonce, err := testApp.AuthKeeper.GetSequence(ctx, erc20types.ModuleAddress.Bytes())
	require.NoError(t, err)
	contractAddress := crypto.CreateAddress(erc20types.ModuleAddress, nonce)
	stateDB := statedb.New(ctx, testApp.EVMKeeper, statedb.NewEmptyTxConfig())
	_, err = testApp.EVMKeeper.CallEVMWithData(ctx, stateDB, erc20types.ModuleAddress, nil, bytecode, true, false, nil)
	require.NoError(t, err)
	chain.NextBlock()

	// Use one cached context for registration and minting, then commit both
	// writes together before the IBC transfer starts.
	ctx = chain.GetContext()
	govAddress := authtypes.NewModuleAddress("gov").String()
	_, err = testApp.Erc20Keeper.RegisterERC20(ctx, &erc20types.MsgRegisterERC20{
		Signer:         govAddress,
		Erc20Addresses: []string{contractAddress.Hex()},
	})
	require.NoError(t, err)

	amount := big.NewInt(1_000_000)
	stateDB = statedb.New(ctx, testApp.EVMKeeper, statedb.NewEmptyTxConfig())
	_, err = testApp.EVMKeeper.CallEVM(
		ctx, stateDB, tokenABI, erc20types.ModuleAddress,
		contractAddress, true, false, nil, "mint",
		common.BytesToAddress(owner.Bytes()), amount,
	)
	require.NoError(t, err)
	chain.NextBlock()

	return sobyaIBCFixture{
		contract: contractAddress,
		abi:      tokenABI,
		amount:   amount,
		denom:    erc20types.CreateDenom(contractAddress.String()),
	}
}

// sendSOBYACosmosMsgs replaces the upstream test fee helper for IBC SDK messages.
// Cosmos EVM v0.6.0 hard-codes aatom in FeeCoins(); SOBYA requires asobya.
// This changes only the test transaction fee denomination, not production code.
func sendSOBYACosmosMsgs(chain *evmibctesting.TestChain, msgs ...sdk.Msg) (*abci.ExecTxResult, error) {
	chain.Coordinator.UpdateTimeForChain(chain)
	sender := chain.SenderAccount
	seq := sender.GetSequence()
	defer func() { _ = sender.SetSequence(seq + 1) }()

	tx, err := simutils.GenSignedMockTx(
		rand.New(rand.NewSource(time.Now().UnixNano())), chain.TxConfig, msgs,
		sdk.NewCoins(sdk.NewCoin(BaseDenom, sdkmath.NewInt(10_000_000_000_000_000))),
		simutils.DefaultGenTxGas, chain.ChainID,
		[]uint64{sender.GetAccountNumber()}, []uint64{seq}, chain.SenderPrivKey,
	)
	if err != nil { return nil, err }
	txBytes, err := chain.TxConfig.TxEncoder()(tx)
	if err != nil { return nil, err }
	ctx := chain.GetContext()
	res, err := chain.App.FinalizeBlock(&abci.RequestFinalizeBlock{
		Height: chain.App.LastBlockHeight() + 1, Time: chain.ProposedHeader.GetTime(),
		NextValidatorsHash: chain.NextVals.Hash(), Txs: [][]byte{txBytes},
		ProposerAddress: ctx.BlockHeader().ProposerAddress,
	})
	if err != nil { return nil, err }
	if len(res.TxResults) != 1 { return nil, fmt.Errorf("expected one transaction result, got %d", len(res.TxResults)) }
	txResult := res.TxResults[0]
	if _, err = chain.App.Commit(); err != nil { return txResult, err }
	chain.LatestCommittedHeader = chain.CurrentTMClientHeader()
	chain.TrustedValidators[uint64(chain.ProposedHeader.Height)] = chain.NextVals
	chain.Vals = chain.NextVals
	chain.NextVals = ibctesting.ApplyValSetChanges(chain, chain.Vals, res.ValidatorUpdates)
	chain.Vals.IncrementProposerPriority(1)
	chain.ProposedHeader = cmtproto.Header{
		ChainID: chain.ChainID, Height: chain.App.LastBlockHeight() + 1,
		AppHash: chain.App.LastCommitID().Hash, Time: chain.ProposedHeader.Time,
		ValidatorsHash: chain.Vals.Hash(), NextValidatorsHash: chain.NextVals.Hash(),
		ProposerAddress: chain.Vals.Proposer.Address,
	}
	if txResult.Code != 0 { return txResult, fmt.Errorf("%s/%d: %q", txResult.Codespace, txResult.Code, txResult.Log) }
	chain.Coordinator.IncrementTime()
	return txResult, nil
}
func TestSOBYAExternalERC20IBCRoundTrip(t *testing.T) {
	coordinator := evmibctesting.NewCoordinator(t, 2, 0, setupSOBYAIBCApp)
	chainA := coordinator.GetChain(evmibctesting.GetEvmChainID(1))
	chainB := coordinator.GetChain(evmibctesting.GetEvmChainID(2))
	// Upstream FeeCoins() is fixed to aatom; SOBYA IBC SDK messages must pay asobya.
	chainA.SendMsgsOverride = func(msgs ...sdk.Msg) (*abci.ExecTxResult, error) { return sendSOBYACosmosMsgs(chainA, msgs...) }
	chainB.SendMsgsOverride = func(msgs ...sdk.Msg) (*abci.ExecTxResult, error) { return sendSOBYACosmosMsgs(chainB, msgs...) }
	appA := chainA.App.(*App)
	appB := chainB.App.(*App)

	path := evmibctesting.NewTransferPath(chainA, chainB)
	path.Setup()

	sender := chainA.SenderAccounts[1]
	senderAddress := sender.SenderAccount.GetAddress()
	receiverAddress := chainB.SenderAccount.GetAddress()
	senderEVM := common.BytesToAddress(senderAddress.Bytes())
	amount := sdkmath.NewInt(100_000)
	timeout := clienttypes.NewHeight(1, 110)

	// The two cases exercise independent token-pair registrations and IBC
	// traces. They use the same upstream-provided ERC-20 test fixture; they are
	// transport/middleware tests, not deployments of the production WSOBY or
	// vault-controlled SUSD bytecode.
	for _, asset := range []struct {
		name   string
		symbol string
	}{
		{name: "WSOBY transport fixture", symbol: "tWSOBY"},
		{name: "SUSD transport fixture", symbol: "tSUSD"},
	} {
		t.Run(asset.symbol, func(t *testing.T) {
			fixture := deploySOBYAIBCFixture(t, chainA, asset.name, asset.symbol, senderAddress)

			// Exercise the real ICS-20 EVM precompile: it must convert the
			// sender's external ERC-20 balance into its bank representation and
			// dispatch the IBC packet without a separate ConvertERC20 transaction.
			precompile := ics20.NewPrecompile(
				appA.BankKeeper,
				*appA.StakingKeeper,
				appA.TransferKeeper,
				appA.IBCKeeper.ChannelKeeper,
				appA.Erc20Keeper,
			)
			ctxA := chainA.GetContext()
			stateDB := statedb.New(ctxA, appA.EVMKeeper, statedb.NewEmptyTxConfig())
			_, err := appA.EVMKeeper.CallEVM(
				ctxA,
				stateDB,
				precompile.ABI,
				senderEVM,
				precompile.Address(),
				true,
				false,
				nil,
				"transfer",
				transfertypes.PortID,
				path.EndpointA.ChannelID,
				fixture.denom,
				amount.BigInt(),
				senderEVM,
				receiverAddress.String(),
				timeout,
				uint64(0),
				"",
			)
			require.NoError(t, err)
			packet, err := evmibctesting.ParsePacketFromEvents(ctxA.EventManager().Events().ToABCIEvents())
			require.NoError(t, err)
			chainA.NextBlock()
			require.NoError(t, path.RelayPacket(packet))

			voucherDenom := transfertypes.NewDenom(
				fixture.denom,
				transfertypes.NewHop(path.EndpointB.ChannelConfig.PortID, path.EndpointB.ChannelID),
			).IBCDenom()
			voucherBalance := appB.BankKeeper.GetBalance(chainB.GetContext(), receiverAddress, voucherDenom)
			require.Equal(t, amount, voucherBalance.Amount, "destination must receive the exact IBC voucher amount")

			// Receiving an IBC voucher must create the module-owned ERC-20
			// extension mapping, while the source remains an externally owned pair.
			sourcePairID := appA.Erc20Keeper.GetTokenPairID(chainA.GetContext(), fixture.denom)
			sourcePair, found := appA.Erc20Keeper.GetTokenPair(chainA.GetContext(), sourcePairID)
			require.True(t, found)
			require.Equal(t, erc20types.OWNER_EXTERNAL, sourcePair.ContractOwner)

			voucherPairID := appB.Erc20Keeper.GetTokenPairID(chainB.GetContext(), voucherDenom)
			voucherPair, found := appB.Erc20Keeper.GetTokenPair(chainB.GetContext(), voucherPairID)
			require.True(t, found, "counterparty IBC voucher must have an ERC-20 extension pair")
			require.Equal(t, voucherDenom, voucherPair.Denom)
			require.Equal(t, erc20types.OWNER_MODULE, voucherPair.ContractOwner)

			// Return the voucher over the same channel. The source-side ERC-20
			// middleware must restore the original external ERC-20 representation.
			returnMsg := transfertypes.NewMsgTransfer(
				transfertypes.PortID,
				path.EndpointB.ChannelID,
				sdk.NewCoin(voucherDenom, amount),
				receiverAddress.String(),
				senderAddress.String(),
				timeout,
				0,
				"",
			)
			returnResult, err := chainB.SendMsgs(returnMsg)
			require.NoError(t, err)
			returnPacket, err := evmibctesting.ParsePacketFromEvents(returnResult.Events)
			require.NoError(t, err)
			require.NoError(t, path.RelayPacket(returnPacket))

			restored := appA.Erc20Keeper.BalanceOf(chainA.GetContext(), fixture.abi, fixture.contract, senderEVM)
			require.Equal(t, fixture.amount, restored, "round trip must restore the sender's original ERC-20 balance")
			moduleEscrow := appA.Erc20Keeper.BalanceOf(chainA.GetContext(), fixture.abi, fixture.contract, erc20types.ModuleAddress)
			require.Zero(t, moduleEscrow.Sign(), "round trip must release the external ERC-20 escrow")
			require.True(t, appB.BankKeeper.GetBalance(chainB.GetContext(), receiverAddress, voucherDenom).Amount.IsZero(),
				"returned voucher supply must be burned on the counterparty")
		})
	}
}
