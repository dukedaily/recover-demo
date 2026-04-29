// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {StakedYuzuUSDV2} from "./StakedYuzuUSDV2.sol";

/// @title StakedYuzuUSDV3
/// @notice One-shot, hardcoded recovery for a deployer-held wallet whose key was lost.
/// @dev    After recovery executes, redeploy V2 (or a V4 stripped of this function) and upgrade
///         again, leaving the recovery function unreachable in the live implementation.
contract StakedYuzuUSDV3 is StakedYuzuUSDV2 {
    // example addresses, not the actual ones
    address public constant LOST_HOLDER =
        0x0CDdd7515586550f16DeC1732e0386109E1859E8;
    address public constant RECOVERY_TO =
        0x18fAD85e17a364395a2b2439e5011d5Fca7CeD0B;

    event LostHolderRecovered(
        address indexed from,
        address indexed to,
        uint256 shares
    );

    function recoverLostHolder() external onlyOwner returns (uint256 amount) {
        amount = balanceOf(LOST_HOLDER);
        require(amount > 0, "nothing to recover");
        _update(LOST_HOLDER, RECOVERY_TO, amount);
        emit LostHolderRecovered(LOST_HOLDER, RECOVERY_TO, amount);
    }
}
