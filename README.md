# YuzuUSD — Lost Key Recovery Workspace

Source mirror of the deployed `StakedYuzuUSDV2` (Plasma chain) plus the V3 recovery patch and a forked-mainnet simulation.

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

## Layout

```
src/
  StakedYuzuUSDV2.sol        # mirror of deployed implementation
  StakedYuzuUSDV3.sol        # one-shot recovery patch
  StakedYuzuUSD.sol
  interfaces/
script/
  SimulateRecovery.s.sol     # fork simulation: deploy V3, upgrade, recover, assert
scripts/
  get-proxy-admin.ts         # read EIP-1967 slots + owners
```

## Setup

```bash
bun install
forge install   # forge-std already vendored under lib/
forge build
```

Requires Foundry ≥1.2 and Bun.

## Commands

```bash
# Read proxy / admin / owner state from Plasma RPC
bun run proxy:info

# Build Solidity
bun run build

# Forked-mainnet recovery simulation (deploy V3, upgrade, recover, assert)
bun run simulate:recovery
# equivalent:
forge script script/SimulateRecovery.s.sol:SimulateRecovery --fork-url https://rpc.plasma.to -vv
```

## How recovery works

`StakedYuzuUSDV3` adds one function:

```solidity
function recoverLostHolder() external onlyOwner returns (uint256 amount) {
    amount = balanceOf(LOST_HOLDER);
    require(amount > 0, "nothing to recover");
    _update(LOST_HOLDER, RECOVERY_TO, amount);
    emit LostHolderRecovered(LOST_HOLDER, RECOVERY_TO, amount);
}
```

`LOST_HOLDER` and `RECOVERY_TO` are hardcoded as `constant`s — no admin discretion, no parameters. `_update(from, to, amount)` is the OZ ERC20 internal that moves balances between two non-zero addresses, leaving `totalSupply` unchanged.

## Execution sequence (atomic batch)

| #   | From             | To         | Call                                                                      |
| --- | ---------------- | ---------- | ------------------------------------------------------------------------- |
| 1   | ProxyAdmin owner | ProxyAdmin | `upgradeAndCall(proxy, V3_impl, "")`                                      |
| 2   | Impl owner       | Proxy      | `recoverLostHolder()`                                                     |
| 3   | ProxyAdmin owner | ProxyAdmin | `upgradeAndCall(proxy, V4_impl, "")` (V4 = V2 bytecode, recovery removed) |

All three must land in one tx batch. V3 is reachable for the duration of one tx.

## ERC4626 invariants

`totalAssets()` is unaffected:

- `super.totalAssets()` — proxy's underlying balance, untouched
- `totalPendingOrderValue` — no `Order` modified
- `_undistributedAssets()` — pure function of distribution timestamps, untouched

`totalSupply()` is unaffected: `_update(from, to, amount)` with both non-zero is a transfer, not mint/burn.

→ `pricePerShare = totalAssets() / totalSupply()` is identical before and after. No other holder is affected.

## Storage layout

V3 inherits V2 with **zero new state slots**. V4 is a clean redeploy of V2 bytecode — no `__gap` adjustment, no deprecated slots to reserve.

## Pre-flight checks

Before broadcasting:

1. `bun run proxy:info` — confirm proxy admin owner and impl owner haven't changed
2. Verify `balanceOf(LOST_HOLDER)` matches expected
3. Scan `InitiatedRedeem(address,address,address,uint256,uint256,uint256,uint256)` events for `_owner == LOST_HOLDER`. If any pending orders exist, the recovery does not redirect them — `order.receiver` is fixed at order creation. Either wait for them to finalize or extend V3 to redirect order receivers.
4. `bun run simulate:recovery` — confirm sim still passes against current chain state

## Simulation asserts

- `balanceOf(LOST)` → 0
- `balanceOf(RECOVERY)` += migrated amount
- `totalSupply` unchanged
- proxy implementation slot points at V3 after step 1
- second `recoverLostHolder()` call reverts (`nothing to recover`)
