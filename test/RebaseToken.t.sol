// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IRebaseToken} from "./../src/interfaces/IRebaseToken.sol";
import {RebaseToken} from "./../src/RebaseToken.sol";
import {Vault} from "./../src/Vault.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";

contract RebaseTokenTest is Test {
    RebaseToken private rebaseToken;
    Vault private vault;

    address public OWNER = makeAddr("Owner");
    address public USER = makeAddr("User");

    function setUp() public {
        vm.startPrank(OWNER);
        rebaseToken = new RebaseToken();
        vault = new Vault(IRebaseToken(address(rebaseToken)));

        rebaseToken.grantMintAndBurnRole(address(vault));
        (bool success, ) = payable(address(vault)).call{value: 1 ether}("");
        vm.stopPrank();
    }

    function testDepositLinear(uint256 amount) public {
        amount = bound(amount, 1e4, type(uint96).max);
        vm.startPrank(USER);
        vm.deal(USER, amount);
        // 1. deposit
        vault.deposit{value: amount}();
        // 2. check our rebase token
        uint256 startBalance = rebaseToken.balanceOf(USER);
        assertEq(amount, startBalance);
        // 3. warp the time and check the balance again
        vm.warp(block.timestamp + 2 hours);
        uint256 middleBalance = rebaseToken.balanceOf(USER);
        assertGt(middleBalance, startBalance);
        // 4. warp the time again by the same amount and checck the balance again
        vm.warp(block.timestamp + 2 hours);
        uint256 endBalance = rebaseToken.balanceOf(USER);
        assertGt(endBalance, middleBalance);
        assertApproxEqAbs(
            endBalance - middleBalance,
            middleBalance - startBalance,
            1
        );
        vm.stopPrank();
    }

    function addRewardsToTheVault(uint256 rewardAmount) public {
        (bool success, ) = payable(address(vault)).call{value: rewardAmount}(
            ""
        );
    }

    function testRedeemStraightAway(uint256 amount) public {
        amount = bound(amount, 1e5, type(uint96).max);
        vm.startPrank(USER);
        vm.deal(USER, amount);
        vault.deposit{value: amount}();
        assertEq(amount, rebaseToken.balanceOf(USER));
        vault.redeem(type(uint256).max);
        assertEq(0, rebaseToken.balanceOf(USER));
        assertEq(amount, address(USER).balance);
        vm.stopPrank();
    }

    function testRedeemAfterTimePassed(
        uint256 depositAmount,
        uint256 time
    ) public {
        time = bound(time, 1000, type(uint96).max);
        depositAmount = bound(depositAmount, 1e5, type(uint96).max);
        vm.prank(USER);
        // 1. Deposit
        vm.deal(USER, depositAmount);
        vault.deposit{value: depositAmount}();

        //2. Check for balance increase
        vm.warp(block.timestamp + time);
        uint256 balanceAfterSomeTime = rebaseToken.balanceOf(USER);
        assertGt(balanceAfterSomeTime, depositAmount);

        vm.deal(OWNER, balanceAfterSomeTime - depositAmount);
        vm.prank(OWNER);
        addRewardsToTheVault(balanceAfterSomeTime - depositAmount);
        //3. Redeem
        vm.prank(USER);
        vault.redeem(type(uint256).max);
        uint256 ethBalance = address(USER).balance;

        assertApproxEqAbs(balanceAfterSomeTime, ethBalance, 1);
        assertGt(ethBalance, depositAmount);
        assertEq(0, rebaseToken.balanceOf(USER));
    }

    function testTransfer(uint256 amount, uint256 amountToSend) public {
        amount = bound(amountToSend, 1e5 + 1e5, type(uint96).max);
        amountToSend = bound(amountToSend, 1e5, amount - 1e5);

        // 1. deposit
        vm.deal(USER, amount);
        vm.prank(USER);
        vault.deposit{value: amount}();

        address user2 = makeAddr("user2");
        uint256 userBalance = rebaseToken.balanceOf(USER);
        uint256 user2Balance = rebaseToken.balanceOf(user2);

        assertEq(userBalance, amount);
        assertEq(user2Balance, 0);
        //owner reduces the interest rate
        vm.prank(OWNER);
        rebaseToken.setInterestRate(4e10);

        //2. Transfer
        vm.prank(USER);
        rebaseToken.transfer(user2, amountToSend);

        uint256 userBalanceAfterTransfer = rebaseToken.balanceOf(USER);
        uint256 user2BalanceAfterTranfer = rebaseToken.balanceOf(user2);

        assertEq(userBalance - amountToSend, userBalanceAfterTransfer);
        assertEq(amountToSend, user2BalanceAfterTranfer);

        //3. Check the user2 interest rate
        assertEq(rebaseToken.getUserInterestRate(USER), 5e10);
        assertEq(rebaseToken.getUserInterestRate(user2), 5e10);
    }

    function testCannotSetInterestRateIfNotAnOwner(
        uint256 newInterestRate
    ) public {
        vm.prank(USER);
        vm.expectRevert();
        rebaseToken.setInterestRate(newInterestRate);
    }

    function testCannotCallMintAndBurn() public {
        uint256 interestRate = rebaseToken.getInterestRate();
        vm.prank(USER);
        vm.expectPartialRevert(
            bytes4(IAccessControl.AccessControlUnauthorizedAccount.selector)
        );
        rebaseToken.mint(USER, 100, interestRate);
    }

    function testGetPrincipalAmount(uint256 depositAmount) public {
        depositAmount = bound(depositAmount, 1e5, type(uint96).max);

        vm.deal(USER, depositAmount);
        vm.prank(USER);
        vault.deposit{value: depositAmount}();

        assertEq(depositAmount, rebaseToken.getPrincipalBalanceOf(USER));

        vm.warp(block.timestamp + 10 hours);
        assertEq(depositAmount, rebaseToken.getPrincipalBalanceOf(USER));
    }

    function testGetRebaseTokenAddress() public {
        assertEq(address(rebaseToken), vault.getRebaseTokenAddress());
    }

    function testInterestRateCanOnlyDecrease(uint256 newInterestRate) public {
        uint256 initialInteresetRate = rebaseToken.getInterestRate();
        newInterestRate = bound(
            newInterestRate,
            rebaseToken.getInterestRate(),
            1e18
        );

        vm.prank(OWNER);
        vm.expectRevert(
            RebaseToken.RebaseToken__InterestRateCanOnlyDecrease.selector
        );
        rebaseToken.setInterestRate(newInterestRate);
        assertEq(initialInteresetRate, rebaseToken.getInterestRate());
    }

    function testCanGrantMintAndButIfNotOwner() public {
        vm.prank(USER);
        vm.expectRevert();
        rebaseToken.grantMintAndBurnRole(USER);
    }
}
