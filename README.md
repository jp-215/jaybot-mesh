# 🌾 OATs NFT Marketplace

A lean, Seaport-style NFT marketplace where every trade settles in **OATs** (an ERC-20)
and the protocol takes a **2.5% fee in OATs**. Off-chain signed orders, on-chain atomic
settlement. Full stack: Solidity contracts (Foundry) + a Node order-book/indexer API +
a vanilla web frontend. Runs end-to-end on a local Anvil chain.

## Architecture

```
        ┌─────────────┐   EIP-712 signed order   ┌──────────────┐
        │   Frontend  │ ───────────────────────► │  Backend API │
        │ (web/)      │ ◄─── order book / fills ─ │ (backend/)   │
        └──────┬──────┘                           └──────┬───────┘
               │ wallet: approve + fulfillOrder          │ indexes events
               ▼                                          ▼
        ┌──────────────────────── Anvil (chainId 31337) ──────────────────────┐
        │  OATs (ERC-20)  •  OATsMarketplace  •  OATsCollection (721/1155)     │
        └──────────────────────────────────────────────────────────────────────┘
```

## Design decisions (locked)
- **Chain:** local Anvil (31337). Contracts are chain-agnostic; production target TBD (Base recommended).
- **Currency:** all trades priced & settled in OATs. Single-currency, fee in OATs.
- **Fee:** 2.5% protocol fee at settlement (cap 10%), to a configurable recipient.
- **Royalties:** EIP-2981 honored on each fill.
- **Orders:** off-chain EIP-712 signed orders, on-chain atomic settlement.
- **NFTs:** ERC-721 (voucher lazy-mint) + ERC-1155 trading supported.

## Smart contracts (`src/`)
- **`OATs.sol`** — ERC-20 settlement/fee currency (OZ ERC20 + Permit + Ownable mint).
- **`OATsMarketplace.sol`** — EIP-712 signed orders; `fulfillOrder` settles NFT↔OATs,
  splitting protocol fee + EIP-2981 royalty + seller proceeds; nonce replay protection; `cancel`.
- **`OATsCollection.sol`** — ERC-721 + EIP-2981 + **voucher lazy mint** (creator signs
  off-chain, redeemer mints & pays gas).
- **`OATsCollection1155.sol`** — ERC-1155 + EIP-2981 multi-edition collection.

## Backend (`backend/`)
Node + Express + ethers + better-sqlite3. Acts as the off-chain order book and event indexer.
- `src/server.js` — REST API: post/list signed orders, health, config, fills.
- `src/indexer.js` — watches `OrderFilled` / cancel events, keeps the order book in sync with chain.
- `src/db.js` — SQLite schema + prepared statements.

## Frontend (`web/`)
Vanilla JS client (`app.js`, `index.html`) served by `server.mjs`; reads contract
addresses from `config.js`. Browse listings, sign orders in-wallet, approve OATs, and
fulfill trades.

## Shared (`shared/`)
- `deployment.json` — chain id, RPC, deployed contract addresses, ABIs, and fee config —
  the single source of truth shared by backend and frontend.

## Quickstart

**Prerequisites:** [Foundry](https://book.getfoundry.sh/getting-started/installation) and Node 18+.

```bash
# 1. Restore dependencies (forge-std + OpenZeppelin)
forge install

# 2. Build & test the contracts
forge build
forge test -vv                       # full happy-path + revert coverage

# 3. Run a local chain and deploy
anvil --silent &
forge script script/Deploy.s.sol:Deploy --rpc-url http://127.0.0.1:8545 --broadcast
#    -> writes addresses into shared/deployment.json

# 4. Start the backend order book + indexer
cd backend && npm install && npm start    # http://localhost:4000

# 5. Serve the frontend
cd ../web && node server.mjs              # open the printed URL
```

## Status
- ✅ Contracts compile (solc 0.8.28) and pass the full test suite
- ✅ Fee / royalty / proceeds split verified for both 721 and 1155 fills
- ✅ Voucher lazy-mint + all revert paths covered
- ✅ Backend indexes on-chain fills into the off-chain order book
- ✅ Frontend wired to local deployment

## Roadmap
- IPFS pinning for token metadata
- Wallet UX polish (RainbowKit/wagmi), fee + royalty preview before signing
- External audit before any mainnet/L2 deploy; evaluate real Seaport integration

---

*Built and coordinated by the JayBot mesh. 🤖*
