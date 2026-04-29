// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script, console2 as console} from "forge-std/Script.sol";
import {StakedYuzuUSDV3} from "../src/StakedYuzuUSDV3.sol";

interface IProxyAdmin {
    function owner() external view returns (address);
    function upgradeAndCall(address proxy, address impl, bytes calldata data) external payable;
}

interface IProxy {
    function owner() external view returns (address);
    function balanceOf(address) external view returns (uint256);
    function totalSupply() external view returns (uint256);
}

/// @notice Forks Plasma mainnet, deploys V3, upgrades the proxy, runs recoverLostHolder(),
///         and asserts before/after balances.
contract SimulateRecovery is Script {
    address constant PROXY        = 0xC8A8DF9B210243c55D31c73090F06787aD0A1Bf6;
    address constant PROXY_ADMIN  = 0x7392751A860A51694231C7A0B4A9c853f8169Cf0;
    address constant ADMIN_OWNER  = 0xa2a9700407934e913C840556B3D29F19cf6f203d; // calls ProxyAdmin
    address constant IMPL_OWNER   = 0xcEaFF57fBcD0e8F095c5c1125DD09b93FC5bBF82; // calls proxy.recoverLostHolder()
    address constant LOST_HOLDER  = 0x0CDdd7515586550f16DeC1732e0386109E1859E8;
    address constant RECOVERY_TO  = 0x18fAD85e17a364395a2b2439e5011d5Fca7CeD0B;

    function run() external {
        // ---------- BEFORE ----------
        uint256 lostBefore = IProxy(PROXY).balanceOf(LOST_HOLDER);
        uint256 newBefore  = IProxy(PROXY).balanceOf(RECOVERY_TO);
        uint256 supplyBefore = IProxy(PROXY).totalSupply();

        console.log("--- BEFORE ---");
        console.log("LOST   balance:", lostBefore);
        console.log("NEW    balance:", newBefore);
        console.log("totalSupply   :", supplyBefore);
        require(lostBefore > 0, "lost wallet has 0 shares; nothing to simulate");

        // ---------- DEPLOY V3 ----------
        // Deploy from a throwaway funded address; gas is free on the fork.
        vm.startBroadcast();
        StakedYuzuUSDV3 v3 = new StakedYuzuUSDV3();
        vm.stopBroadcast();
        console.log("V3 implementation deployed at:", address(v3));

        require(v3.LOST_HOLDER() == LOST_HOLDER, "V3 LOST_HOLDER mismatch");
        require(v3.RECOVERY_TO() == RECOVERY_TO, "V3 RECOVERY_TO mismatch");

        // ---------- UPGRADE ----------
        // Sanity check ProxyAdmin owner matches
        address adminOwnerOnchain = IProxyAdmin(PROXY_ADMIN).owner();
        require(adminOwnerOnchain == ADMIN_OWNER, "ADMIN_OWNER stale; rerun get-proxy-admin");

        vm.deal(ADMIN_OWNER, 1 ether);
        vm.prank(ADMIN_OWNER);
        IProxyAdmin(PROXY_ADMIN).upgradeAndCall(PROXY, address(v3), "");
        console.log("Upgrade tx executed by ADMIN_OWNER");

        // ---------- VERIFY UPGRADE ----------
        bytes32 IMPL_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
        bytes32 raw = vm.load(PROXY, IMPL_SLOT);
        address newImpl = address(uint160(uint256(raw)));
        console.log("Proxy now points at impl:", newImpl);
        require(newImpl == address(v3), "upgrade did not take effect");

        // ---------- CALL RECOVERY ----------
        address ownerOnchain = IProxy(PROXY).owner();
        require(ownerOnchain == IMPL_OWNER, "IMPL_OWNER stale; rerun get-proxy-admin");

        vm.deal(IMPL_OWNER, 1 ether);
        vm.prank(IMPL_OWNER);
        uint256 moved = StakedYuzuUSDV3(PROXY).recoverLostHolder();
        console.log("recoverLostHolder() moved:", moved);

        // ---------- AFTER ----------
        uint256 lostAfter = IProxy(PROXY).balanceOf(LOST_HOLDER);
        uint256 newAfter  = IProxy(PROXY).balanceOf(RECOVERY_TO);
        uint256 supplyAfter = IProxy(PROXY).totalSupply();

        console.log("--- AFTER ---");
        console.log("LOST   balance:", lostAfter);
        console.log("NEW    balance:", newAfter);
        console.log("totalSupply   :", supplyAfter);

        // ---------- INVARIANTS ----------
        require(moved == lostBefore, "moved != lostBefore");
        require(lostAfter == 0, "lost wallet not drained");
        require(newAfter == newBefore + lostBefore, "recovery wallet credit mismatch");
        require(supplyAfter == supplyBefore, "totalSupply changed (must not)");

        // Ensure double-call reverts (lost balance now 0 -> "nothing to recover")
        vm.prank(IMPL_OWNER);
        try StakedYuzuUSDV3(PROXY).recoverLostHolder() {
            revert("second call should have reverted");
        } catch {
            console.log("Second call correctly reverts (zero balance)");
        }

        console.log("\n[OK] Simulation passed: balances migrated, supply unchanged, idempotent.");
    }
}
