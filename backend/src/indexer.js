import { ethers } from "ethers";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { stmts } from "./db.js";

const __dirname = dirname(fileURLToPath(import.meta.url));
const cfg = JSON.parse(
  readFileSync(join(__dirname, "..", "..", "shared", "deployment.json"), "utf8")
);

const provider = new ethers.JsonRpcProvider(cfg.rpc);
const market = new ethers.Contract(cfg.addresses.Marketplace, cfg.abis.Marketplace, provider);

/**
 * Indexer: keeps the off-chain order book in sync with on-chain reality.
 * - OrderFilled  -> mark matching open order(s) filled, record the fill.
 * - OrderCancelled -> mark matching open order(s) cancelled.
 * Backfills from last processed block, then subscribes live.
 */
export async function startIndexer() {
  const fromBlock = Number(stmts.getMeta.get("lastBlock")?.value ?? 0);
  const head = await provider.getBlockNumber();
  console.log(`[indexer] backfilling ${fromBlock} -> ${head}`);

  const filled = await market.queryFilter(market.filters.OrderFilled(), fromBlock, head);
  for (const ev of filled) handleFilled(ev);

  const cancelled = await market.queryFilter(market.filters.OrderCancelled(), fromBlock, head);
  for (const ev of cancelled) handleCancelled(ev);

  stmts.setMeta.run("lastBlock", String(head));
  console.log(`[indexer] backfill done. filled=${filled.length} cancelled=${cancelled.length}`);

  // live subscriptions
  market.on(market.filters.OrderFilled(), (...args) => {
    const ev = args[args.length - 1];
    handleFilled(ev.log ?? ev);
    bumpBlock(ev);
  });
  market.on(market.filters.OrderCancelled(), (...args) => {
    const ev = args[args.length - 1];
    handleCancelled(ev.log ?? ev);
    bumpBlock(ev);
  });
  console.log("[indexer] live subscriptions active");
}

function bumpBlock(ev) {
  const bn = ev?.log?.blockNumber ?? ev?.blockNumber;
  if (bn) stmts.setMeta.run("lastBlock", String(bn));
}

function handleFilled(ev) {
  const a = ev.args;
  const seller = a.seller ?? a[0];
  const buyer = a.buyer ?? a[1];
  const collection = a.collection ?? a[2];
  const tokenId = (a.tokenId ?? a[3]).toString();
  const amount = (a.amount ?? a[4]).toString();
  const price = (a.price ?? a[5]).toString();
  const protocolFee = (a.protocolFee ?? a[6]).toString();
  const royalty = (a.royalty ?? a[7]).toString();

  stmts.insertFill.run({
    txHash: ev.transactionHash,
    logIndex: ev.index ?? ev.logIndex ?? 0,
    seller, buyer, collection, tokenId, amount, price, protocolFee, royalty,
    blockNumber: ev.blockNumber,
  });
  // Best-effort: mark any open order from this seller/collection/token as filled.
  const open = stmts.ordersByCollection.all(collection)
    .filter((o) => o.tokenId === tokenId && o.seller.toLowerCase() === seller.toLowerCase());
  for (const o of open) stmts.setOrderStatus.run("filled", o.hash);
  console.log(`[indexer] fill token#${tokenId} ${seller} -> ${buyer} (${price} OATs)`);
}

function handleCancelled(ev) {
  const a = ev.args;
  const seller = a.seller ?? a[0];
  const nonce = (a.nonce ?? a[1]).toString();
  stmts.markCancelledBySellerNonce.run(seller, nonce);
  console.log(`[indexer] cancel seller=${seller} nonce=${nonce}`);
}

export { provider, market, cfg };
