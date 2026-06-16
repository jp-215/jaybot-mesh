import express from "express";
import cors from "cors";
import { ethers } from "ethers";
import { stmts } from "./db.js";
import { startIndexer, provider, market, cfg } from "./indexer.js";

const app = express();
app.use(cors());
app.use(express.json());

const PORT = process.env.PORT || 4000;

// EIP-712 domain/types must match OATsMarketplace exactly.
const DOMAIN = {
  name: "OATsMarketplace",
  version: "1",
  chainId: cfg.chainId,
  verifyingContract: cfg.addresses.Marketplace,
};
const ORDER_TYPES = {
  Order: [
    { name: "seller", type: "address" },
    { name: "collection", type: "address" },
    { name: "itemType", type: "uint8" },
    { name: "tokenId", type: "uint256" },
    { name: "amount", type: "uint256" },
    { name: "price", type: "uint256" },
    { name: "nonce", type: "uint256" },
    { name: "expiry", type: "uint256" },
  ],
};

function recoverSeller(order, signature) {
  return ethers.verifyTypedData(DOMAIN, ORDER_TYPES, order, signature);
}

// --- health & config ---
app.get("/api/health", (_req, res) => res.json({ ok: true, chainId: cfg.chainId }));
app.get("/api/config", (_req, res) =>
  res.json({ chainId: cfg.chainId, rpc: cfg.rpc, addresses: cfg.addresses, feeBps: cfg.feeBps })
);

// --- order book ---
// Submit a signed listing. Server verifies the signature before storing.
app.post("/api/orders", (req, res) => {
  try {
    const { order, signature } = req.body;
    if (!order || !signature) return res.status(400).json({ error: "order+signature required" });

    const normalized = {
      seller: ethers.getAddress(order.seller),
      collection: ethers.getAddress(order.collection),
      itemType: Number(order.itemType),
      tokenId: String(order.tokenId),
      amount: String(order.amount),
      price: String(order.price),
      nonce: String(order.nonce),
      expiry: String(order.expiry),
    };

    const recovered = recoverSeller(normalized, signature);
    if (recovered.toLowerCase() !== normalized.seller.toLowerCase()) {
      return res.status(400).json({ error: "signature does not match seller", recovered });
    }

    const hash = ethers.TypedDataEncoder.hash(DOMAIN, ORDER_TYPES, normalized);
    stmts.insertOrder.run({ hash, ...normalized, signature, createdAt: Date.now() });
    res.json({ ok: true, hash, order: normalized });
  } catch (e) {
    res.status(400).json({ error: String(e.message || e) });
  }
});

app.get("/api/orders", (req, res) => {
  const { collection } = req.query;
  const rows = collection
    ? stmts.ordersByCollection.all(collection)
    : stmts.listOpenOrders.all();
  res.json(rows);
});

app.get("/api/orders/:hash", (req, res) => {
  const row = stmts.getOrder.get(req.params.hash);
  if (!row) return res.status(404).json({ error: "not found" });
  res.json(row);
});

// --- activity feed (on-chain fills via indexer) ---
app.get("/api/fills", (_req, res) => res.json(stmts.listFills.all()));

// --- collection metadata reads (direct chain calls) ---
app.get("/api/collection/:address/token/:id", async (req, res) => {
  try {
    const { address, id } = req.params;
    const c = new ethers.Contract(
      address,
      cfg.abis.Collection721,
      provider
    );
    const [owner, uri] = await Promise.all([
      c.ownerOf(id).catch(() => null),
      c.tokenURI(id).catch(() => null),
    ]);
    res.json({ address, tokenId: id, owner, tokenURI: uri });
  } catch (e) {
    res.status(400).json({ error: String(e.message || e) });
  }
});

app.listen(PORT, async () => {
  console.log(`[api] OATs backend listening on http://127.0.0.1:${PORT}`);
  try {
    await startIndexer();
  } catch (e) {
    console.error("[indexer] failed to start:", e.message);
  }
});
