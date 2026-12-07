// SOBYA Auto Exchange — isolated policy configuration.
export const AUTO_EXCHANGE_POLICY = Object.freeze({
  quoteCurrency: "USDT",
  payoutAsset: "SOBY",
  exchangeFeeBps: 100,
  quoteValiditySeconds: 600,
  // Price is stored in D1 and changes only through the authenticated manual-price workflow.
  pricingMode: "manual-fixed",
  // Same EVM address on Ethereum and SOBYA; balances are chain-specific.
  inventoryWalletEvmAddress: "0xebdb899fFE84a89e1d576964b640491c135651AD",
  ethereumChainId: 1,
  sobyaEvmChainId: 357812033857,
  // Shared activation policy for both directions, using one inventory wallet and one signing key.
  tradingEnabled: true,
  payoutEnabled: true,
});
