# StakedYuzuUSDV2 — Lost Key Recovery Plan

**Proxy:** `0xC8A8DF9B210243c55D31c73090F06787aD0A1Bf6` (Plasma, chainid 9745)
**Implementation (V2):** `0x926b292F3B0Fa2AF6e6561C2bCa28f0625130EC8`
**ProxyAdmin:** `0x7392751A860A51694231C7A0B4A9c853f8169Cf0`
**ProxyAdmin owner (upgrader):** `0xa2a9700407934e913C840556B3D29F19cf6f203d`
**Impl owner (recovery caller):** `0xcEaFF57fBcD0e8F095c5c1125DD09b93FC5bBF82`
**Lost wallet:** `0x0CDdd7515586550f16DeC1732e0386109E1859E8`
**Recovery target:** `0x18fAD85e17a364395a2b2439e5011d5Fca7CeD0B`
**Lost balance (simulated):** 16,451,441.727 sYuzuUSD (~46% of supply)

**Goal:** Move shares from lost wallet → new wallet **without destroying community trust.**

---

## Step 0 — Exhaust key recovery first (1 week minimum)

Before touching the contract, verify the key is truly lost:

- All seed phrase backups (paper, metal, vaults)
- Hardware wallet recovery (Ledger/Trezor seed → re-derive)
- MetaMask vault JSON (`Local Storage` of the browser profile, even old machines)
- iCloud Keychain / Google Password Manager exports
- Old laptops, phones, encrypted drives
- Exchange withdrawal history (sometimes the wallet was an exchange address)

Most "lost keys" are recoverable. Skipping this step is the most common avoidable mistake.

---

## Step 1 — Pre-flight checks

Run on Plasma RPC against the proxy:

| Check                  | Call                                                                                          | Why                                                                |
| ---------------------- | --------------------------------------------------------------------------------------------- | ------------------------------------------------------------------ |
| Owner is your live key | `owner()`                                                                                     | Confirm upgrade authority                                          |
| Proxy admin slot       | `eth_getStorageAt(proxy, 0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103)` | Identify Transparent vs UUPS, who can upgrade                      |
| Lost wallet balance    | `balanceOf(LOST)`                                                                             | Exact share count to migrate                                       |
| Pending orders         | scan `InitiatedRedeem` events filtered by `_owner=LOST` or `receiver=LOST`                    | Orders carry fixed `receiver`; need separate handling if any exist |
| Holder count           | scan `Transfer` events                                                                        | Inform community impact                                            |

If any pending orders point at the lost address: cancel/redirect them first (see Step 4).

---

## Step 2 — Choose the right pattern: hardcoded one-shot, not generic

**Do NOT** ship a generic `adminMigrate(from, to, amount)`. Holders, integrators, and auditors will read it as a permanent backdoor.

**DO** ship a hardcoded, one-shot, time-locked recovery — then remove it.

### V3 implementation (hardcoded recovery, flagless)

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

**Why no `recovered` flag:** V4 ships in the same batch / immediately after V3, removing the function entirely. The "second-call" risk window is minutes. After recovery, `balanceOf(LOST_HOLDER) == 0` so the `nothing to recover` guard makes a re-call revert anyway.

### V4 implementation (removes the recovery function)

Identical to V2 — redeploy V2 bytecode as the new implementation and upgrade again. No storage reservation needed since V3 added zero new state slots.

**Critical:** V3 and V4 upgrades must be queued together and executed atomically (multisig batch or back-to-back txs). Public guarantee: the V3 implementation is reachable for the duration of one tx.

---

## Step 3 — Governance + timelock execution

The order matters. Don't skip steps.

1. **Forum post (Day 0)** — public disclosure with:
   - Lost address + proof of ownership: deployment tx, original funding tx, optional EIP-191 signature from a backup if any partial access exists
   - Amount + percentage of supply
   - Recovery target address
   - Full V3 + V4 source diff (link to this repo)
   - Timelock duration (recommend **14 days**)
   - Comment window for objections
2. **Third-party attestation (Day 1–3)** — one of:
   - A known auditor confirming the diff does only what it claims
   - A respected community member / multisig signer co-signing the proposal
   - Both is better
