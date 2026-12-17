package app

import (
	"testing"

	abci "github.com/cometbft/cometbft/abci/types"
	sdkmath "cosmossdk.io/math"
	sdk "github.com/cosmos/cosmos-sdk/types"
	evmibctesting "github.com/cosmos/evm/testutil/ibc"
	transfertypes "github.com/cosmos/ibc-go/v10/modules/apps/transfer/types"
	clienttypes "github.com/cosmos/ibc-go/v10/modules/core/02-client/types"
	"github.com/stretchr/testify/require"
)

// TestSOBYANativeSOBYIBCRoundTrip proves that native SOBY (asobya) can use
// standard ICS-20 bank transfers without registering WSOBY or SUSD in x/erc20.
func TestSOBYANativeSOBYIBCRoundTrip(t *testing.T) {
	coordinator := evmibctesting.NewCoordinator(t, 2, 0, setupSOBYAIBCApp)
	chainA := coordinator.GetChain(evmibctesting.GetEvmChainID(1))
	chainB := coordinator.GetChain(evmibctesting.GetEvmChainID(2))
	chainA.SendMsgsOverride = func(msgs ...sdk.Msg) (*abci.ExecTxResult, error) {
		return sendSOBYACosmosMsgs(chainA, msgs...)
	}
	chainB.SendMsgsOverride = func(msgs ...sdk.Msg) (*abci.ExecTxResult, error) {
		return sendSOBYACosmosMsgs(chainB, msgs...)
	}

	appA := chainA.App.(*App)
	appB := chainB.App.(*App)
	path := evmibctesting.NewTransferPath(chainA, chainB)
	path.Setup()

	sender := chainA.SenderAccount.GetAddress()
	receiver := chainB.SenderAccount.GetAddress()
	amount := sdkmath.NewInt(1_000_000_000_000_000_000) // 1 SOBY, large enough to distinguish the return from test fees
	timeout := clienttypes.NewHeight(1, 110)

	sendMsg := transfertypes.NewMsgTransfer(
		transfertypes.PortID,
		path.EndpointA.ChannelID,
		sdk.NewCoin(BaseDenom, amount),
		sender.String(),
		receiver.String(),
		timeout,
		0,
		"",
	)
	sendResult, err := chainA.SendMsgs(sendMsg)
	require.NoError(t, err)
	packet, err := evmibctesting.ParsePacketFromEvents(sendResult.Events)
	require.NoError(t, err)
	require.NoError(t, path.RelayPacket(packet))

	voucherDenom := transfertypes.NewDenom(
		BaseDenom,
		transfertypes.NewHop(path.EndpointB.ChannelConfig.PortID, path.EndpointB.ChannelID),
	).IBCDenom()
	voucher := appB.BankKeeper.GetBalance(chainB.GetContext(), receiver, voucherDenom)
	require.Equal(t, amount, voucher.Amount, "Osmosis-side chain must receive the exact native SOBY voucher amount")

	sourceAfterSend := appA.BankKeeper.GetBalance(chainA.GetContext(), sender, BaseDenom).Amount
	returnMsg := transfertypes.NewMsgTransfer(
		transfertypes.PortID,
		path.EndpointB.ChannelID,
		sdk.NewCoin(voucherDenom, amount),
		receiver.String(),
		sender.String(),
		timeout,
		0,
		"",
	)
	returnResult, err := chainB.SendMsgs(returnMsg)
	require.NoError(t, err)
	returnPacket, err := evmibctesting.ParsePacketFromEvents(returnResult.Events)
	require.NoError(t, err)
	require.NoError(t, path.RelayPacket(returnPacket))

	restored := appA.BankKeeper.GetBalance(chainA.GetContext(), sender, BaseDenom).Amount
	require.True(t, restored.GT(sourceAfterSend), "returning the voucher must increase the source account balance after transfer fees")
	require.True(t, appB.BankKeeper.GetBalance(chainB.GetContext(), receiver, voucherDenom).Amount.IsZero(),
		"returned IBC voucher must be burned on the counterparty")
}
