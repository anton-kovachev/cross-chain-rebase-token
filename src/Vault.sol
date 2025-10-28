// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IRebaseToken} from "./interfaces/IRebaseToken.sol";

contract Vault {
    error Vault_RedeemFailed();
    // we need to pass that token to the ctor
    // create deposit function that mints tokens to the user
    // create a redeem funtion that burns tokens from the user and sends the user ETH
    // create a way to add rewards to the vault
    IRebaseToken private i_rebaseToken;

    event Deposit(address indexed user, uint256 amount);
    event Redeem(address indexed user, uint256 amount);

    constructor(IRebaseToken _rebaseToken) {
        i_rebaseToken = _rebaseToken;
    }

    function getRebaseTokenAddress() external view returns (address) {
        return address(i_rebaseToken);
    }

    /**
     * @notice Allow users to deposit ETH and mint rebased tokens in return
     */
    function deposit() external payable {
        // 1. we need to use the amount of ETH the user has sent to mint tokens to the user

        i_rebaseToken.mint(
            msg.sender,
            msg.value,
            i_rebaseToken.getInterestRate()
        );
        emit Deposit(msg.sender, msg.value);
    }

    /**
     * @notice Allow users to burn the rebased tokens and redeem eth
     * @param _amount The amount of ETH to redeem
     */
    function redeem(uint256 _amount) external {
        // 1. burn the tokens from the user
        if (_amount == type(uint256).max) {
            _amount = i_rebaseToken.balanceOf(msg.sender);
        }

        i_rebaseToken.burn(msg.sender, _amount);
        // 2. send the user eth
        (bool success, ) = payable(msg.sender).call{value: _amount}("");

        if (!success) {
            revert Vault_RedeemFailed();
        }

        emit Redeem(msg.sender, _amount);
    }

    receive() external payable {}
}
