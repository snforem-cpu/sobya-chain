import { readFile } from "node:fs/promises";
import { reconcileLedgerWithD1 } from "./reconcile-ledger.js";

const apiBase = process.env.SOBYA_AUTO_EXCHANGE_API_URL || "https://sobya-buy-api.snforem.workers.dev";
const oidc = process.env.GITHUB_OIDC_TOKEN;
const repository = process.env.GH_REPOSITORY;
const token = process.env.GH_TOKEN;
if (!oidc || !repository || !token) throw new Error("GitHub OIDC token, repository, and GitHub token are required");
const api = "https://api.github.com/repos/" + repository;
try {
  const claims = JSON.parse(Buffer.from(oidc.split(".")[1], "base64url").toString("utf8"));
  console.log("D1 bridge OIDC identity:", JSON.stringify({
    issuer: claims.iss, audience: claims.aud, repository: claims.repository,
    ref: claims.ref, workflow: claims.workflow_ref
  }));
} catch {
  throw new Error("GitHub OIDC identity token is malformed");
}
const ghHeaders = { accept: "application/vnd.github+json", authorization: "Bearer " + token,
  "x-github-api-version": "2022-11-28" };
async function gh(path, options = {}) {
  const response = await fetch(api + path, { ...options,
    headers: { ...ghHeaders, ...(options.body ? { "content-type": "application/json" } : {}) } });
  const body = response.status === 204 ? null : await response.json();
  if (!response.ok) throw new Error("GitHub API " + response.status + ": " + JSON.stringify(body));
  return body;
}
async function d1(path, options = {}) {
  const response = await fetch(apiBase + path, { ...options,
    headers: { authorization: "Bearer " + oidc, origin: "https://snforem-cpu.github.io", ...(options.body ? { "content-type": "application/json" } : {}) } });
  const raw = await response.text();
  let body;
  try { body = JSON.parse(raw); }
  catch {
    throw new Error("SOBYA D1 API returned non-JSON HTTP " + response.status +
      " (" + (response.headers.get("content-type") || "unknown content type") + "): " + raw.slice(0, 240));
  }
  if (!response.ok) throw new Error("SOBYA D1 API " + response.status + ": " + JSON.stringify(body));
  return body;
}
const ledgerFile = await gh("/contents/auto-exchange/ledger.json?ref=main");
const ledger = JSON.parse(Buffer.from(ledgerFile.content, "base64").toString("utf8"));
if (!Array.isArray(ledger.quotes) || !Array.isArray(ledger.returnQuotes)) throw new Error("Invalid exchange ledger schema");
const remote = await d1("/internal/open-quotes");
for (const quote of remote.quotes || []) {
  if (Number(quote.chainId) === 1 && !/^0x[0-9a-fA-F]{40}$/.test(quote.tokenAddress || "")) {
    throw new Error("D1 buy quote has invalid USDT token address");
  }
}
const reconciliation = reconcileLedgerWithD1(ledger, remote.quotes || []);
const changed = reconciliation.changed;
let ledgerSha = ledgerFile.sha;
if (changed) {
  ledger.lastUpdatedAt = new Date().toISOString();
  const saved = await gh("/contents/auto-exchange/ledger.json", { method: "PUT",
    body: JSON.stringify({ message: "Import D1 Auto Exchange reservations into settlement ledger",
      content: Buffer.from(JSON.stringify(ledger, null, 2) + "\n").toString("base64"),
      sha: ledgerSha, branch: "main" }) });
  ledgerSha = saved.content.sha;
}
const sync = await d1("/internal/sync-ledger", { method: "POST",
  body: JSON.stringify({ quotes: ledger.quotes, returnQuotes: ledger.returnQuotes }) });
console.log("D1 quote bridge complete. Imported " + reconciliation.importedCount +
  " reservations, reconciled " + reconciliation.reconciledCount +
  " existing states, expired " + reconciliation.expiredCount +
  " stale open quotes; synchronized " + sync.updated + " order states.");
