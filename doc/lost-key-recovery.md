# StakedYuzuUSDV2 — Lost Key Recovery (Technical)

## Addresses (Plasma, chainid 9745)

| Role                         | Address                                      |
| ---------------------------- | -------------------------------------------- |
| Proxy                        | `0xC8A8DF9B210243c55D31c73090F06787aD0A1Bf6` |
| Implementation (V2)          | `0x926b292F3B0Fa2AF6e6561C2bCa28f0625130EC8` |
| ProxyAdmin                   | `0x7392751A860A51694231C7A0B4A9c853f8169Cf0` |
| ProxyAdmin owner (upgrader)  | `0xa2a9700407934e913C840556B3D29F19cf6f203d` |
| Impl owner (recovery caller) | `0xcEaFF57fBcD0e8F095c5c1125DD09b93FC5bBF82` |
| Lost wallet                  | `Old Wallet`                                 |
| Recovery target              | `New Wallet`                                 |

Proxy type: TransparentUpgradeableProxy (EIP-1967 admin slot is non-zero, points at a `ProxyAdmin` contract).

---

## Pre-flight checks

| Check                                | How                                                                                                  | Why                                                            |
| ------------------------------------ | ---------------------------------------------------------------------------------------------------- | -------------------------------------------------------------- |
| ProxyAdmin owner unchanged           | `bun run proxy:info`                                                                                 | Confirms upgrader still controlled                             |
| Impl owner unchanged                 | same                                                                                                 | Confirms recovery caller still controlled                      |
| Lost balance                         | `cast call $PROXY "balanceOf(address)(uint256)" $LOST`                                               | Exact migration amount                                         |
| Pending redeem orders by lost wallet | scan `InitiatedRedeem(address,address,address,uint256,uint256,uint256,uint256)` for `_owner == LOST` | Orders carry fixed `receiver`; recovery does not redirect them |
| Lost wallet integration entry        | call `getIntegration(LOST)`                                                                          | Cosmetic; clear after recovery if non-zero                     |
| Implementation slot                  | `eth_getStorageAt(proxy, 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc)`        | Sanity check before/after upgrade                              |
| Admin slot                           | `eth_getStorageAt(proxy, 0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103)`        | Identifies Transparent vs UUPS path                            |

If any pending orders exist with `_owner == LOST` and `status == Pending`:

- Wait for them to finalize before recovery (clean), OR
- Extend V3 to add `recoverPendingOrder(uint256 orderId)` that redirects `order.receiver` to `RECOVERY_TO`.

---

## V3 implementation

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {StakedYuzuUSDV2} from "./StakedYuzuUSDV2.sol";

