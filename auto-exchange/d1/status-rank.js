const STATUS_RANK = Object.freeze({
  open: 0,
  expired: 1,
  paid: 2,
  returned: 2,
  payout_waiting_funds: 3,
  refund_waiting_funds: 3,
  payout_prepared: 4,
  refund_prepared: 4,
  review: 4.5,
  payout_broadcast: 5,
  refund_broadcast: 5,
  settled: 7,
  refunded: 7
});

export function statusRank(status) {
  return STATUS_RANK[status] ?? -1;
}

export function preferStatus(current, incoming) {
  return statusRank(incoming) > statusRank(current) ? incoming : current;
}
