# Pokpeg / PokpegHook

> **Fully on-chain pixel-art NFTs, minted in lockstep with a Uniswap V4 ERC20 token.**

![License](https://img.shields.io/badge/License-MIT-blue.svg)
![Solidity](https://img.shields.io/badge/Solidity-0.8.20-363636.svg)
![Uniswap V4](https://img.shields.io/badge/Uniswap-V4%20Hook-FF007A.svg)
![Fully On-Chain](https://img.shields.io/badge/SVG-100%25%20On--Chain-00C853.svg)
![ERC20](https://img.shields.io/badge/ERC20-Solady-orange.svg)

---

## ✨ Highlights

- **100% on-chain SVG** — every pixel is rendered from `<rect>` data stored in contract storage. No IPFS, no off-chain renderer, no JSON gateway.
- **Uniswap V4 Hook driven randomness** — a custom `BaseHook` re-stirs the seed on every swap; `keccak256(count, prevSeed, block.timestamp, block.prevrandao, block.number)`.
- **ERC20 ↔ NFT strong consistency** — `balanceOf(user) / 1e18 == OwnerPokpegsCount(user)` is enforced by `_afterTokenTransfer`. Buying mints, selling burns.
- **Trait packed into one `uint256`** — 18 trait fields × 1 byte each, written in a single `SSTORE`.
- **Permissionless rarity** — rare traits emerge from probability masks (e.g. horn 20%, accessories/wings 30%, hair/tail 80%) instead of an explicit rarity table.
- **Fair launch** — `maxBuy()` opens at 1% of supply and grows linearly by 0.01% per second, blocking snipers without a centralized whitelist.
- **Hook-gated activation** — only the V4 hook can call `start()` after liquidity is first added, preventing pre-pool transfers.
- **Zero external oracle** — no Chainlink VRF, no off-chain keeper, no external dependency for either rendering or randomness.

## 🏗 Architecture Overview

```mermaid
flowchart LR
    User((User))
    Pool[Uniswap V4 Pool]
    Hook[PokpegHook<br/>BaseHook + IRandomSeedProvider + SvgGenerator]
    Token[PokpegToken<br/>Solady ERC20 + Pokpeg]
    Pokpeg[Pokpeg<br/>holder list + mint/burn/transfer]
    Meta[PokpegMetadata<br/>uint256 bit-packing]
    Rects[SvgRects<br/>Rect -> &lt;rect&gt;]

    User -- swap --> Pool
    Pool -- afterSwap / afterAddLiquidity --> Hook
    Hook -- randomSeed() --> Token
    Token -- _afterTokenTransfer --> Pokpeg
    Pokpeg -- decode/encode --> Meta
    Hook -- generate(seed) --> Rects
    Meta --> Rects
```

| Layer       | Contract             | Responsibility                                                      |
| ----------- | -------------------- | ------------------------------------------------------------------- |
| Liquidity   | `PokpegHook.sol`     | V4 Hook, random source, SVG renderer, token activator               |
| Token       | `PokpegToken.sol`    | Solady ERC20 + sync rules between balance and NFT count             |
| NFT core    | `Pokpeg.sol`         | Holder list, owned-list management, `_nextPokpeg` (random sampling) |
| Metadata    | `PokpegMetadata.sol` | 18-trait `uint256` codec                                            |
| Pixel layer | `SvgRects.sol`       | Convert `Rect{x,y,w,h}` to SVG `<rect>` strings                     |

## 🎨 How On-Chain SVG Generation Works

### Canvas

- Fixed **24 × 24** pixel grid (`SVG_SIZE = 24`).
- Output is `<svg viewBox="0 0 24 24">…</svg>` — pure pixel art, scales infinitely.
- Each shape is a `Rect{x, y, width, height}`; multiple `<rect>` tiles compose every layer.

### Z-order layers (10 layers, painter's algorithm)

| Order | Layer         | Color source                | Probability |
| ----- | ------------- | --------------------------- | ----------- |
| 0     | `background`  | `backgroundColors[6]`       | 100%        |
| 1     | `body`        | `colors[36]` → `bodyColor`  | 100%        |
| 2     | `horn`        | `colors[36]` → `hornColor`  | 20%         |
| 3     | `accessories` | `colors[36]` → `accColor`   | 30%         |
| 4     | `wings`       | reuses `bodyColor`          | 30%         |
| 5     | `hair`        | `colors[36]` → `hairColor`  | 80%         |
| 6     | `tail`        | `colors[36]` → `tailColor`  | 80%         |
| 7     | `legsFront`   | reuses `bodyColor`          | 100%        |
| 8     | `legsBack`    | reuses `bodyColor`          | 100%        |
| 9     | `ground`      | `colors[36]` → `groundColor`| 100%        |
| 10    | `eyes`        | `colors[36]` → `eyesColor`  | 100%        |

> Wings and legs intentionally reuse `bodyColor` to keep the silhouette visually coherent.

### Trait `uint256` bit layout

18 trait fields × 1 byte each = 18 bytes packed into a single `uint256`:

```text
 byte: 0  1  2  3  4  5  6  7  8  9  10 11 12 13 14 15 16 17  …  31
       bg body bC horn hC acc aC wings hair hC tail tC lF  lB  ground gC eyes eC  unused
```

| Byte | Field             | Range          |
| ---- | ----------------- | -------------- |
| 0    | `backGroundColor` | `0..6`         |
| 1    | `body`            | `0..bodyCount` |
| 2    | `bodyColor`       | `0..36`        |
| 3    | `horn`            | `0..hornCount` |
| 4    | `hornColor`       | `0..36`        |
| …    | … (15 more)       | …              |

Encoding/decoding is performed by `PokpegMetadataLibrary.encode/decode` so a Pokpeg costs **one storage slot**.

### `generateSvg` loop (simplified)

```solidity
function generate(uint256 seed) public view returns (string memory svg) {
    PokpegMetadata memory m = PokpegMetadataLibrary.decode(seed);

    svg = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' shape-rendering='crispEdges'>";

    // background
    svg = string.concat(svg, _solidRect(backgroundColors[m.backGroundColor]));

    // 10 layers in painter's order
    svg = _appendLayer(svg, _bodyRects[m.body],        colors[m.bodyColor]);
    svg = _appendLayer(svg, _hornRects[m.horn],        colors[m.hornColor]);
    svg = _appendLayer(svg, _accRects[m.accessories],  colors[m.accessoriesColor]);
    svg = _appendLayer(svg, _wingsRects[m.wings],      colors[m.bodyColor]);
    svg = _appendLayer(svg, _hairRects[m.hair],        colors[m.hairColor]);
    svg = _appendLayer(svg, _tailRects[m.tail],        colors[m.tailColor]);
    svg = _appendLayer(svg, _legsFRects[m.legsFront],  colors[m.bodyColor]);
    svg = _appendLayer(svg, _legsBRects[m.legsBack],   colors[m.bodyColor]);
    svg = _appendLayer(svg, _groundRects[m.ground],    colors[m.groundColor]);
    svg = _appendLayer(svg, _eyesRects[m.eyes],        colors[m.eyesColor]);

    return string.concat(svg, "</svg>");
}

function _appendLayer(string memory svg, Rect[] storage rects, string memory color)
    internal view returns (string memory)
{
    for (uint i; i < rects.length; ++i) {
        svg = string.concat(svg, SvgRects.toRect(rects[i], color)); // "<rect x=.. y=.. width=.. height=.. fill=#xxxxxx/>"
    }
    return svg;
}
```

### Example flow

```text
seed (uint256) =
  0x...  --decode-->  PokpegMetadata{
                         backGroundColor: 2,
                         body: 4, bodyColor: 17,
                         horn: 0,                    // 80% chance horn was skipped
                         eyes: 3, eyesColor: 0,
                         …
                      }
  --generate(seed)--> "<svg viewBox='0 0 24 24'>
                         <rect x='0' y='0' width='24' height='24' fill='#a9b6d2'/>
                         <rect x='6' y='10' width='12' height='8' fill='#d77bba'/>
                         <rect x='8' y='12' width='2'  height='2' fill='#37946e'/>
                         …
                      </svg>"
```

Everything above runs inside `view` calls — there is no off-chain renderer in the loop.

## 🎲 Randomness Model

`PokpegHook` implements `IRandomSeedProvider`. All mints fetch entropy via:

```solidity
function randomSeed() external view returns (uint256) { return _seed; }
```

The seed is re-stirred inside `afterSwap`:

```solidity
_seed = uint256(keccak256(abi.encodePacked(
    ++count,
    _seed,
    block.timestamp,
    block.prevrandao,
    block.number
)));
```

**Properties**

- Seed evolves with the live swap stream — to predict mint output, an attacker must predict (and own) the next `n` swaps in the same block.
- No external oracle, no fee, no callback latency.
- `block.prevrandao` (post-Merge RANDAO) makes single-validator manipulation costly.
- Honest caveat: a validator that controls block ordering inside their own block still has limited but non-zero influence — see *Security Notes*.

## 💱 ERC20 ↔ NFT Synchronization

`PokpegToken` overrides `_afterTokenTransfer(from, to, value)` and dispatches by transfer type. With `UNIT_PER_POKPEG = 1e18`, every whole token is backed by exactly one Pokpeg NFT.

| Path             | Behavior                                                                 |
| ---------------- | ------------------------------------------------------------------------ |
| `pool → user`    | Buy: subject to `maxBuy()`, mint `value / 1e18` new Pokpegs to receiver  |
| `user → user`    | Move: transfer up to `min(senderPokpegs, value/1e18)` existing IDs; burn the remainder |
| `user → pool`    | Sell: burn `value / 1e18` Pokpegs from sender                            |
| `user → 0x0`     | Direct burn: burn `value / 1e18` Pokpegs                                 |

**Fair launch — `maxBuy()`**

```text
elapsed   = block.timestamp - startTime
maxBuy(t) = initialSupply * (1% + 0.01% * elapsed)   // capped at initialSupply
```

So at `t = 0` a single buy is capped at 1% of supply, and the cap relaxes by 0.01% per second until it covers the whole supply. Combined with `onlyHook`-gated `start()`, the very first trade can only happen *after* a real V4 liquidity add.

## 📦 Contract Layout

| File                                       | Responsibility                                                     | Key functions                                                                 |
| ------------------------------------------ | ------------------------------------------------------------------ | ----------------------------------------------------------------------------- |
| `contracts/pokpegs_hook/PokpegHook.sol`    | V4 Hook + random seed + SVG renderer                               | `afterAddLiquidity`, `afterSwap`, `randomSeed`, `generate`                    |
| `contracts/pokpegs_hook/HookFactory.sol`   | Deploys the hook with the correct address-flag prefix              | `deploy`                                                                      |
| `contracts/token/PokpegToken.sol`          | Solady ERC20 + balance↔NFT sync + `maxBuy` fair launch             | `start`, `transfer`, `_afterTokenTransfer`, `maxBuy`                          |
| `contracts/token/IStartableToken.sol`      | Interface gating activation to the hook                            | `start`                                                                       |
| `contracts/pokpegs/Pokpeg.sol`             | Holder list, owner list, random trait sampling                     | `_mintPokpeg`, `_burnPokpeg`, `_transferPokpeg`, `_nextPokpeg`, `OwnerPokpegsPage` |
| `contracts/svg_generation/PokpegMetadata.sol` | 18-trait `uint256` codec                                        | `encode`, `decode`                                                            |
| `contracts/svg_generation/SvgRects.sol`    | `Rect{x,y,w,h}` → `<rect …/>` string                               | `toRect`                                                                      |
| `contracts/svg_generation/IImageParams.sol`| Aggregated counts (per-layer template count + palette sizes)       | `getImageParams`                                                              |
| `contracts/library/IRandomSeedProvider.sol`| Random-source interface                                            | `randomSeed`                                                                  |
| `contracts/library/Ownable.sol` / `OwnableBase.sol` | Minimal owner pattern                                     | `onlyOwner`, `transferOwnership`                                              |
| `contracts/library/StringConverter.sol`    | uint→string helpers used inside the SVG builder                    | `toString`                                                                    |

## 🚀 Quick Start

> Replace placeholders with your tooling of choice.

```bash
# 1. install
git clone https://github.com/<you>/pokpeg.git
cd pokpeg
npm install        # or pnpm / yarn
forge install      # if you use Foundry

# 2. compile
npx hardhat compile
# or
forge build

# 3. deploy hook + token (template — adjust to your chain & PoolManager address)
npx hardhat run scripts/deploy-hook.ts   --network <net>
npx hardhat run scripts/deploy-token.ts  --network <net>

# 4. upload trait assets (Rect[] for body / hair / eyes / …)
npx hardhat run scripts/upload-traits.ts --network <net>

# 5. create the Uniswap V4 pool with PokpegHook attached, add initial liquidity
#    -> first afterAddLiquidity call activates token.start()

# 6. swap pokPEG in / out — Pokpegs are minted / burned automatically
```

## 🛡 Security Notes & Limitations

- **Validator influence on randomness** — `block.prevrandao` raises the bar but a validator that builds the block can still bias `block.timestamp` / ordering within their own block. Treat mint outcomes as *fair under normal conditions*, not *VRF-grade*.
- **Owner-uploaded traits** — `Rect[]` for each layer is loaded by the project owner. Until ownership is renounced, the owner can replace future templates (existing seeds keep pointing at the same template ID, so already-minted Pokpegs render the same image as before *only as long as that ID isn't overwritten*).
- **Unbounded SVG cost** — gas for `tokenURI`/`generate` grows linearly with the number of `<rect>` per chosen template. Keep per-layer rect counts modest.
- **Strict balance-NFT pairing** — fractional balances (`balance % 1e18 != 0`) carry no NFT; recipients of dust get fewer NFTs than face value.
- **No ERC-721 standard surface** — Pokpegs are first-class on-chain objects keyed by `pokpegId`; they are *not* exposed through the standard ERC-721 interface, so wallets/marketplaces that don't integrate `Pokpeg`/`PokpegToken` directly will not see them as classic NFTs.
- **No royalty / no DAO** — the contracts intentionally ship without royalty enforcement or governance.

## 🤝 Contributing

PRs are welcome. Please:

1. Open an issue describing the change.
2. Add Foundry tests for any logic touching `Pokpeg`, `PokpegToken` or `PokpegHook`.
3. Keep storage layout backwards compatible for already-deployed instances.

## 📜 License

[MIT](./LICENSE)

## 🔗 Links

- Uniswap V4 — <https://github.com/Uniswap/v4-core>
- Solady ERC20 — <https://github.com/Vectorized/solady>

## Why fully on-chain matters

NFTs whose images live on a centralized server or a pinning service are only as permanent as someone's monthly invoice. Pokpeg encodes its art *as code and storage* on the same chain that owns it: as long as the chain runs, every Pokpeg can be re-rendered, byte-for-byte, by anyone reading the contract. **The token, the art, and the randomness all live in the same place — and stay there.**
