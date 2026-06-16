import Database from "better-sqlite3";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const __dirname = dirname(fileURLToPath(import.meta.url));
const db = new Database(join(__dirname, "..", "oats.db"));
db.pragma("journal_mode = WAL");

db.exec(`
  CREATE TABLE IF NOT EXISTS orders (
    hash         TEXT PRIMARY KEY,
    seller       TEXT NOT NULL,
    collection   TEXT NOT NULL,
    itemType     INTEGER NOT NULL,
    tokenId      TEXT NOT NULL,
    amount       TEXT NOT NULL,
    price        TEXT NOT NULL,
    nonce        TEXT NOT NULL,
    expiry       TEXT NOT NULL,
    signature    TEXT NOT NULL,
    status       TEXT NOT NULL DEFAULT 'open', -- open | filled | cancelled
    createdAt    INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS fills (
    txHash       TEXT,
    logIndex     INTEGER,
    seller       TEXT,
    buyer        TEXT,
    collection   TEXT,
    tokenId      TEXT,
    amount       TEXT,
    price        TEXT,
    protocolFee  TEXT,
    royalty      TEXT,
    blockNumber  INTEGER,
    PRIMARY KEY (txHash, logIndex)
  );

  CREATE TABLE IF NOT EXISTS meta ( key TEXT PRIMARY KEY, value TEXT );
`);

export const stmts = {
  insertOrder: db.prepare(`
    INSERT OR REPLACE INTO orders
    (hash,seller,collection,itemType,tokenId,amount,price,nonce,expiry,signature,status,createdAt)
    VALUES (@hash,@seller,@collection,@itemType,@tokenId,@amount,@price,@nonce,@expiry,@signature,'open',@createdAt)
  `),
  listOpenOrders: db.prepare(`SELECT * FROM orders WHERE status='open' ORDER BY createdAt DESC`),
  ordersByCollection: db.prepare(
    `SELECT * FROM orders WHERE status='open' AND lower(collection)=lower(?) ORDER BY createdAt DESC`
  ),
  getOrder: db.prepare(`SELECT * FROM orders WHERE hash=?`),
  setOrderStatus: db.prepare(`UPDATE orders SET status=? WHERE hash=?`),
  markFilledBySellerNonce: db.prepare(
    `UPDATE orders SET status='filled' WHERE lower(seller)=lower(?) AND nonce=? AND status='open'`
  ),
  markCancelledBySellerNonce: db.prepare(
    `UPDATE orders SET status='cancelled' WHERE lower(seller)=lower(?) AND nonce=? AND status='open'`
  ),
  insertFill: db.prepare(`
    INSERT OR IGNORE INTO fills
    (txHash,logIndex,seller,buyer,collection,tokenId,amount,price,protocolFee,royalty,blockNumber)
    VALUES (@txHash,@logIndex,@seller,@buyer,@collection,@tokenId,@amount,@price,@protocolFee,@royalty,@blockNumber)
  `),
  listFills: db.prepare(`SELECT * FROM fills ORDER BY blockNumber DESC LIMIT 100`),
  getMeta: db.prepare(`SELECT value FROM meta WHERE key=?`),
  setMeta: db.prepare(`INSERT OR REPLACE INTO meta (key,value) VALUES (?,?)`),
};

export default db;
