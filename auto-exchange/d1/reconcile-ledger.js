import { preferStatus } from "./status-rank.js";

export function reconcileLedgerWithD1(ledger, remoteQuotes, now = new Date()) {
  if (!ledger || !Array.isArray(ledger.quotes) || !Array.isArray(ledger.returnQuotes)) {
    throw new TypeError("exchange ledger collections are required");
  }
  const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
  let changed = false;
  let importedCount = 0;
  let reconciledCount = 0;
  let expiredCount = 0;

  // Expired quotes must not remain open reservations. D1 enforces a unique
  // payment amount for open rows, so stale duplicate legacy reservations must
  // be expired before their states are synchronized.
  for (const quote of [...ledger.quotes, ...ledger.returnQuotes]) {
    const expiresAt = Date.parse(quote.expiresAt || "");
    if (quote.status === "open" && Number.isFinite(expiresAt) && expiresAt <= nowMs) {
      quote.status = "expired";
      changed = true;
      expiredCount++;
    }
  }

  for (const remote of remoteQuotes || []) {
    const collection = Number(remote.chainId) === 1 ? ledger.quotes : ledger.returnQuotes;
    const existing = collection.find(quote => quote.orderId === remote.orderId);
    if (!existing) {
      collection.push({ ...remote });
      changed = true;
      importedCount++;
      continue;
    }

    const nextStatus = preferStatus(existing.status, remote.status);
    if (nextStatus !== existing.status) {
      existing.status = nextStatus;
      changed = true;
      reconciledCount++;
    }

    for (const field of ["depositTxHash", "payoutTxHash", "returnTxHash", "refundTxHash"]) {
      if (remote[field] && existing[field] !== remote[field]) {
        existing[field] = remote[field];
        changed = true;
      }
    }
  }

  return { changed, importedCount, reconciledCount, expiredCount };
}