contract StakedYuzuUSDV3 is StakedYuzuUSDV2 {
    address public constant LOST_HOLDER = 0x0CDdd7515586550f16DeC1732e0386109E1859E8;
    address public constant RECOVERY_TO = 0x18fAD85e17a364395a2b2439e5011d5Fca7CeD0B;

    event LostHolderRecovered(address indexed from, address indexed to, uint256 shares);

    function recoverLostHolder() external onlyOwner returns (uint256 amount) {
        amount = balanceOf(LOST_HOLDER);
        require(amount > 0, "nothing to recover");
        _update(LOST_HOLDER, RECOVERY_TO, amount);
        emit LostHolderRecovered(LOST_HOLDER, RECOVERY_TO, amount);
    }
}
```

Design notes:

- `LOST_HOLDER` and `RECOVERY_TO` are `constant` — embedded in bytecode, no admin discretion.
- `_update(from, to, amount)` is OZ ERC20Upgradeable's internal balance mover; both addresses non-zero ⇒ pure transfer, no mint/burn.
- No `recovered` flag because V4 follows in the same atomic batch. After execution `balanceOf(LOST_HOLDER) == 0` so the `nothing to recover` guard makes a re-entry revert anyway.
- No new state slots ⇒ V4 = V2 bytecode redeploy with no `__gap` adjustment.

## V4 implementation

V4 is **identical to V2**. Deploy V2 sources as the new implementation. The recovery function exists only on V3 bytecode and is unreachable once the proxy is upgraded back.

---

## Execution sequence

All three actions in one atomic multisig batch:

| #   | From             | To         | Call                                 |
| --- | ---------------- | ---------- | ------------------------------------ |
| 1   | ProxyAdmin owner | ProxyAdmin | `upgradeAndCall(proxy, V3_impl, "")` |
| 2   | Impl owner       | Proxy      | `recoverLostHolder()`                |
| 3   | ProxyAdmin owner | ProxyAdmin | `upgradeAndCall(proxy, V4_impl, "")` |

Steps 1 and 3 are sent by the same address (ProxyAdmin owner). Step 2 is sent by the impl owner. If those are different EOAs, the batch must be executed by a contract (multisig / aggregator) that can route both senders, or split into a single block of consecutive txs guarded by mempool ordering.

---

## ERC4626 invariants

`pricePerShare = totalAssets() / totalSupply()` must be unchanged for non-affected holders.

**`totalAssets()` — unchanged:**

```solidity
function totalAssets() public view override returns (uint256) {
    return super.totalAssets() - totalPendingOrderValue - _undistributedAssets();
}
```

- `super.totalAssets()` — proxy's underlying ERC20 balance. Recovery does not move underlying.
- `totalPendingOrderValue` — sum of in-flight order assets. No `Order` modified.
- `_undistributedAssets()` — pure function of `lastDistributedAmount`, `lastDistributionTime`, `lastDistributionPeriod`, `block.timestamp`. None modified.

**`totalSupply()` — unchanged:** `_update(from, to, amount)` with both non-zero is a transfer; only mint (`from == 0`) or burn (`to == 0`) change supply.

→ `pricePerShare` is identical pre/post. Verified in simulation.

---

## Other invariants

| Invariant                                  | Status                                          |
| ------------------------------------------ | ----------------------------------------------- |
| Sum of balances == totalSupply             | Holds (transfer between two existing accounts)  |
| `Transfer(from, to, amount)` event emitted | Yes (via `_update`)                             |
| EIP-712 domain separator                   | Untouched                                       |
| Nonces                                     | Untouched                                       |
| `LOST_HOLDER` allowances                   | Stranded but harmless (no shares left to spend) |
| Reentrancy surface                         | None — `_update` is internal state-only         |
| Storage layout V2→V3                       | Compatible (V3 adds zero state slots)           |
| Storage layout V3→V4                       | Identical (V4 = V2)                             |

---

## Pending orders edge case

If `LOST_HOLDER` initiated redeem orders before the key was lost:

- Shares were burned at order creation.
- Underlying assets are escrowed via `totalPendingOrderValue` and `Order.assets`.
- `Order.receiver` is fixed at creation — it cannot be reassigned by the recovery function above.

If any such orders exist with `status == Pending`, extend V3:

```solidity
function recoverPendingOrder(uint256 orderId) external onlyOwner {
    Order storage o = orders[orderId];
    require(o.owner == LOST_HOLDER, "wrong owner");
    require(o.status == OrderStatus.Pending, "not pending");
    o.receiver = RECOVERY_TO;
}
```

Verify `Order` field offsets in `StakedYuzuUSD.sol` before adding.

---

## Forked-mainnet simulation

```bash
bun run simulate:recovery
# equivalent:
forge script script/SimulateRecovery.s.sol:SimulateRecovery --fork-url https://rpc.plasma.to -vv
```

Asserts:

- `balanceOf(LOST)` → 0
- `balanceOf(RECOVERY)` += migrated amount
- `totalSupply` unchanged
- proxy implementation slot points at V3 after step 1
- second `recoverLostHolder()` reverts on `nothing to recover`

Last simulated migration: 16,451,441.727 sYuzuUSD; supply 35,832,367.336 unchanged.

---

## Tenderly inputs

| Tx           | From                                         | To                                           | Function                                          |
| ------------ | -------------------------------------------- | -------------------------------------------- | ------------------------------------------------- |
| Upgrade → V3 | `0xa2a9700407934e913C840556B3D29F19cf6f203d` | `0x7392751A860A51694231C7A0B4A9c853f8169Cf0` | `upgradeAndCall(0xC8A8DF...A1Bf6, <V3 impl>, 0x)` |
| Recover      | `0xcEaFF57fBcD0e8F095c5c1125DD09b93FC5bBF82` | `0xC8A8DF9B210243c55D31c73090F06787aD0A1Bf6` | `recoverLostHolder()`                             |
| Upgrade → V4 | `0xa2a9700407934e913C840556B3D29F19cf6f203d` | `0x7392751A860A51694231C7A0B4A9c853f8169Cf0` | `upgradeAndCall(0xC8A8DF...A1Bf6, <V4 impl>, 0x)` |

Network: Plasma (chainId 9745).
