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
doc/
  lost-key-recovery.md       # full plan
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

The simulation asserts:

- `balanceOf(LOST)` → 0
- `balanceOf(RECOVERY)` += migrated amount
- `totalSupply` unchanged
- second `recoverLostHolder()` call reverts

## See also

- `doc/lost-key-recovery.md` — full execution plan, governance steps, edge cases