3. **Queue upgrade batch in timelock (Day 3)** — if no Timelock controller is proxy admin owner, **deploy one and transfer ownership of `0x7392751A860A51694231C7A0B4A9c853f8169Cf0` to it first**. Queue all three actions as one batch:
   - `ProxyAdmin.upgradeAndCall(proxy, V3_impl, "")` — from `0xa2a9...203d`
   - `proxy.recoverLostHolder()` — from `0xcEaF...BF82`
   - `ProxyAdmin.upgradeAndCall(proxy, V4_impl, "")` — from `0xa2a9...203d`
4. **Wait the full delay (Day 3–17)** — do not shorten under any circumstance, even if community is silent.
5. **Execute the batch atomically (Day 17)** — single multisig tx; all three actions land in one block. Post hash + `Transfer` event + post-state proof.
6. **Post-mortem (Day 18)** — summary thread with the tx hash, before/after balances, V4 verification link, confirmation that the V3 implementation is no longer the active one.

---

## Step 4 — Edge cases to handle

| Case                                                        | Action                                                                                                                      |
| ----------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| Lost wallet has pending redeem orders                       | Add `recoverPendingOrder(orderId)` to V3, hardcoded to LOST_HOLDER's order ids; redirects `order.receiver` to `RECOVERY_TO` |
| Lost wallet has outstanding allowances/permits              | Irrelevant — moving the balance invalidates them functionally                                                               |
| Lost wallet is an integration                               | Call `setIntegration` to clear it after recovery                                                                            |
| Lost wallet appears in off-chain systems (snapshot, points) | Coordinate with those systems separately                                                                                    |

---

## Step 5 — What to avoid

- **Generic `adminMigrate(from,to,amount)`** — reads as a rug
- **Skipping the timelock** — even a 24h delay reads as "I'm in a hurry to take tokens"
- **Doing it quietly** — on-chain is forever; "we did it but didn't announce" is worse than announcing
- **Reusing the lost address for anything afterwards** — burn it from your records
- **Shortening the timelock if no objections appear** — silence ≠ consent

---

## Step 5b — Fork simulation (already done)

Run before any mainnet action to confirm nothing has drifted:

```bash
forge script script/SimulateRecovery.s.sol:SimulateRecovery \
  --fork-url https://rpc.plasma.to -vv
```

Asserts: lost balance → 0, recovery balance += migrated amount, `totalSupply` unchanged, second call reverts.

Latest run: 16,451,441.727 shares migrated, supply unchanged at 35,832,367.336.

---

## Step 6 — Honest alternative: eat the loss

10% (or here: ~46%) of supply is significant. The trust premium that lets the protocol exist at all may still be worth more than the recovered tokens. Quantify both before committing.

If you do nothing, the shares sit dead forever — economically equivalent to a permanent burn that slightly increases every other holder's claim. This is not the worst outcome.

---

## Communication template (forum post skeleton)

```
Title: [Proposal] One-time recovery of lost deployer-held sYuzuUSD shares

Summary: I, the deployer and ~10% holder of sYuzuUSD, lost the private
key to wallet 0xLOST on [date]. I propose a hardcoded, one-shot,
timelocked upgrade to migrate those exact shares to 0xNEW, followed by
an immediate second upgrade that removes the recovery function.

Proof of ownership: [deployment tx, funding tx, ...]
Amount: [X shares = Y% of supply]
Recovery target: 0xNEW
Code: [link to V3.sol and V4.sol diff]
Timelock: 14 days from queue
Attestation: [auditor / multisig signer]

Objections welcome below. If material objections arise, the upgrade
will not proceed and I will accept the loss.
```

---

## TL;DR

1. Try hard to find the key first.
2. If truly lost: hardcoded flagless V3 + immediate V4 removal, atomically batched, behind a 14-day public timelock, with attestation.
3. Never ship a generic admin-migrate function.
4. V3 and V4 must execute in the same batch — V3's reachability window is one tx.
5. Be willing to walk away and eat the loss if community pushes back.
