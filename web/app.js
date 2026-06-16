/* OATs Market frontend — vanilla + ethers v6. MVP: orders live in localStorage
   (off-chain order book stand-in until the backend indexer ships). */
const CFG = window.OATS_CONFIG;
const A = CFG.addresses;
let provider, signer, account, oats, market, col721, col1155;

const $ = (id) => document.getElementById(id);
const toast = (msg, kind = "") => {
  const el = document.createElement("div");
  el.className = "t-item " + kind;
  el.textContent = msg;
  $("toast").appendChild(el);
  setTimeout(() => el.remove(), 5200);
};
const fmt = (wei) => Number(ethers.formatEther(wei)).toLocaleString(undefined, { maximumFractionDigits: 4 });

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
const domain = () => ({
  name: "OATsMarketplace",
  version: "1",
  chainId: CFG.chainId,
  verifyingContract: A.Marketplace,
});

// --- order book (localStorage MVP) ---
const KEY = "oats_orders_v1";
const loadOrders = () => JSON.parse(localStorage.getItem(KEY) || "[]");
const saveOrders = (o) => localStorage.setItem(KEY, JSON.stringify(o));

async function connect() {
  if (!window.ethereum) {
    toast("No injected wallet found. Install MetaMask and add the Anvil network (RPC http://127.0.0.1:8545, chainId 31337).", "err");
    return;
  }
  provider = new ethers.BrowserProvider(window.ethereum);
  await provider.send("eth_requestAccounts", []);
  const net = await provider.getNetwork();
  if (Number(net.chainId) !== CFG.chainId) {
    try {
      await window.ethereum.request({
        method: "wallet_addEthereumChain",
        params: [{
          chainId: "0x" + CFG.chainId.toString(16),
          chainName: "Anvil Local",
          rpcUrls: [CFG.rpc],
          nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
        }],
      });
    } catch (e) {}
  }
  signer = await provider.getSigner();
  account = await signer.getAddress();
  oats = new ethers.Contract(A.OATs, CFG.abis.OATs, signer);
  market = new ethers.Contract(A.Marketplace, CFG.abis.Marketplace, signer);
  col721 = new ethers.Contract(A.Collection721, CFG.abis.Collection721, signer);
  col1155 = new ethers.Contract(A.Collection1155, CFG.abis.Collection1155, signer);
  $("connect").textContent = account.slice(0, 6) + "…" + account.slice(-4);
  $("net").textContent = "Anvil · 31337";
  await refreshBal();
  render();
  toast("Wallet connected.", "ok");
}

async function refreshBal() {
  if (!oats) return;
  const b = await oats.balanceOf(account);
  $("bal").innerHTML = `OATs balance: <b>${fmt(b)}</b>`;
}

function colAddr(kind) { return kind === "1155" ? A.Collection1155 : A.Collection721; }

async function mint() {
  try {
    const id = BigInt($("mintId").value || "0");
    const uri = $("mintUri").value.trim();
    const roy = BigInt($("mintRoyalty").value || "0");
    if (!uri) return toast("Metadata URI required.", "err");
    toast("Minting…");
    const tx = await col721.mint(account, id, uri, roy);
    await tx.wait();
    toast(`Minted token #${id}.`, "ok");
  } catch (e) { toast(parseErr(e), "err"); }
}

async function list() {
  try {
    const kind = $("listCol").value;
    const collection = colAddr(kind);
    const itemType = kind === "1155" ? 1 : 0;
    const tokenId = BigInt($("listId").value || "0");
    const amount = BigInt($("listAmt").value || "1");
    const price = ethers.parseEther($("listPrice").value || "0");
    if (price <= 0n) return toast("Price must be > 0.", "err");

    // ensure marketplace is approved to move the NFT
    const c = kind === "1155" ? col1155 : col721;
    const approved = await c.isApprovedForAll(account, A.Marketplace);
    if (!approved) {
      toast("Approving marketplace to transfer your NFT…");
      const ap = await c.setApprovalForAll(A.Marketplace, true);
      await ap.wait();
    }

    const nonce = BigInt(Date.now()); // simple unique nonce for MVP
    const order = { seller: account, collection, itemType, tokenId, amount, price, nonce, expiry: 0n };
    const signature = await signer.signTypedData(domain(), ORDER_TYPES, order);

    const orders = loadOrders();
    orders.push({
      ...order,
      tokenId: tokenId.toString(), amount: amount.toString(),
      price: price.toString(), nonce: nonce.toString(), expiry: "0",
      signature, kind, chainId: CFG.chainId,
    });
    saveOrders(orders);
    toast(`Listed token #${tokenId} for ${$("listPrice").value} OATs.`, "ok");
    render();
  } catch (e) { toast(parseErr(e), "err"); }
}

async function buy(o) {
  try {
    if (!account) return toast("Connect your wallet first.", "err");
    const price = BigInt(o.price);
    const allowance = await oats.allowance(account, A.Marketplace);
    if (allowance < price) {
      toast("Approving OATs spend…");
      const ap = await oats.approve(A.Marketplace, ethers.MaxUint256);
      await ap.wait();
    }
    const order = {
      seller: o.seller, collection: o.collection, itemType: o.itemType,
      tokenId: BigInt(o.tokenId), amount: BigInt(o.amount),
      price: BigInt(o.price), nonce: BigInt(o.nonce), expiry: BigInt(o.expiry),
    };
    toast("Submitting purchase…");
    const tx = await market.fulfillOrder(order, o.signature);
    await tx.wait();
    // remove filled order locally
    saveOrders(loadOrders().filter((x) => x.signature !== o.signature));
    await refreshBal();
    render();
    toast(`Bought token #${o.tokenId}! 🎉`, "ok");
  } catch (e) { toast(parseErr(e), "err"); }
}

function render() {
  const orders = loadOrders().filter((o) => o.chainId === CFG.chainId);
  const grid = $("lgrid");
  grid.innerHTML = "";
  $("empty").style.display = orders.length ? "none" : "block";
  for (const o of orders) {
    const price = BigInt(o.price);
    const fee = (price * BigInt(CFG.feeBps)) / 10000n;
    const div = document.createElement("div");
    div.className = "nft";
    div.innerHTML = `
      <div class="art">${o.kind === "1155" ? "🖼️" : "🎨"}</div>
      <div class="body">
        <div class="t">${o.kind === "1155" ? "Edition" : "Art"} #${o.tokenId}</div>
        <div class="meta">Seller ${o.seller.slice(0, 6)}…${o.seller.slice(-4)}${o.kind === "1155" ? " · x" + o.amount : ""}</div>
        <div class="price">${fmt(price)} OATs</div>
        <div class="break">Protocol fee 2.5% = ${fmt(fee)} OATs · +EIP-2981 royalty at settlement</div>
        <button data-buy style="margin-top:auto">Buy</button>
      </div>`;
    div.querySelector("[data-buy]").onclick = () => buy(o);
    grid.appendChild(div);
  }
}

function parseErr(e) {
  const m = e?.shortMessage || e?.reason || e?.info?.error?.message || e?.message || String(e);
  return m.length > 160 ? m.slice(0, 157) + "…" : m;
}

$("connect").onclick = connect;
$("mintBtn").onclick = mint;
$("listBtn").onclick = list;
$("refresh").onclick = render;
render();
