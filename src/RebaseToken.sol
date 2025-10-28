// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {IRebaseToken} from "./interfaces/IRebaseToken.sol";

/**
 * @title RebaseToken
 * @author Anton
 * @notice This is a cross-chain rebase token that incentivises users to deposit into a vault
 * @notice The intereset rate in the smart contract can only decrease
 * @notice Each user will have their own interest rate that it the global interest rate of the contract
 */
contract RebaseToken is ERC20, Ownable, AccessControl, IRebaseToken {
    error RebaseToken__InterestRateCanOnlyDecrease();

    uint256 private constant PRECISION_FACTOR = 1e18;
    bytes32 private constant MINT_AND_BURN_ROLE =
        keccak256(bytes("MINT_AND_BURN_ROLE"));

    uint256 private s_interestRate = (5 * PRECISION_FACTOR) / 1e8;
    mapping(address => uint256) private s_userInterestRate;
    mapping(address => uint256) private s_userLastUpdatedTimestamp;

    event InterestRate_Set(uint256 newInterestRate);

    constructor() ERC20("Rebase Token", "RBT") Ownable(msg.sender) {}

    /**
     * @notice Method for granting mint and burn role to an account
     * @param _account The account to be granted the mint and burn role
     *
     */
    function grantMintAndBurnRole(address _account) external onlyOwner {
        _grantRole(MINT_AND_BURN_ROLE, _account);
    }

    /**
     * @notice Set the interest rate in the contract
     * @param _newInterestRate The new interest rate of the contract
     * @notice Intereset rate cal only decrease
     */
    function setInterestRate(uint256 _newInterestRate) external onlyOwner {
        if (_newInterestRate >= s_interestRate) {
            revert RebaseToken__InterestRateCanOnlyDecrease();
        }

        s_interestRate = _newInterestRate;
        emit InterestRate_Set(s_interestRate);
    }

    /**
     * @notice Mint the user tokens when they deposit in the vault
     * @param _to The user to mint tokens to
     * @param _amount The amount of tokens to mint
     * @notice Intereset rate cal only decrease
     */
    function mint(
        address _to,
        uint256 _amount,
        uint256 _userInterestRate
    ) external onlyRole(MINT_AND_BURN_ROLE) {
        _mintAccruedInterest(_to);
        s_userInterestRate[_to] = _userInterestRate;
        _mint(_to, _amount);
    }

    function burn(
        address _from,
        uint256 _amount
    ) external onlyRole(MINT_AND_BURN_ROLE) {
        if (_amount == type(uint256).max) {
            _amount = balanceOf(_from);
        }

        _mintAccruedInterest(_from);
        _burn(_from, _amount);
    }

    /**
     * @notice Calculat the balance of the user including any interest accumulated since the last update
     */
    function balanceOf(
        address _user
    ) public view override(ERC20, IRebaseToken) returns (uint256) {
        //get the current principal balance of the user plus the accumulated interest since the last update (mint)
        return
            (super.balanceOf(_user) *
                _calculateUserAccumulatedInterestSinceLastUpdated(_user)) /
            PRECISION_FACTOR;
    }

    /**
     * @notice Transfer tokens from one user to another
     * @param _recipient The user to transfer the tokens to
     * @param _amount The amount of tokens to transfer
     * @return True if the transfer was successful
     */
    function transfer(
        address _recipient,
        uint256 _amount
    ) public override returns (bool) {
        _mintAccruedInterest(msg.sender);
        _mintAccruedInterest(_recipient);

        if (_amount == type(uint256).max) {
            _amount = balanceOf(msg.sender);
        }

        if (balanceOf(_recipient) == 0) {
            s_userInterestRate[_recipient] = s_userInterestRate[msg.sender];
        }

        return super.transfer(_recipient, _amount);
    }

    /**
     * @notice Transfer tokens from one user to another
     * @param _sender The user to transfer the tokens from
     * @param _recipient The user to transfe the tokens to
     * @param _amount Amount of tokens to transfer
     * @return Returns true if the transfer was successfull
     */
    function transferFrom(
        address _sender,
        address _recipient,
        uint256 _amount
    ) public override returns (bool) {
        _mintAccruedInterest(_sender);
        _mintAccruedInterest(_recipient);

        if (_amount == type(uint256).max) {
            _amount = balanceOf(_sender);
        }

        if (balanceOf(_recipient) == 0) {
            s_userInterestRate[_recipient] = s_userInterestRate[_sender];
        }

        return super.transferFrom(_sender, _recipient, _amount);
    }

    function _mintAccruedInterest(address _user) internal {
        // find their current balance of rebase tokens
        uint256 previousPrinciplaBalance = super.balanceOf(_user);
        // calculate their current balance including any interest -> balanceOf
        uint256 currentBalance = balanceOf(_user);
        // calculate the number of tokens that need to be minted to the user
        uint256 balanceIncrease = currentBalance - previousPrinciplaBalance;
        // set the user's last updated timestamp
        s_userLastUpdatedTimestamp[_user] = block.timestamp;
        // call _mint to mint the tokens to the user
        _mint(_user, balanceIncrease);
    }

    /**
     * @notice Calculates the user's interest amount based on the deposited value since the last update and the interest rate
     * @param _user The user which accumulated interest we would like to calculate
     */
    function _calculateUserAccumulatedInterestSinceLastUpdated(
        address _user
    ) internal view returns (uint256 linearInterest) {
        //we need to calculate the inserest that has accumulated since the last update
        // 1. Calculate the time since the last update
        // 2. Calculate the amound of linear growth
        // deposit 10 tokens
        // interest rate 0.5 seoconds
        // time elapsed in 2 seconds
        // 10 + (10 * 0.5 * 2)
        uint256 timeElapsed = (block.timestamp -
            s_userLastUpdatedTimestamp[_user]);

        linearInterest =
            PRECISION_FACTOR +
            (s_userInterestRate[_user] * timeElapsed);
    }

    /**
     * @notice Returns the interest rate for the user
     * @param _user The user with interest rate we are looking for
     */
    function getUserInterestRate(address _user) public view returns (uint256) {
        return s_userInterestRate[_user];
    }

    /**
     * @notice The principla balance of the user, these are the tokens that are currently minted to the user without any interest that has accrued since the last time the user interacted with the protocol
     * @param _user The user with the principal balance we are looking for
     */
    function getPrincipalBalanceOf(
        address _user
    ) public view returns (uint256) {
        return super.balanceOf(_user);
    }

    /**
     * @notice Gets the interest rate of the user that is currently set for the contract
     * @return The interest rate of the user
     *
     */
    function getInterestRate() external view returns (uint256) {
        return s_interestRate;
    }
}
